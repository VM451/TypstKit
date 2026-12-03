import Foundation
import TypstKitFFI

/// A compiled Typst document. Holds the finished layout in Rust memory;
/// exports are pure and can be invoked repeatedly, in any order, from any
/// thread.
public struct TypstDocument: @unchecked Sendable {
    // @unchecked Sendable justified: the underlying Rust document is
    // immutable after compilation and reference-counted; exports are pure
    // reads synchronized inside the FFI layer.
    private let inner: TypstKitFFI.TypstDocument

    init(inner: TypstKitFFI.TypstDocument) {
        self.inner = inner
    }

    /// The number of pages in the document.
    public var pageCount: Int {
        Int(inner.pageCount())
    }

    /// Exports the document as PDF.
    public func exportPDF(_ options: PDFExportOptions = .init()) throws -> Data {
        do {
            return try inner.exportPdf(options: options.ffi)
        } catch {
            throw TypstError(error)
        }
    }

    /// Exports one page as a standalone SVG document.
    public func exportSVG(page: Int) throws -> String {
        do {
            return try inner.exportSvg(page: UInt32(page))
        } catch {
            throw TypstError(error)
        }
    }

    /// Renders one page as a PNG image at the given scale in pixels per
    /// point (`2.0` is a good default for retina-quality output).
    public func renderPage(_ index: Int, pixelsPerPoint: Double = 2.0) throws -> Data {
        do {
            return try inner.renderPng(page: UInt32(index), pixelPerPt: pixelsPerPoint)
        } catch {
            throw TypstError(error)
        }
    }
}

/// A PDF standard for conformance enforcement, matching the typst CLI's
/// spellings.
public enum PDFStandard: String, Sendable, CaseIterable {
    case v1_4 = "1.4"
    case v1_5 = "1.5"
    case v1_6 = "1.6"
    case v1_7 = "1.7"
    case v2_0 = "2.0"
    case a1b = "a-1b"
    case a1a = "a-1a"
    case a2b = "a-2b"
    case a2u = "a-2u"
    case a2a = "a-2a"
    case a3b = "a-3b"
    case a3u = "a-3u"
    case a3a = "a-3a"
    case a4 = "a-4"
    case a4f = "a-4f"
    case a4e = "a-4e"
    case ua1 = "ua-1"
}

/// Options for PDF export.
public struct PDFExportOptions: Sendable {
    /// A string that uniquely and stably identifies the document across
    /// compilations. `nil` derives one from title and author, mirroring
    /// the typst CLI.
    public var identifier: String?
    /// Fixed creation timestamp embedded in the PDF. Pass a fixed value
    /// for reproducible output; `nil` uses the current time.
    public var timestamp: Date?
    /// 1-based page numbers to include; `nil` exports all pages.
    public var pages: [Int]?
    /// A PDF standard to enforce.
    public var standard: PDFStandard?
    /// Whether to write accessibility tags. On by default; note the typst
    /// CLI disables tags when exporting a page subset.
    public var tagged: Bool
    /// Human-readable PDF formatting (debugging).
    public var pretty: Bool

    public init(
        identifier: String? = nil,
        timestamp: Date? = nil,
        pages: [Int]? = nil,
        standard: PDFStandard? = nil,
        tagged: Bool = true,
        pretty: Bool = false
    ) {
        self.identifier = identifier
        self.timestamp = timestamp
        self.pages = pages
        self.standard = standard
        self.tagged = tagged
        self.pretty = pretty
    }

    var ffi: TypstKitFFI.PdfExportOptions {
        TypstKitFFI.PdfExportOptions(
            ident: identifier,
            timestampUnix: timestamp.map { Int64($0.timeIntervalSince1970) },
            pages: pages?.map { UInt32($0) },
            standard: standard?.rawValue,
            tagged: tagged,
            pretty: pretty
        )
    }
}

extension TypstError {
    /// Maps an FFI error onto the public error type.
    init(_ error: Error) {
        guard let ffi = error as? TypstKitFFI.EngineError else {
            self = .internal(error.localizedDescription)
            return
        }
        switch ffi {
        case .InvalidInput(let message):
            self = .invalidInput(message)
        case .ExportFailed(let diagnostics):
            self = .exportFailed(diagnostics.map(TypstDiagnostic.init))
        case .Internal(let message):
            self = .internal(message)
        }
    }
}

extension TypstDiagnostic {
    init(_ ffi: TypstKitFFI.FfiDiagnostic) {
        severity = ffi.severity == .error ? .error : .warning
        message = ffi.message
        hints = ffi.hints
        file = ffi.file
        line = ffi.line.map(Int.init)
        column = ffi.column.map(Int.init)
        if let start = ffi.utf8Start, let end = ffi.utf8End {
            utf8Range = Int(start)..<Int(end)
        } else {
            utf8Range = nil
        }
        if let start = ffi.utf16Start, let end = ffi.utf16End {
            utf16Range = Int(start)..<Int(end)
        } else {
            utf16Range = nil
        }
        trace = ffi.trace
    }
}
