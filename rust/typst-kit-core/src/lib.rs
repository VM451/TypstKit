//! typst-kit-core — the Rust core of TypstKit.
//!
//! Embeds the upstream Typst compiler and exposes it through UniFFI.
//! Everything crossing the boundary is plain data, objects with methods, or
//! enums; panics never unwind into the host.

mod diag;
mod doc;
mod engine;
mod error;
mod world;

pub use diag::{FfiDiagnostic, FfiSeverity};
pub use doc::{PdfExportOptions, TypstDocument};
pub use engine::{CompileOutcome, EngineConfig, TypstEngine};
pub use error::EngineError;

uniffi::setup_scaffolding!();
