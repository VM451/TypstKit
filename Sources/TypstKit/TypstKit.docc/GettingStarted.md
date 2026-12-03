# Getting Started

Add TypstKit to your app and render your first PDF.

## Add the dependency

In Xcode: File → Add Package Dependencies, enter
`https://github.com/VM451/TypstKit`. Or in Package.swift:

```swift
.package(url: "https://github.com/VM451/TypstKit", from: "0.1.1")
```

TypstKit ships as a pre-built binary target — no Rust toolchain is needed.
Supported platforms: iOS 16+, macOS 13+, Mac Catalyst, all simulators.

## Compile a document

A ``TypstCompiler`` instance is an actor holding a long-lived compiler
world: virtual files, fonts, package resolution and the memoization cache
that makes recompiles fast. Create one per document-editing session and
keep it alive:

```swift
let compiler = try TypstCompiler()
await compiler.setSource("= Report\n#lorem(80)", for: "main.typ")
await compiler.setFile(imageData, for: "logo.png")

let result = await compiler.compile(main: "main.typ")
```

Multi-file projects work through the same virtual file system: any path
you write is visible to `import` and file references in the document. For
projects on disk, set ``TypstCompiler/Configuration/projectRoot`` —
in-memory files shadow on-disk ones, which is exactly what an editor with
dirty buffers needs.

## Export

A successful compile yields a ``TypstDocument``:

```swift
let pdf = try document.exportPDF(.init(pages: [1, 2]))
let png = try document.renderPage(0, pixelsPerPoint: 2.0) // 2x retina
let svg = try document.exportSVG(page: 0)
```

PDF options cover page ranges, document identifiers, fixed timestamps for
reproducible output, tagged PDF and PDF/A / PDF/UA standards where
upstream supports them — see ``PDFExportOptions``.

## Recompile incrementally

Because the compiler keeps its memoization cache, small edits recompile
in tens of milliseconds: update the source and compile again.

```swift
await compiler.setSource(editedSource, for: "main.typ")
let updated = await compiler.compile(main: "main.typ")
```

## Cancellation

Compilation is cooperative with Swift structured concurrency: cancelling
the enclosing task stops the compile and yields ``CompilationResult/cancelled``.

```swift
let task = Task { await compiler.compile(main: "main.typ") }
task.cancel()
```
