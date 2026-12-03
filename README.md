<div align="center">
<img src="assets/readme/hero.svg" width="100%" alt="TypstKit — compile Typst documents to PDF, SVG and PNG inside your iOS, macOS and visionOS app" />
</div>

<br/>

TypstKit embeds the **unmodified upstream [Typst](https://typst.app) 0.15.1
compiler** as a prebuilt XCFramework, behind an idiomatic Swift 6 API. The
test corpus renders **byte-identical SVG and pixel-identical PNG output**
compared to the official `typst` CLI — because it *is* the same compiler.

## Quick start

Add the package — consumers need nothing but SwiftPM:

```swift
.package(url: "https://github.com/VM451/TypstKit", from: "0.2.0")
```

Then compile your first document:

```swift
import TypstKit

let compiler = try TypstCompiler()
await compiler.setSource("= Hello\n#lorem(40)", for: "main.typ")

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

## Why not a rewrite?

Typst's layout engine, math typesetting, text shaping, show/set rules,
scripting language and incremental compilation are large and subtle; a Swift
rewrite drifts from upstream with every release. TypstKit instead wraps the
upstream Rust implementation through a small FFI layer, and proves fidelity
with a conformance harness that diffs output against the official CLI
(see `scripts/conformance.sh`).

<div align="center">
<img src="assets/readme/how-it-works.svg" width="100%" alt="How TypstKit works — your app talks to the Swift API, which crosses a small UniFFI FFI boundary into the unmodified upstream Typst compiler and exports PDF, SVG and PNG" />
</div>

## Features

- **Upstream fidelity** — the real compiler, pinned `=0.15.1`, unmodified
- **Idiomatic Swift 6 API** — `async`/`await`, `Sendable`, typed errors,
  structured diagnostics with UTF-8/UTF-16 ranges
- **PDF, PNG, SVG export** — HTML export is planned later (milestone 6,
  experimental upstream)
- **Multi-file projects** — in-memory virtual files, optionally overlaid on
  a disk directory (security-scoped URL friendly)
- **`@preview` packages** — download-on-demand from the official registry
  with MD5 verification, atomic caching, offline reuse; pre-bundled and
  fully offline modes
- **Fonts** — embedded Typst defaults plus custom font blobs/paths and
  optional system fonts
- **Cancellation** — `Task` cancellation cooperatively interrupts compiles
- **Panic containment** — Rust panics never cross the FFI boundary
- **App Store safe** — static linking, no JIT, no private APIs, privacy
  manifest included, network use only when package download is enabled

## Platform support

| Platform              | Status                          |
| --------------------- | ------------------------------- |
| macOS 13+ (arm64/x86_64) | validated end-to-end         |
| iOS/iPadOS 16+ device | slice validated; on-device app validation in progress |
| iOS Simulator         | validated end-to-end            |
| Mac Catalyst          | slices built and linked         |
| visionOS 1+           | slices built and linked (tier-3 nightly build) |

## Configuration

```swift
var configuration = TypstCompiler.Configuration()
configuration.packages = .downloadOnDemand(cache: .automatic)  // or .disabled / .prebundled(at:)
configuration.fonts.includeSystem = true                       // default: embedded only
configuration.fonts.data = [fontData]                          // Data blobs
configuration.fonts.fileURLs = [fontsDirectory]                // font files or directories
configuration.inputs = ["title": "Report"]                     // visible as sys.inputs

let compiler = try TypstCompiler(configuration: configuration)
```

Cancellation uses ordinary structured concurrency:

```swift
let task = Task { await compiler.compile(main: "main.typ") }
task.cancel()  // the compile stops cooperatively and yields .cancelled
```

## Building from source

Requirements: Xcode, a Rust toolchain (`rustup`), and the target triples in
`scripts/build-xcframework.sh`.

The example app project is generated: run `xcodegen generate` inside
`Examples/TypstKitDemo/` before opening it.

```sh
scripts/build-xcframework.sh   # all tier-2 slices, release, into build/xcframework/
scripts/generate-bindings.sh   # regenerate UniFFI Swift bindings after FFI changes
swift test                     # full Swift test suite (macOS)
scripts/conformance.sh         # diff corpus output against the official typst CLI
scripts/test-ios-sim.sh        # compile a document on the iOS Simulator
```

Bump the pinned Typst version in `rust/typst-kit-core/Cargo.toml`, rebuild,
regenerate, and run the conformance suite — the upgrade path is mechanical
by design (PRD section 10).

## Repository layout

```
Package.swift             SwiftPM manifest (binary target + Swift layer)
Sources/TypstKit/         public Swift API (actors, diagnostics, packages)
Sources/TypstKitFFI/      generated UniFFI bindings — do not edit
rust/typst-kit-core/      Rust FFI crate: custom World, engine, exports
Tests/TypstKitTests/      swift-testing suites
Tests/Conformance/corpus/ fidelity corpus diffed against the official CLI
scripts/                  build, bindings, release, conformance, sim harness
Examples/TypstKitDemo/    minimal iOS app consuming the package via SwiftPM
docs/PRD.md               the product requirements document
```

## License and notices

Typst itself is Apache-2.0; TypstKit is an **unofficial** wrapper — "Typst"
is a trademark of the Typst project. Bundled fonts carry their own licenses
(mostly OFL). Registry packages downloaded at runtime have per-package
licenses; apps that pre-bundle packages must surface those licenses in their
acknowledgements.
