// TypstKit — native Typst for Apple platforms.
//
// The public API surface. Nothing from the Rust FFI layer leaks through
// this module's public interface.

import Foundation

/// A diagnostic emitted by the Typst compiler, mapped into plain Swift
/// values.
///
/// Lines and columns are 0-based. `utf16Range` maps directly onto
/// `NSRange` for editors and text views.
public struct TypstDiagnostic: Sendable, Equatable, Hashable {
    public enum Severity: Sendable, Equatable, Hashable {
        case error
        case warning
    }

    public var severity: Severity
    public var message: String
    public var hints: [String]
    /// Display path of the file, e.g. `main.typ` or
    /// `@preview/cetz:0.3.1/lib.typ`. `nil` for detached diagnostics.
    public var file: String?
    public var line: Int?
    public var column: Int?
    /// Byte offsets (UTF-8) of the range within the file.
    public var utf8Range: Range<Int>?
    /// UTF-16 offsets of the range within the file — maps directly to
    /// `NSRange` via `NSRange(location:lowerBound, length: count)`.
    public var utf16Range: Range<Int>?
    /// Rendered trace of function calls / show rules / imports leading to
    /// the problem.
    public var trace: [String]

    /// The range as an `NSRange`, if available.
    public var nsRange: NSRange? {
        guard let utf16Range else { return nil }
        return NSRange(location: utf16Range.lowerBound, length: utf16Range.count)
    }
}

/// Errors raised by TypstKit operations themselves (as opposed to problems
/// in the user's Typst document, which arrive as diagnostics).
public enum TypstError: Error, Sendable {
    /// A host-supplied argument was invalid (bad path, unknown standard,
    /// page out of range, ...).
    case invalidInput(String)
    /// Exporting a compiled document failed. Carries the export
    /// diagnostics.
    case exportFailed([TypstDiagnostic])
    /// Something went wrong inside the Rust layer, including a caught
    /// panic. Should never happen for valid usage.
    case `internal`(String)
}

extension TypstError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidInput(let message):
            "Invalid input: \(message)"
        case .exportFailed(let diagnostics):
            "Export failed: \(diagnostics.first?.message ?? "unknown error")"
        case .internal(let message):
            "Internal TypstKit error: \(message)"
        }
    }
}

/// The outcome of compiling a document.
public enum CompilationResult: Sendable {
    /// The document compiled. Warnings may be present.
    case success(TypstDocument, warnings: [TypstDiagnostic])
    /// Compilation failed. Contains all diagnostics — errors and warnings,
    /// errors first, each tagged by severity.
    case failure([TypstDiagnostic])
    /// The compile was cancelled.
    case cancelled
}
