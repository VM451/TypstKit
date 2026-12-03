//! Conversion of typst `SourceDiagnostic`s into flat, FFI-friendly records.
//!
//! Byte ranges are resolved against the world's cached sources. Lines and
//! columns are 0-based; UTF-16 offsets are provided for direct `NSRange`
//! mapping on Apple platforms.

use typst::World;
use typst::diag::{Severity, SourceDiagnostic};
use typst::syntax::DiagSpanKind;

use crate::world::display_name;

/// Severity of a [`FfiDiagnostic`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FfiSeverity {
    Error,
    Warning,
}

/// A flattened diagnostic location and message.
#[derive(Debug, Clone, uniffi::Record)]
pub struct FfiDiagnostic {
    pub severity: FfiSeverity,
    pub message: String,
    /// Hints attached to the diagnostic (span information flattened away for
    /// now; span-aware hints are a hardening milestone item).
    pub hints: Vec<String>,
    /// Display path of the file, e.g. `main.typ` or
    /// `@preview/cetz:0.3.1/lib.typ`. `None` for detached diagnostics.
    pub file: Option<String>,
    /// 0-based line of the start of the range, if resolvable.
    pub line: Option<u32>,
    /// 0-based UTF-8 byte column within the line.
    pub column: Option<u32>,
    /// Byte offsets (UTF-8) of the range within the file.
    pub utf8_start: Option<u64>,
    pub utf8_end: Option<u64>,
    /// UTF-16 offsets of the range within the file, for `NSRange` mapping.
    pub utf16_start: Option<u64>,
    pub utf16_end: Option<u64>,
    /// Rendered trace of function calls / show rules / imports leading to
    /// the problem.
    pub trace: Vec<String>,
}

impl FfiDiagnostic {
    /// A detached diagnostic carrying only a message (used for internal
    /// errors such as caught panics).
    pub fn plain(severity: FfiSeverity, message: impl Into<String>) -> Self {
        Self {
            severity,
            message: message.into(),
            hints: Vec::new(),
            file: None,
            line: None,
            column: None,
            utf8_start: None,
            utf8_end: None,
            utf16_start: None,
            utf16_end: None,
            trace: Vec::new(),
        }
    }
}

/// Converts a batch of typst diagnostics, resolving spans against the world.
pub fn convert_diagnostics(
    world: &dyn World,
    diags: impl IntoIterator<Item = SourceDiagnostic>,
) -> Vec<FfiDiagnostic> {
    diags.into_iter().map(|d| convert(world, &d)).collect()
}

/// Converts a single diagnostic.
fn convert(world: &dyn World, d: &SourceDiagnostic) -> FfiDiagnostic {
    use typst::WorldExt as _;

    let mut out = FfiDiagnostic::plain(
        match d.severity {
            Severity::Error => FfiSeverity::Error,
            Severity::Warning => FfiSeverity::Warning,
        },
        d.message.to_string(),
    );

    out.hints = d.hints.iter().map(|hint| hint.v.to_string()).collect();
    out.trace = d
        .trace
        .iter()
        .map(|point| point.v.to_string())
        .collect();

    // Resolve the span's file.
    if let Some(id) = d.span.id() {
        out.file = Some(display_name(id));
    }

    // Resolve the byte range. `WorldExt::range` handles numbered spans with
    // sub-ranges; range-kind spans carry their byte range directly.
    if let Some(range) = world.range(d.span) {
        out.utf8_start = Some(range.start as u64);
        out.utf8_end = Some(range.end as u64);

        // Line/column/UTF-16 conversion requires the typst source of the
        // file. External binary files only get byte offsets.
        if let DiagSpanKind::Number { id, .. } | DiagSpanKind::Range { id, .. } = d.span.get() {
            if let Ok(source) = world.source(id) {
                let lines = source.lines();
                let clamp = |byte: usize| byte.min(source.text().len());
                let start = clamp(range.start);
                if let Some((line, column)) = lines.byte_to_line_column(start) {
                    out.line = Some(line as u32);
                    out.column = Some(column as u32);
                }
                out.utf16_start = lines.byte_to_utf16(start).map(|v| v as u64);
                out.utf16_end = lines.byte_to_utf16(clamp(range.end)).map(|v| v as u64);
            }
        }
    }

    out
}

/// Renders a `Span`-less fallback used for export failures: keeps the
/// message and hints but no location.
pub fn convert_detached(d: &SourceDiagnostic) -> FfiDiagnostic {
    FfiDiagnostic::plain(
        match d.severity {
            Severity::Error => FfiSeverity::Error,
            Severity::Warning => FfiSeverity::Warning,
        },
        d.message.to_string(),
    )
}
