# ``TypstKit``

Compile Typst documents to PDF, SVG and PNG in native Apple apps — powered by the unmodified upstream Typst compiler.

## Overview

TypstKit embeds the original Rust-based Typst compiler as a statically linked XCFramework and exposes it through a small, idiomatic async Swift API. There is no Swift reimplementation: output matches the official Typst CLI byte-for-byte for the same inputs, fonts and package versions.

Consumers need no Rust toolchain — add one SwiftPM dependency and compile your first document in minutes:

```swift
import TypstKit

let compiler = try TypstCompiler()
await compiler.setSource("= Hello\n#lorem(40)", for: "main.typ")

switch await compiler.compile(main: "main.typ") {
case .success(let document, let warnings):
    let pdf = try document.exportPDF()
    let png = try document.renderPage(0, pixelsPerPoint: 2)
    let svg = try document.exportSVG(page: 0)
case .failure(let diagnostics):
    diagnostics.forEach { print($0.message) }
case .cancelled:
    break
}
```

The bundled Typst version is available as ``TypstKit/typstVersion``.

## Topics

### Essentials

- <doc:GettingStarted>
- ``TypstCompiler``
- ``TypstDocument``
- ``CompilationResult``
- ``TypstError``

### Documents and export

- ``PDFExportOptions``
- ``PDFStandard``

### Diagnostics

- <doc:Diagnostics>
- ``TypstDiagnostic``
- ``Severity``

### Fonts

- <doc:Fonts>
- ``TypstCompiler/Configuration/Fonts``

### Packages

- <doc:Packages>
- ``PackageResolution``
- ``PackageProvider``
- ``PackageDownloader``
- ``PackageCache``
- ``TypstPackageSpec``
