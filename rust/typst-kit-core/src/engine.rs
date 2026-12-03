//! The stateful compiler engine exposed to Swift.
//!
//! One `TypstEngine` owns fonts, in-memory files, package storage location,
//! inputs and feature flags. Compilation happens on a dedicated large-stack
//! worker thread; panics are caught at the boundary and mapped onto
//! diagnostics or cancellation.

use std::panic::AssertUnwindSafe;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Once};

use ecow::EcoString;
use parking_lot::Mutex;
use typst::foundations::{Bytes, Dict, IntoValue};
use typst::syntax::{RootedPath, VirtualPath, VirtualRoot};
use typst::text::{Font, FontInfo};
use typst::utils::LazyHash;
use typst::{Feature, Features, Library, LibraryExt};
use typst_kit::datetime::Time;
use typst_kit::files::FileStore;
use typst_kit::fonts::{FontSource, FontStore};
use typst_layout::PagedDocument;

use crate::diag::{self, FfiDiagnostic, FfiSeverity};
use crate::doc::TypstDocument;
use crate::error::EngineError;
use crate::world::{Cancelled, KitLoader, KitWorld, MemoryFiles, normalize_path};

/// Default stack size for the compilation worker thread: 64 MiB of virtual
/// memory (lazily committed). Typst recurses deeply in evaluation and
/// layout; the default 512 KiB–2 MiB of spawned threads is not enough for
/// adversarial documents.
const DEFAULT_STACK_SIZE: usize = 64 * 1024 * 1024;

/// Engine configuration.
///
/// Fonts are registered in a deterministic order: embedded first, then
/// `font_data` blobs in order, then `font_paths`, then system fonts. The
/// same configuration always produces the same output.
#[derive(Debug, Clone, uniffi::Record)]
pub struct EngineConfig {
    /// Embed typst's default fonts (Libertinus Serif, New Computer Modern,
    /// DejaVu Sans Mono). Disable to shrink binary/memory use when the host
    /// always supplies its own fonts.
    pub include_embedded_fonts: bool,
    /// Scan the host operating system's font directories. Meaningful on
    /// macOS; on iOS the sandbox generally hides system font files, so
    /// prefer passing fonts explicitly.
    pub include_system_fonts: bool,
    /// Raw font file data (TTF/OTF/TTC/OTC). Collections register every face.
    pub font_data: Vec<Vec<u8>>,
    /// Paths to font files readable by the process.
    pub font_paths: Vec<String>,
    /// `sys.inputs` entries.
    pub inputs: std::collections::HashMap<String, String>,
    /// Root directory of the package cache, laid out as
    /// `<root>/<namespace>/<name>/<version>/`. Required to resolve
    /// `@preview/...` imports; the host downloads packages into it.
    pub package_root: Option<String>,
    /// Root directory of an on-disk project. In-memory files take
    /// precedence over disk contents at the same path.
    pub project_root: Option<String>,
    /// Enable the experimental HTML target.
    pub enable_html: bool,
    /// Worker thread stack size in bytes; `None` uses 64 MiB.
    pub stack_size_bytes: Option<u64>,
}

/// The outcome of a compilation.
#[derive(Debug, uniffi::Enum)]
pub enum CompileOutcome {
    /// The document compiled. Warnings may be present.
    Success {
        document: Arc<TypstDocument>,
        warnings: Vec<FfiDiagnostic>,
    },
    /// Compilation failed. Contains all diagnostics: errors first, then
    /// warnings, each tagged by severity.
    Failure { diagnostics: Vec<FfiDiagnostic> },
    /// The compile was cancelled via [`TypstEngine::cancel`].
    Cancelled,
}

/// Font source backed by shared immutable bytes.
struct MemFont {
    data: Bytes,
    index: u32,
}

impl FontSource for MemFont {
    fn load(&self) -> Option<Font> {
        Font::new(self.data.clone(), self.index)
    }
}

/// The stateful Typst compiler. Thread-safe; the Swift layer additionally
/// serializes access per instance through an actor.
#[derive(uniffi::Object)]
pub struct TypstEngine {
    library: LazyHash<Library>,
    fonts: FontStore,
    files: Mutex<FileStore<KitLoader>>,
    mem: MemoryFiles,
    cancel: Arc<AtomicBool>,
    stack_size: usize,
}

/// Installs a process-global panic hook that silences cancellation payloads
/// and chains to the previously installed hook for everything else.
///
/// Cancellation unwinds through the compiler by design; without this hook
/// every cancelled compile would print a panic message to stderr. Hooks
/// installed later by the host simply take precedence, which is cosmetic
/// only.
fn install_cancellation_hook() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        let previous = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            if info.payload().is::<Cancelled>() {
                return;
            }
            previous(info);
        }));
    });
}

#[uniffi::export]
impl TypstEngine {
    /// Creates a compiler engine.
    #[uniffi::constructor]
    pub fn new(config: EngineConfig) -> Result<Arc<Self>, EngineError> {
        install_cancellation_hook();

        let inputs: Dict = config
            .inputs
            .iter()
            .map(|(k, v)| (typst::foundations::Str::from(k.as_str()), v.clone().into_value()))
            .collect();

        let mut features = Features::none();
        if config.enable_html {
            features = std::iter::once(Feature::Html).collect();
        }

        let library = LazyHash::new(
            Library::builder()
                .with_inputs(inputs)
                .with_features(features)
                .build(),
        );

        let fonts = build_fonts(&config)?;

        let cancel = Arc::new(AtomicBool::new(false));
        let mem: MemoryFiles = Default::default();
        let loader = KitLoader {
            files: mem.clone(),
            project_root: config.project_root.map(PathBuf::from),
            package_root: config.package_root.map(PathBuf::from),
            cancel: cancel.clone(),
        };

        Ok(Arc::new(Self {
            library,
            fonts,
            files: Mutex::new(FileStore::new(loader)),
            mem,
            cancel,
            stack_size: config
                .stack_size_bytes
                .map(|v| v as usize)
                .unwrap_or(DEFAULT_STACK_SIZE),
        }))
    }

    /// Adds or replaces an in-memory project file. `path` may be given with
    /// or without a leading slash (`main.typ`, `docs/notes.typ`).
    pub fn set_file(&self, path: String, data: Vec<u8>) {
        self.mem
            .write()
            .insert(normalize_path(&path), Bytes::new(data));
    }

    /// Adds or replaces an in-memory Typst source file.
    pub fn set_source(&self, path: String, text: String) {
        self.set_file(path, text.into_bytes());
    }

    /// Removes an in-memory project file.
    pub fn remove_file(&self, path: String) {
        self.mem.write().remove(&normalize_path(&path));
    }

    /// Removes all in-memory project files.
    pub fn clear_files(&self) {
        self.mem.write().clear();
    }

    /// Requests cancellation of the in-flight compile, if any. The compile
    /// aborts at the next file or font access and returns
    /// [`CompileOutcome::Cancelled`].
    pub fn cancel(&self) {
        self.cancel.store(true, Ordering::Relaxed);
    }

    /// Compiles the document rooted at `main` (an in-memory path such as
    /// `main.typ`).
    ///
    /// The work runs on a dedicated large-stack thread. Everything —
    /// including panics inside the Rust compiler — is mapped onto the
    /// outcome; this function never crashes the host process.
    pub fn compile(&self, main: String) -> CompileOutcome {
        // Arm cancellation for this compile.
        self.cancel.store(false, Ordering::Relaxed);

        let key = normalize_path(&main);
        let vpath = match VirtualPath::new(&key) {
            Ok(vpath) => vpath,
            Err(err) => {
                return CompileOutcome::Failure {
                    diagnostics: vec![FfiDiagnostic::plain(
                        FfiSeverity::Error,
                        format!("invalid main file path `{main}`: {err}"),
                    )],
                };
            }
        };
        let main_id = RootedPath::new(VirtualRoot::Project, vpath).intern();

        // Hold the file store for the whole compile: it is internally
        // synchronized, but `reset` needs unique access and compilation must
        // observe a consistent view of the slots.
        let mut files = self.files.lock();
        files.reset();

        let world = KitWorld {
            library: &self.library,
            fonts: &self.fonts,
            files: &*files,
            main: main_id,
            now: Time::system(),
            cancel: self.cancel.clone(),
        };

        let stack_size = self.stack_size;
        let outcome = std::thread::scope(|scope| {
            let spawned = std::thread::Builder::new()
                .stack_size(stack_size)
                .spawn_scoped(scope, || {
                    std::panic::catch_unwind(AssertUnwindSafe(|| {
                        typst::compile::<PagedDocument>(&world)
                    }))
                });

            let caught = match spawned {
                Ok(handle) => handle.join().unwrap_or_else(|_| {
                    Err(Box::new(EcoString::from(
                        "compilation worker thread terminated unexpectedly",
                    )) as Box<dyn std::any::Any + Send>)
                }),
                Err(_) => {
                    // Spawning failed (resource exhaustion): fall back to
                    // compiling on the calling thread rather than failing.
                    std::panic::catch_unwind(AssertUnwindSafe(|| {
                        typst::compile::<PagedDocument>(&world)
                    }))
                }
            };
            caught
        });

        // `world` is still borrowed here and can resolve diagnostic spans
        // against the file store's cached sources.
        match outcome {
            Err(payload) if payload.is::<Cancelled>() => CompileOutcome::Cancelled,
            Err(payload) => {
                let message = panic_message(&payload);
                CompileOutcome::Failure {
                    diagnostics: vec![FfiDiagnostic::plain(
                        FfiSeverity::Error,
                        format!("internal compiler error: {message}"),
                    )],
                }
            }
            Ok(warned) => match warned.output {
                Ok(document) => CompileOutcome::Success {
                    document: TypstDocument::new(document),
                    warnings: diag::convert_diagnostics(&world, warned.warnings),
                },
                Err(errors) => {
                    let mut all = diag::convert_diagnostics(&world, errors);
                    all.extend(diag::convert_diagnostics(&world, warned.warnings));
                    CompileOutcome::Failure { diagnostics: all }
                }
            },
        }
    }
}

/// Reads a panic payload's message if it carries one.
fn panic_message(payload: &Box<dyn std::any::Any + Send>) -> String {
    if let Some(msg) = payload.downcast_ref::<String>() {
        msg.clone()
    } else if let Some(msg) = payload.downcast_ref::<&str>() {
        msg.to_string()
    } else {
        "unknown panic".to_string()
    }
}

/// Builds the font store from configuration in deterministic order.
fn build_fonts(config: &EngineConfig) -> Result<FontStore, EngineError> {
    let mut store = FontStore::new();

    #[cfg(feature = "embedded-fonts")]
    if config.include_embedded_fonts {
        store.extend(typst_kit::fonts::embedded());
    }
    #[cfg(not(feature = "embedded-fonts"))]
    let _ = config.include_embedded_fonts;

    for data in &config.font_data {
        register_font_bytes(&mut store, data.clone());
    }

    for path in &config.font_paths {
        let data = std::fs::read(path).map_err(|err| {
            EngineError::InvalidInput(format!("cannot read font file `{path}`: {err}"))
        })?;
        register_font_bytes(&mut store, data);
    }

    if config.include_system_fonts {
        store.extend(typst_kit::fonts::system());
    }

    Ok(store)
}

/// Registers every face of a font file (single fonts and collections).
fn register_font_bytes(store: &mut FontStore, data: Vec<u8>) {
    let bytes = Bytes::new(data);
    let mut faces = Vec::new();
    for (position, info) in FontInfo::iter(&bytes).enumerate() {
        faces.push((position as u32, info));
    }
    for (index, info) in faces {
        store.push((MemFont { data: bytes.clone(), index }, info));
    }
}
