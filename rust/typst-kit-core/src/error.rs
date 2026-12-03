//! Error type surfaced across the FFI boundary.

use std::fmt;

use crate::diag::FfiDiagnostic;

/// Errors raised by TypstKit operations themselves (as opposed to
/// compilation problems in the user's document, which arrive as
/// diagnostics).
#[derive(Debug, uniffi::Error)]
pub enum EngineError {
    /// A host-supplied argument was invalid (bad path, unknown standard,
    /// page out of range, ...).
    InvalidInput(String),
    /// Exporting a compiled document failed; carries the export
    /// diagnostics. Spans are not resolvable after compilation, so these
    /// are message-only.
    ExportFailed(Vec<FfiDiagnostic>),
    /// Something went wrong inside the Rust layer, including a caught
    /// panic. This should never happen for valid usage; please report it.
    Internal(String),
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            EngineError::InvalidInput(msg) => write!(f, "invalid input: {msg}"),
            EngineError::ExportFailed(diags) => {
                write!(f, "export failed")?;
                if let Some(first) = diags.first() {
                    write!(f, ": {}", first.message)?;
                }
                Ok(())
            }
            EngineError::Internal(msg) => write!(f, "internal error: {msg}"),
        }
    }
}

impl std::error::Error for EngineError {}
