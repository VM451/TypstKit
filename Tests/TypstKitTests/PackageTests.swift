import Foundation
import Testing

@testable import TypstKit

@Suite("Package resolution")
struct PackageTests {
    @Test("Spec parsing")
    func specParsing() {
        let spec = TypstPackageSpec("@preview/cetz:0.3.1")
        #expect(spec?.namespace == "preview")
        #expect(spec?.name == "cetz")
        #expect(spec?.version == "0.3.1")
        #expect(spec?.relativePath == "preview/cetz/0.3.1")
        #expect(TypstPackageSpec("not-a-package") == nil)
        #expect(TypstPackageSpec("@preview/noversion") == nil)
    }

    @Test("gzip + tar extraction round-trips registry layout")
    func tarExtraction() throws {
        // Fixture: tar.gz of one file `cetz-0.3.1/lib.typ` = "hello typst".
        let base64 = "H4sIALyMEWsC/+3RQQrCMBAF0BylFzAmtHoflYJCoMXGhZ7e6EZwLYL43uYPn4FZzGGst1WKfczrctrHep3Dx6VmOwzPbN4zpdy/5kef2/omdCl8wWWpu3M7H/7TcSxl6trblxoAAAAAAAAAAAD4HXdcYRCjACgAAA=="
        let gz = try #require(Data(base64Encoded: base64))
        let tar = try TarArchive.gunzip(gz)
        let entries = TarArchive.extract(tar)
        #expect(entries.count == 1)
        #expect(entries.first?.name == "cetz-0.3.1/lib.typ")
        #expect(entries.first?.data == Data("hello typst".utf8))
    }

    @Test("Missing-package sentinel extraction")
    func sentinelExtraction() {
        var diagnostic = TypstDiagnostic(
            severity: .error,
            message: "file not found: typstkit-package-missing:@preview/cetz:0.3.1 happened",
            hints: [],
            file: nil, line: nil, column: nil,
            utf8Range: nil, utf16Range: nil, trace: []
        )
        var specs = TypstCompiler.missingPackageSpecs(in: [diagnostic])
        #expect(specs == [TypstPackageSpec(namespace: "preview", name: "cetz", version: "0.3.1")])

        diagnostic.message = "some other error"
        specs = TypstCompiler.missingPackageSpecs(in: [diagnostic])
        #expect(specs.isEmpty)

        // Typst wraps file errors in parentheses; the closing paren must
        // not corrupt the extracted spec (regression test).
        diagnostic.message = "failed to load file (typstkit-package-missing:@preview/a2c-nums:0.0.1)"
        specs = TypstCompiler.missingPackageSpecs(in: [diagnostic])
        #expect(specs == [TypstPackageSpec(namespace: "preview", name: "a2c-nums", version: "0.0.1")])
    }

    @Test("Cache layout listing and clearing")
    func cacheListing() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = PackageCache(directory: directory)

        #expect(cache.cachedPackages().isEmpty)

        let path = directory.appendingPathComponent("preview/cetz/0.3.1", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        #expect(cache.cachedPackages() == [TypstPackageSpec(namespace: "preview", name: "cetz", version: "0.3.1")])
        #expect(cache.contains(TypstPackageSpec(namespace: "preview", name: "cetz", version: "0.3.1")))

        try cache.clear()
        #expect(cache.cachedPackages().isEmpty)
    }

    @Test("Live registry download of a small package", .timeLimit(.minutes(1)))
    func liveDownload() async throws {
        // Uses the real registry; small package keeps it fast.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let downloader = PackageDownloader(cache: PackageCache(directory: directory))
        let spec = TypstPackageSpec(namespace: "preview", name: "a2c-nums", version: "0.0.1")
        let installed = try await downloader.ensure(spec)
        #expect(installed.lastPathComponent == "0.0.1")

        // The package must contain its entrypoint source.
        let files = try FileManager.default.contentsOfDirectory(atPath: installed.path)
        #expect(!files.isEmpty)

        // Second call is a cache hit — no network involved.
        let again = try await downloader.ensure(spec)
        #expect(again == installed)
    }
}
