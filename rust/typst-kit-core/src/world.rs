//! The Typst `World` implementation backing TypstKit.
//!
//! Project files come from an in-memory map populated by the host app;
//! package files (`@preview/...`) are read from a directory the host
//! prepared. Nothing in here touches the network.

use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use parking_lot::RwLock;
use typst::diag::{FileError, FileResult};
use typst::foundations::{Bytes, Datetime, Duration};
use typst::syntax::{FileId, VirtualRoot};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Library, World};
use typst_kit::datetime::Time;
use typst_kit::files::{FileLoader, FileStore};
use typst_kit::fonts::FontStore;

/// Machine-parseable diagnostic prefix emitted when a package import
/// cannot be resolved. The host scans compile diagnostics for this prefix,
/// downloads the package, and retries. Everything after the prefix up to
/// the first whitespace is the package spec (`@preview/name:version`).
pub const PACKAGE_MISSING_PREFIX: &str = "typstkit-package-missing:";

/// Panic payload used for cooperative cancellation. When a compile is
/// cancelled, world accesses panic with this payload; it is caught at the
/// FFI boundary and mapped to a cancellation outcome instead of a crash.
pub(crate) struct Cancelled;

/// Abort the current compile if cancellation was requested.
pub(crate) fn check_cancel(flag: &AtomicBool) {
    if flag.load(Ordering::Relaxed) {
        std::panic::panic_any(Cancelled);
    }
}

/// In-memory project files, keyed by virtual path with leading slash
/// (`/main.typ`), matching `VirtualPath::get_with_slash()`.
pub type MemoryFiles = Arc<RwLock<std::collections::HashMap<String, Bytes>>>;

/// Normalizes a host-supplied path to the canonical map key form.
///
/// Accepts `main.typ`, `/main.typ` or `docs/notes.typ`; always produces the
/// leading-slash form typst uses internally.
pub fn normalize_path(path: &str) -> String {
    let trimmed = path.trim_start_matches('/');
    format!("/{trimmed}")
}

/// Loads file bytes for the compiler: in-memory project files plus
/// on-disk packages the host has downloaded in advance.
pub struct KitLoader {
    /// Shared in-memory project files.
    pub files: MemoryFiles,
    /// Root directory of the on-disk project, if any. In-memory files take
    /// precedence, so a host can overlay unsaved editor buffers onto a
    /// project directory.
    pub project_root: Option<PathBuf>,
    /// Root directory for resolved packages, laid out as
    /// `<root>/<namespace>/<name>/<version>/`.
    pub package_root: Option<PathBuf>,
    /// Cooperative cancellation flag shared with the engine.
    pub cancel: Arc<AtomicBool>,
}

impl KitLoader {
    /// Resolves the directory in which the package for the given root lives.
    fn package_dir(&self, spec: &typst::syntax::package::PackageSpec) -> FileResult<PathBuf> {
        let root = self.package_root.as_ref().ok_or_else(|| {
            FileError::Other(Some(ecow::eco_format!(
                "{PACKAGE_MISSING_PREFIX}{spec} (no package storage configured)"
            )))
        })?;
        let dir = root
            .join(spec.namespace.as_str())
            .join(spec.name.as_str())
            .join(spec.version.to_string());
        if !dir.is_dir() {
            // Machine-parseable sentinel: the host downloads the package
            // and retries compilation.
            return Err(FileError::Other(Some(ecow::eco_format!(
                "{PACKAGE_MISSING_PREFIX}{spec}"
            ))));
        }
        Ok(dir)
    }
}

impl FileLoader for KitLoader {
    fn load(&self, id: FileId) -> FileResult<Bytes> {
        check_cancel(&self.cancel);
        match id.root() {
            VirtualRoot::Project => {
                let key = id.vpath().get_with_slash();
                if let Some(bytes) = self.files.read().get(key).cloned() {
                    return Ok(bytes);
                }
                if let Some(root) = &self.project_root {
                    let path = id
                        .vpath()
                        .realize(root)
                        .map_err(|_| FileError::AccessDenied)?;
                    return std::fs::read(&path)
                        .map(Bytes::new)
                        .map_err(|err| FileError::from_io(err, &path));
                }
                Err(FileError::Other(Some(ecow::eco_format!(
                    "file not found in project: {}",
                    id.vpath().get_without_slash()
                ))))
            }
            VirtualRoot::Package(spec) => {
                let dir = self.package_dir(spec)?;
                let path = id
                    .vpath()
                    .realize(&dir)
                    .map_err(|_| FileError::AccessDenied)?;
                std::fs::read(&path)
                    .map(Bytes::new)
                    .map_err(|err| FileError::from_io(err, &path))
            }
        }
    }
}

/// The world presented to the typst compiler for one compilation.
///
/// Borrows the engine's shared state; cheap to construct per compile.
pub struct KitWorld<'a> {
    /// Typst's standard library (holds `sys.inputs` and feature flags).
    pub library: &'a LazyHash<Library>,
    /// Discovered fonts.
    pub fonts: &'a FontStore,
    /// File cache backing `source`/`file` requests.
    pub files: &'a FileStore<KitLoader>,
    /// The main source file.
    pub main: FileId,
    /// Clock for `datetime.today()`.
    pub now: Time,
    /// Cancellation flag, also consulted on font lookups since those are
    /// hit frequently during layout.
    pub cancel: Arc<AtomicBool>,
}

impl World for KitWorld<'_> {
    fn library(&self) -> &LazyHash<Library> {
        self.library
    }

    fn book(&self) -> &LazyHash<FontBook> {
        self.fonts.book()
    }

    fn main(&self) -> FileId {
        self.main
    }

    fn source(&self, id: FileId) -> FileResult<typst::syntax::Source> {
        self.files.source(id)
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
        self.files.file(id)
    }

    fn font(&self, index: usize) -> Option<Font> {
        check_cancel(&self.cancel);
        self.fonts.font(index)
    }

    fn today(&self, offset: Option<Duration>) -> Option<Datetime> {
        self.now.today(offset)
    }
}

/// Produces the display name for a file id, mirroring the CLI's diagnostics:
/// project files as `path/file.typ`, package files as
/// `@preview/name:version/path/file.typ`.
pub fn display_name(id: FileId) -> String {
    let vpath = id.vpath();
    match id.root() {
        VirtualRoot::Project => vpath.get_without_slash().to_string(),
        VirtualRoot::Package(spec) => format!("{spec}{}", vpath.get_with_slash()),
    }
}
