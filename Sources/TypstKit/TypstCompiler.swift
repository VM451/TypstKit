import Foundation
import TypstKitFFI

/// A Typst compiler instance.
///
/// Compilation is serialized per instance and runs off the calling thread
/// on a dedicated large-stack worker inside the Rust layer. Create multiple
/// compilers to compile in parallel.
///
/// ```swift
/// let compiler = try TypstCompiler()
/// try await compiler.setSource("= Hello\n#lorem(40)", for: "main.typ")
/// let result = await compiler.compile(main: "main.typ")
/// ```
public actor TypstCompiler {
    /// Compiler configuration.
    public struct Configuration: Sendable {
        /// Font configuration.
        public struct Fonts: Sendable {
            /// Embed typst's default fonts (Libertinus Serif, New Computer
            /// Modern, DejaVu Sans Mono). On by default.
            public var includeEmbedded: Bool = true
            /// Scan the host operating system's font directories.
            /// Meaningful on macOS; on iOS prefer passing fonts explicitly.
            public var includeSystem: Bool = false
            /// Raw font file data (TTF/OTF/TTC/OTC).
            public var data: [Data] = []
            /// Font file URLs readable by the process.
            public var fileURLs: [URL] = []

            public init() {}

            /// Embedded fonts only — deterministic and sandbox-safe.
            public static var `default`: Fonts { Fonts() }
        }

        public var fonts: Fonts = .default
        /// `sys.inputs` entries visible to the document.
        public var inputs: [String: String] = [:]
        /// Root directory of the Typst package cache, laid out as
        /// `<root>/<namespace>/<name>/<version>/`. Required to resolve
        /// `@preview/...` imports.
        public var packageCacheDirectory: URL?
        /// Worker thread stack size in bytes; `nil` uses a 64 MiB default.
        public var compileStackSize: Int?
        /// Experimental HTML export (upstream marks it in-development).
        /// Requires an XCFramework built with `--features html`.
        public var enableExperimentalHTML: Bool = false

        public init() {}
    }

    private let engine: TypstKitFFI.TypstEngine
    private let queue = DispatchQueue(label: "typstkit.compile", qos: .userInitiated)

    /// The Typst version embedded in this build of TypstKit.
    public static var typstVersion: String { "0.15.1" }

    /// Creates a compiler.
    public init(configuration: Configuration = .init()) throws {
        do {
            engine = try TypstKitFFI.TypstEngine(
                config: TypstKitFFI.EngineConfig(
                    includeEmbeddedFonts: configuration.fonts.includeEmbedded,
                    includeSystemFonts: configuration.fonts.includeSystem,
                    fontData: configuration.fonts.data,
                    fontPaths: configuration.fonts.fileURLs.map(\.path),
                    inputs: configuration.inputs,
                    packageRoot: configuration.packageCacheDirectory?.path,
                    enableHtml: configuration.enableExperimentalHTML,
                    stackSizeBytes: configuration.compileStackSize.map { UInt64($0) }
                )
            )
        } catch {
            throw TypstError(error)
        }
    }

    /// Adds or replaces an in-memory Typst source file.
    public func setSource(_ source: String, for path: String) {
        engine.setSource(path: path, text: source)
    }

    /// Adds or replaces an in-memory project file (images, data, fonts
    /// loaded by the document, ...).
    public func setFile(_ data: Data, for path: String) {
        engine.setFile(path: path, data: data)
    }

    /// Removes an in-memory project file.
    public func removeFile(for path: String) {
        engine.removeFile(path: path)
    }

    /// Removes all in-memory project files.
    public func clearFiles() {
        engine.clearFiles()
    }

    /// Compiles the document rooted at `main` (an in-memory path such as
    /// `main.typ`).
    ///
    /// Cancelling the awaiting task requests cancellation of the compile.
    public func compile(main: String) async -> CompilationResult {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [engine] in
                    let outcome = engine.compile(main: main)
                    continuation.resume(returning: CompilationResult(outcome))
                }
            }
        } onCancel: { [engine] in
            engine.cancel()
        }
    }

    /// Requests cancellation of the in-flight compile, if any.
    nonisolated public func cancel() {
        engine.cancel()
    }
}

extension CompilationResult {
    init(_ ffi: TypstKitFFI.CompileOutcome) {
        switch ffi {
        case .success(let document, let warnings):
            self = .success(
                TypstDocument(inner: document),
                warnings: warnings.map(TypstDiagnostic.init)
            )
        case .failure(let diagnostics):
            self = .failure(diagnostics.map(TypstDiagnostic.init))
        case .cancelled:
            self = .cancelled
        }
    }
}
