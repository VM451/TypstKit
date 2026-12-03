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
        /// How `@preview/...` package imports are resolved (FR-13/14/16).
        public var packages: PackageResolution = .disabled
        /// Progress and failure events for package downloads (FR-16).
        /// Called from arbitrary threads; must be `Sendable`-safe.
        public var onPackageEvent: (@Sendable (PackageDownloader.Event) -> Void)?
        /// Worker thread stack size in bytes; `nil` uses a 64 MiB default.
        public var compileStackSize: Int?
        /// On-disk project directory backing the virtual file system
        /// (FR-4). In-memory files set with ``setSource(_:for:)`` and
        /// ``setFile(_:for:)`` shadow same-named disk files — the editor
        /// pattern of dirty buffers over a saved project.
        ///
        /// Sandboxed hosts using security-scoped bookmarks must call
        /// `startAccessingSecurityScopedResource()` themselves and keep
        /// access alive for the compiler's lifetime; the Rust layer reads
        /// files directly and cannot manage scope.
        public var projectRoot: URL?
        public init() {}
    }

    private let engine: TypstKitFFI.TypstEngine
    private let queue = DispatchQueue(label: "typstkit.compile", qos: .userInitiated)

    /// The Typst version embedded in this build of TypstKit.
    public static var typstVersion: String { TypstKit.typstVersion }

    /// Creates a compiler.
    private let resolution: PackageResolution
    private let packageEventHandler: (@Sendable (PackageDownloader.Event) -> Void)?

    public init(configuration: Configuration = .init()) throws {
        resolution = configuration.packages
        packageEventHandler = configuration.onPackageEvent
        let packageRootPath: String?
        switch configuration.packages {
        case .disabled:
            packageRootPath = nil
        case .downloadOnDemand(let cache):
            packageRootPath = cache.directory.path
        case .prebundled(let url):
            packageRootPath = url.path
        case .custom(_, let root):
            packageRootPath = root.path
        }
        do {
            engine = try TypstKitFFI.TypstEngine(
                config: TypstKitFFI.EngineConfig(
                    includeEmbeddedFonts: configuration.fonts.includeEmbedded,
                    includeSystemFonts: configuration.fonts.includeSystem,
                    fontData: configuration.fonts.data,
                    fontPaths: configuration.fonts.fileURLs.map(\.path),
                    inputs: configuration.inputs,
                    packageRoot: packageRootPath,
                    projectRoot: configuration.projectRoot?.path,
                    enableHtml: false,  // HTML export is M6; typst-html is not compiled in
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
    /// When package resolution is `.downloadOnDemand`, missing `@preview`
    /// packages are downloaded between attempts (FR-13); the number of
    /// retries is bounded.
    public func compile(main: String) async -> CompilationResult {
        var attempt = 0
        var resolved: Set<TypstPackageSpec> = []
        while true {
            let result = await compileOnce(main: main)
            guard case .failure(let diagnostics) = result, attempt < 8 else { return result }

            let missing = Self.missingPackageSpecs(in: diagnostics).subtracting(resolved)
            guard !missing.isEmpty else { return result }

            let failures: [TypstPackageSpec: Error]
            switch resolution {
            case .downloadOnDemand(let cache):
                let downloader = PackageDownloader(cache: cache, onEvent: packageEventHandler)
                failures = await downloader.ensureAll(Array(missing))
            case .custom(let provider, let root):
                failures = await Self.materializeAll(missing, with: provider, into: root)
            case .disabled, .prebundled:
                return result
            }
            // Anything that failed to resolve stays missing: further
            // retries cannot make progress, so surface the original
            // diagnostics.
            if !failures.isEmpty { return result }
            resolved.formUnion(missing)
            attempt += 1
        }
    }

    /// One compile attempt on the engine's serial queue.
    private func compileOnce(main: String) async -> CompilationResult {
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


    /// Resolves missing specs through a custom provider, in parallel.
    private static func materializeAll(
        _ specs: Set<TypstPackageSpec>,
        with provider: PackageProvider,
        into root: URL
    ) async -> [TypstPackageSpec: Error] {
        await withTaskGroup(of: (TypstPackageSpec, Error?).self) { group in
            for spec in specs {
                group.addTask {
                    do {
                        try await provider.materialize(spec: spec, into: root)
                        return (spec, nil)
                    } catch {
                        return (spec, error)
                    }
                }
            }
            var failures: [TypstPackageSpec: Error] = [:]
            for await (spec, error) in group {
                if let error { failures[spec] = error }
            }
            return failures
        }
    }

    /// Extracts package specs from the Rust loader's machine-parseable
    /// sentinel diagnostics (`typstkit-package-missing:@preview/x:1.0.0`).
    static func missingPackageSpecs(in diagnostics: [TypstDiagnostic]) -> Set<TypstPackageSpec> {
        var specs: Set<TypstPackageSpec> = []
        // Typst wraps raw file errors as `failed to load file (<error>)`,
        // so the sentinel is commonly followed by a closing parenthesis.
        // Terminate the token at the first character that cannot appear in
        // a spec rather than only at whitespace.
        let terminators = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "-_.@/:+"))
            .inverted
        for diagnostic in diagnostics {
            for text in [diagnostic.message] + diagnostic.trace {
                guard let range = text.range(of: "typstkit-package-missing:") else { continue }
                let tail = text[range.upperBound...]
                let token = tail.prefix(while: {
                    $0.unicodeScalars.allSatisfy { !terminators.contains($0) }
                })
                if let spec = TypstPackageSpec(String(token)) {
                    specs.insert(spec)
                }
            }
        }
        return specs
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
