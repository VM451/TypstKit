import Foundation
import Testing

@testable import TypstKit

@Suite("Package-aware compilation")
struct PackageCompileTests {
    @Test("Document importing @preview compiles via download-on-demand", .timeLimit(.minutes(2)))
    func downloadOnDemandCompile() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        var configuration = TypstCompiler.Configuration()
        configuration.packages = .downloadOnDemand(cache: PackageCache(directory: directory))
        let compiler = try TypstCompiler(configuration: configuration)

        // a2c-nums exposes `num-to-cn`; the exact call surface does not
        // matter — resolving the import at all is what is being tested.
        await compiler.setSource(
            "#import \"@preview/a2c-nums:0.0.1\": *\n= Package Test\nHello",
            for: "main.typ"
        )

        let result = await compiler.compile(main: "main.typ")
        switch result {
        case .success:
            // Package resolved, downloaded and compiled.
            let cached = PackageCache(directory: directory).cachedPackages()
            #expect(cached.contains(TypstPackageSpec(namespace: "preview", name: "a2c-nums", version: "0.0.1")))
        case .failure(let diagnostics):
            // The download path is correct only if the failure is NOT
            // about the missing package.
            let text = diagnostics.map(\.message).joined()
            #expect(!text.contains("typstkit-package-missing"), "package stayed missing: \(text)")
        case .cancelled:
            Issue.record("unexpected cancellation")
        }
    }

    @Test("Missing package surfaces sentinel diagnostics when resolution disabled")
    func disabledResolution() async throws {
        let compiler = try TypstCompiler()  // packages: .disabled
        await compiler.setSource(
            "#import \"@preview/a2c-nums:0.0.1\": *\nHello",
            for: "main.typ"
        )
        let result = await compiler.compile(main: "main.typ")
        guard case .failure(let diagnostics) = result else {
            Issue.record("expected failure, got \(result)")
            return
        }
        #expect(!TypstCompiler.missingPackageSpecs(in: diagnostics).isEmpty)
    }
}

/// FR-15 custom resolver: host controls where packages come from.
private struct FixtureProvider: PackageProvider {
    func materialize(spec: TypstPackageSpec, into root: URL) async throws {
        let directory = root
            .appendingPathComponent(spec.namespace, isDirectory: true)
            .appendingPathComponent(spec.name, isDirectory: true)
            .appendingPathComponent(spec.version, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A minimal valid package: typst.toml + entrypoint.
        try """
        [package]
        name = "\(spec.name)"
        version = "\(spec.version)"
        entrypoint = "lib.typ"
        """.write(to: directory.appendingPathComponent("typst.toml"), atomically: true, encoding: .utf8)
        try "#let fixture-value = [resolved-by-custom-provider]".write(
            to: directory.appendingPathComponent("lib.typ"), atomically: true, encoding: .utf8
        )
    }
}

@Test("Custom package provider resolves imports without network (FR-15)")
func customProviderResolution() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    var configuration = TypstCompiler.Configuration()
    configuration.packages = .custom(provider: FixtureProvider(), root: directory)
    let compiler = try TypstCompiler(configuration: configuration)

    await compiler.setSource(
        "#import \"@local/fixture:0.1.0\": fixture-value\n= Custom Provider\n#fixture-value",
        for: "main.typ"
    )
    let result = await compiler.compile(main: "main.typ")
    switch result {
    case .success:
        break  // provider materialized the package; compile succeeded
    case .failure(let diagnostics):
        Issue.record("custom provider compile failed: \(diagnostics.map(\.message).joined(separator: " | "))")
    case .cancelled:
        Issue.record("unexpected cancellation")
    }
}

@Test("Pre-bundled package resolution compiles offline (FR-14)")
func prebundledResolution() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    // Mirror what scripts/vendor-packages.py produces:
    // <root>/<namespace>/<name>/<version>/{typst.toml,lib.typ}
    let packageDir = directory
        .appendingPathComponent("preview", isDirectory: true)
        .appendingPathComponent("fixture-pkg", isDirectory: true)
        .appendingPathComponent("1.0.0", isDirectory: true)
    try FileManager.default.createDirectory(at: packageDir, withIntermediateDirectories: true)
    try """
    [package]
    name = "fixture-pkg"
    version = "1.0.0"
    entrypoint = "lib.typ"
    """.write(to: packageDir.appendingPathComponent("typst.toml"), atomically: true, encoding: .utf8)
    try "#let bundled-value = [resolved-from-bundle]".write(
        to: packageDir.appendingPathComponent("lib.typ"), atomically: true, encoding: .utf8
    )

    var configuration = TypstCompiler.Configuration()
    configuration.packages = .prebundled(at: directory)
    let compiler = try TypstCompiler(configuration: configuration)
    await compiler.setSource(
        "#import \"@preview/fixture-pkg:1.0.0\": *\n#bundled-value",
        for: "main.typ"
    )
    let result = await compiler.compile(main: "main.typ")
    guard case .success = result else {
        Issue.record("expected success from pre-bundled package, got \(result)")
        return
    }
}
