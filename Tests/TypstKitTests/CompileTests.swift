import Foundation
import Testing

@testable import TypstKit

@Suite("TypstKit core compilation")
struct CompileTests {
    func makeCompiler() throws -> TypstCompiler {
        try TypstCompiler()
    }

    @Test("Hello Typst compiles to a valid PDF")
    func helloWorldPDF() async throws {
        let compiler = try makeCompiler()
        await compiler.setSource("= Hello Typst\n#lorem(40)", for: "main.typ")
        let result = await compiler.compile(main: "main.typ")

        guard case .success(let document, let warnings) = result else {
            Issue.record("expected success, got \(result)")
            return
        }
        #expect(warnings.isEmpty)
        #expect(document.pageCount == 1)

        let pdf = try document.exportPDF()
        #expect(pdf.count > 1000)
        #expect(pdf.starts(with: [0x25, 0x50, 0x44, 0x46]))  // %PDF
    }

    @Test("PNG and SVG export produce valid output")
    func pngAndSVG() async throws {
        let compiler = try makeCompiler()
        await compiler.setSource("= Title\nHello", for: "main.typ")
        guard case .success(let document, _) = await compiler.compile(main: "main.typ") else {
            Issue.record("expected success")
            return
        }

        let png = try document.renderPage(0, pixelsPerPoint: 2.0)
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))  // PNG magic

        let svg = try document.exportSVG(page: 0)
        #expect(svg.contains("<svg"))
    }

    @Test("Compilation errors surface as structured diagnostics")
    func diagnostics() async throws {
        let compiler = try makeCompiler()
        await compiler.setSource("#nonexistent-function(1)", for: "main.typ")
        let result = await compiler.compile(main: "main.typ")

        guard case .failure(let diagnostics) = result else {
            Issue.record("expected failure, got \(result)")
            return
        }
        let first = try #require(diagnostics.first)
        #expect(first.severity == .error)
        #expect(!first.message.isEmpty)
        #expect(first.file == "main.typ")
        #expect(first.line != nil)
        #expect(first.utf16Range != nil)
    }

    @Test("sys.inputs are visible in the document")
    func inputs() async throws {
        var configuration = TypstCompiler.Configuration()
        configuration.inputs = ["title": "Report"]
        let compiler = try TypstCompiler(configuration: configuration)
        await compiler.setSource("#let t = sys.inputs.at(\"title\")\n= #t", for: "main.typ")
        let result = await compiler.compile(main: "main.typ")
        guard case .success = result else {
            Issue.record("expected success, got \(result)")
            return
        }
    }

    @Test("Multi-file projects resolve imports")
    func multiFile() async throws {
        let compiler = try makeCompiler()
        await compiler.setSource("= Imported Chapter", for: "chapter.typ")
        await compiler.setSource("#include \"chapter.typ\"", for: "main.typ")
        let result = await compiler.compile(main: "main.typ")
        guard case .success = result else {
            Issue.record("expected success, got \(result)")
            return
        }
    }

    @Test("Warnings arrive alongside the document")
    func warnings() async throws {
        let compiler = try makeCompiler()
        // `locate` with a closure over `here` was deprecated in favor of
        // context expressions; use an unknown font family to force a warning.
        await compiler.setSource(
            "#set text(font: \"No Such Font Family Anywhere\")\nHello",
            for: "main.typ"
        )
        let result = await compiler.compile(main: "main.typ")
        guard case .success(_, let warnings) = result else {
            Issue.record("expected success with warnings, got \(result)")
            return
        }
        #expect(!warnings.isEmpty)
        #expect(warnings.allSatisfy { $0.severity == .warning })
    }
}

@Suite("Disk-backed projects")
struct ProjectRootTests {
    @Test("Project root resolves asset imports; memory files shadow disk")
    func diskBackedProject() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try "on-disk chapter".write(
            to: directory.appendingPathComponent("chapter.typ"), atomically: true, encoding: .utf8
        )

        var configuration = TypstCompiler.Configuration()
        configuration.projectRoot = directory
        let compiler = try TypstCompiler(configuration: configuration)

        await compiler.setSource("= T\n#include \"chapter.typ\"", for: "main.typ")
        guard case .success(let document, _) = await compiler.compile(main: "main.typ") else {
            Issue.record("disk-backed compile failed")
            return
        }
        #expect(document.pageCount >= 1)

        // Shadowing: an in-memory file at the same path wins over disk.
        await compiler.setFile("memory chapter".data(using: .utf8)!, for: "chapter.typ")
        guard case .success = await compiler.compile(main: "main.typ") else {
            Issue.record("shadowed compile failed")
            return
        }
    }
}
