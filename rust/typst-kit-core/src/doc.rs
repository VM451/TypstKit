//! The compiled document object and its export methods.

use std::num::NonZeroUsize;
use std::sync::Arc;

use typst::foundations::{Datetime, Smart};
use typst::layout::PageRanges;
use typst::utils::Scalar;
use typst_layout::PagedDocument;
use typst_pdf::{PdfOptions, PdfStandard, PdfStandards, Timestamp};
use typst_render::RenderOptions;
use typst_svg::SvgOptions;

use crate::diag;
use crate::error::EngineError;

/// Options for PDF export.
///
/// Page numbers are 1-based. `standard` accepts the same spellings as the
/// typst CLI: `1.4`…`2.0`, `a-1b`…`a-4f` (as supported), `ua-1`.
#[derive(Debug, Clone, uniffi::Record)]
pub struct PdfExportOptions {
    /// Stable document identifier; `None` mirrors the CLI's `Smart::Auto`.
    pub ident: Option<String>,
    /// Fixed creation timestamp as seconds since the Unix epoch (UTC).
    pub timestamp_unix: Option<i64>,
    /// 1-based page numbers to include; `None` exports all pages.
    pub pages: Option<Vec<u32>>,
    /// PDF standard to enforce, e.g. `a-2b` or `ua-1`.
    pub standard: Option<String>,
    /// Whether to write accessibility tags.
    pub tagged: bool,
    /// Human-readable PDF formatting (debugging).
    pub pretty: bool,
}

impl Default for PdfExportOptions {
    fn default() -> Self {
        Self {
            ident: None,
            timestamp_unix: None,
            pages: None,
            standard: None,
            tagged: true,
            pretty: false,
        }
    }
}

/// A compiled Typst document. Holds the finished layout in memory; exports
/// are pure and can be invoked repeatedly and in any order.
#[derive(uniffi::Object)]
pub struct TypstDocument {
    inner: PagedDocument,
}

impl std::fmt::Debug for TypstDocument {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "TypstDocument(pages: {})", self.inner.pages().len())
    }
}

impl TypstDocument {
    pub(crate) fn new(inner: PagedDocument) -> Arc<Self> {
        Arc::new(Self { inner })
    }
}

/// Converts seconds since the Unix epoch into a typst `Datetime` (UTC).
fn datetime_from_unix(secs: i64) -> Option<Datetime> {
    let dt = chrono::DateTime::from_timestamp(secs, 0)?;
    use chrono::{Datelike, Timelike};
    Datetime::from_ymd_hms(
        dt.year(),
        dt.month() as u8,
        dt.day() as u8,
        dt.hour() as u8,
        dt.minute() as u8,
        dt.second() as u8,
    )
}

fn parse_standard(name: &str) -> Result<PdfStandard, EngineError> {
    Ok(match name {
        "1.4" => PdfStandard::V_1_4,
        "1.5" => PdfStandard::V_1_5,
        "1.6" => PdfStandard::V_1_6,
        "1.7" => PdfStandard::V_1_7,
        "2.0" => PdfStandard::V_2_0,
        "a-1b" => PdfStandard::A_1b,
        "a-1a" => PdfStandard::A_1a,
        "a-2b" => PdfStandard::A_2b,
        "a-2u" => PdfStandard::A_2u,
        "a-2a" => PdfStandard::A_2a,
        "a-3b" => PdfStandard::A_3b,
        "a-3u" => PdfStandard::A_3u,
        "a-3a" => PdfStandard::A_3a,
        "a-4" => PdfStandard::A_4,
        "a-4f" => PdfStandard::A_4f,
        "a-4e" => PdfStandard::A_4e,
        "ua-1" => PdfStandard::Ua_1,
        other => {
            return Err(EngineError::InvalidInput(format!(
                "unknown PDF standard `{other}`"
            )));
        }
    })
}

/// Maps an export `SourceResult` error set into an [`EngineError`]. Span
/// resolution is not available after compilation, so diagnostics carry
/// messages and hints only.
fn export_error(errors: ecow::EcoVec<typst::diag::SourceDiagnostic>) -> EngineError {
    EngineError::ExportFailed(errors.iter().map(diag::convert_detached).collect())
}

#[uniffi::export]
impl TypstDocument {
    /// The number of pages in the document.
    pub fn page_count(&self) -> u32 {
        self.inner.pages().len() as u32
    }

    /// Exports the document as PDF.
    pub fn export_pdf(&self, options: PdfExportOptions) -> Result<Vec<u8>, EngineError> {
        let standards = match &options.standard {
            Some(name) => {
                PdfStandards::new(&[parse_standard(name)?]).map_err(|err| {
                    EngineError::InvalidInput(format!("invalid PDF standard: {}", err.message()))
                })?
            }
            None => PdfStandards::default(),
        };

        let page_ranges = options.pages.map(|pages| {
            PageRanges::new(
                pages
                    .into_iter()
                    .filter_map(|p| NonZeroUsize::new(p as usize))
                    .map(|p| Some(p)..=Some(p))
                    .collect(),
            )
        });

        let timestamp = options
            .timestamp_unix
            .and_then(datetime_from_unix)
            .map(Timestamp::new_utc);

        let pdf_options = PdfOptions {
            ident: options
                .ident
                .map(Smart::Custom)
                .unwrap_or(Smart::Auto),
            creator: Smart::Auto,
            timestamp,
            page_ranges,
            standards,
            tagged: options.tagged,
            pretty: options.pretty,
        };

        typst_pdf::pdf(&self.inner, &pdf_options).map_err(export_error)
    }

    /// Exports one page as a standalone SVG document.
    pub fn export_svg(&self, page: u32) -> Result<String, EngineError> {
        let page_ref = self
            .inner
            .pages()
            .get(page as usize)
            .ok_or_else(|| EngineError::InvalidInput(format!("page {page} out of range")))?;
        Ok(typst_svg::svg(
            page_ref,
            &SvgOptions { render_bleed: false, pretty: false },
        ))
    }

    /// Renders one page as a PNG image at the given scale (pixels per point;
    /// `2.0` is a good default for retina-quality output).
    pub fn render_png(&self, page: u32, pixel_per_pt: f64) -> Result<Vec<u8>, EngineError> {
        if !(0.01..=100.0).contains(&pixel_per_pt) {
            return Err(EngineError::InvalidInput(format!(
                "pixel_per_pt {pixel_per_pt} out of supported range 0.01..=100"
            )));
        }
        let page_ref = self
            .inner
            .pages()
            .get(page as usize)
            .ok_or_else(|| EngineError::InvalidInput(format!("page {page} out of range")))?;
        let pixmap = typst_render::render(
            page_ref,
            &RenderOptions {
                pixel_per_pt: Scalar::new(pixel_per_pt),
                render_bleed: false,
            },
        );
        pixmap.encode_png().map_err(|err| {
            EngineError::Internal(format!("failed to encode PNG: {err}"))
        })
    }
}
