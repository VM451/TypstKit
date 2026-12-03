# TypstKit

Native Typst for Apple platforms — embeds the **upstream, unmodified** Typst
compiler (Rust) as a pre-built XCFramework with an idiomatic async Swift API.

> Unofficial wrapper. "Typst" is a trademark of the Typst project.

```swift
import TypstKit

let compiler = try TypstCompiler()
try await compiler.setSource("= Hello\n#lorem(40)", for: "main.typ")

switch await compiler.compile(main: "main.typ") {
case .success(let document, let warnings):
    let pdf: Data   = try document.exportPDF()
    let png: Data   = try document.renderPage(0, pixelsPerPoint: 2)
    let svg: String = try document.exportSVG(page: 0)
case .failure(let diagnostics):
    diagnostics.forEach { print($0.message) }
case .cancelled:
    break
}
```

Status: **Milestone 0/1 in progress** — see `docs/PRD.md`.

## Layout

- `Package.swift` — SwiftPM manifest (binaryTarget + generated FFI + public API)
- `Sources/TypstKit/` — hand-written public Swift API
- `Sources/TypstKitFFI/` — UniFFI-generated Swift bindings (regenerate, don't edit)
- `Sources/TypstKitFFIC/` — clang shim carrying the generated FFI header
- `rust/typst-kit-core/` — thin Rust glue crate over upstream typst crates
- `scripts/build-xcframework.sh` — builds all slices, assembles `TypstKitFFICore.xcframework`
- `scripts/generate-bindings.sh` — regenerates UniFFI bindings + FFI header

## Hacking

Requires: Rust stable (+nightly for tier-3 targets), Xcode, macOS.

```sh
cd rust && cargo test -p typst-kit-core   # pure-Rust validation
scripts/build-xcframework.sh              # tier-2 slices (macOS, iOS, iOS-sim)
scripts/generate-bindings.sh              # regenerate Swift bindings
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

Bundled Typst version: **0.15.1** (`TypstCompiler.typstVersion`).
