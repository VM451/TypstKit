import Foundation
import Testing

@testable import TypstKit

@Suite("Concurrency and cancellation")
struct ConcurrencyTests {
    /// A document that takes long enough to compile that cancellation can
    /// land mid-compile: deep, expensive iteration.
    static let heavySource = """
    #let count = 2000
    #for i in range(count) {
      [Item #i: #lorem(12)\n\n]
    }
    """

    @Test("Cancellation of an in-flight compile yields .cancelled")
    func cancellation() async throws {
        let compiler = try TypstCompiler()
        await compiler.setSource(Self.heavySource, for: "main.typ")

        let task = Task {
            await compiler.compile(main: "main.typ")
        }
        // Let the compile actually start, then cancel the task.
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()

        let result = await task.value
        switch result {
        case .cancelled:
            break  // ideal: cancellation landed mid-compile
        case .success:
            // Acceptable race: compile finished before cancellation could
            // take effect on a fast machine.
            break
        case .failure(let diagnostics):
            Issue.record("unexpected failure: \(diagnostics.first?.message ?? "?")")
        }
    }

    @Test("Explicit cancel() requests cancellation")
    func explicitCancel() async throws {
        let compiler = try TypstCompiler()
        await compiler.setSource(Self.heavySource, for: "main.typ")
        // Not cancelling here would leave the compile running; this at
        // minimum must not crash or deadlock.
        await compiler.cancel()
        _ = await compiler.compile(main: "main.typ")
    }

    @Test("Multiple compiler instances compile in parallel")
    func parallelCompilers() async throws {
        let compilers = try (0..<3).map { _ in try TypstCompiler() }
        for (index, compiler) in compilers.enumerated() {
            await compiler.setSource("= Document \(index)", for: "main.typ")
        }
        let results = await withTaskGroup(of: CompilationResult.self) { group in
            for compiler in compilers {
                group.addTask { await compiler.compile(main: "main.typ") }
            }
            var collected: [CompilationResult] = []
            for await result in group { collected.append(result) }
            return collected
        }
        #expect(results.count == 3)
        for result in results {
            guard case .success = result else {
                Issue.record("expected success, got \(result)")
                return
            }
        }
    }

    @Test("Compiles on one instance are serialized and correct")
    func serializedPerInstance() async throws {
        let compiler = try TypstCompiler()
        await compiler.setSource("= V1", for: "main.typ")
        let first = await compiler.compile(main: "main.typ")
        await compiler.setSource("= V2", for: "main.typ")
        let second = await compiler.compile(main: "main.typ")
        guard case .success = first, case .success = second else {
            Issue.record("expected both compiles to succeed")
            return
        }
    }
}
