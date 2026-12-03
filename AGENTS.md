# TypstKit — agent notes

Swift package embedding the upstream, unmodified Typst compiler (Rust,
pinned =0.15.1) as an XCFramework. PRD: `docs/PRD.md`.

## Layout

- `rust/typst-kit-core/` — glue crate: custom World (in-memory files +
  package cache dir), compile on large-stack worker thread with
  cancellation + panic containment, TypstDocument exports PDF/PNG/SVG.
  UniFFI proc-macro API surface.
- `rust/typst-kit-core/examples/export.rs` — CLI-ish exporter for
  conformance diffing (`export in.typ out-prefix`).
- `rust/uniffi-bindgen-tool/` — pinned uniffi CLI for binding generation.
- `Sources/TypstKitFFI/TypstKitFFI.swift` — GENERATED, do not edit
  (scripts/generate-bindings.sh).
- `Sources/TypstKitFFIC/` — clang shim: generated header + modulemap.
- `Sources/TypstKit/` — hand-written public API (TypstCompiler actor,
  TypstDocument, diagnostics, errors).
- `build/xcframework/TypstKitFFICore.xcframework` — assembled binary target
  (gitignored; Package.swift falls back to a release URL when absent).

## Commands

```sh
cd rust && cargo test -p typst-kit-core          # pure-Rust validation (fast after first build)
scripts/generate-bindings.sh debug               # regenerate bindings from a host build
scripts/build-xcframework.sh                     # release, all tier-2 slices (LONG: ~30-60min)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

**Host quirks:** xcode-select → CLT; swift test/xcodebuild need
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Heavyweight
builds MUST go through `~/.agents/bin/agent-heavyweight`. Release cargo
builds need deployment-target env (script sets it: macOS/iOS/Catalyst 27.0,
visionOS XROS 27.0).

## Facts that cost time to learn — don't rediscover

- typst/typst-pdf/typst-svg/typst-render/typst-kit pinned `=0.15.1` exactly,
  matching the homebrew typst CLI for conformance diffing.
- uniffi 0.33: `Vec<u8>`→`Data`; error enum variants are UpperCamelCase in
  Swift (`.InvalidInput`); method names lowerCamelCase; generates
  `<Module>.swift` + `<FFIModule>.h` + `<FFIModule>.modulemap` — SwiftPM
  needs the modulemap renamed to `module.modulemap` (script handles).
  `--config` flag is NOT for per-crate config anymore; crate-root
  `uniffi.toml` is auto-discovered — don't pass --config.
- `Spanned` field is `.v` not `.value`; `typst Str` keys for inputs Dict,
  not EcoString; `fs::read` Vec<u8> needs `Bytes::new()` wrap for FileStore.
- typst-kit non-default features needed: embedded-fonts, datetime
  (scan-fonts/universe-packages also enabled).
- Conformance smoke (tmp corpus): SVG byte-identical to CLI, PNG zero
  pixel diffs, PDF same pages/fonts within 1% size (timestamps/IDs only).

## Status / roadmap

- M0 spike: macOS end-to-end DONE (6+6 tests green). Remaining: release
  slices, iOS-sim/device validation, size measurement.
- FR-6 note: FileStore + fonts + library are long-lived across compiles,
  but `files.reset()` runs per compile — verify comemo cache hit rates
  before optimizing; typst-cli watch semantics are the reference.
- Cancel-while-queued race documented in TypstCompiler.compile (M4).
- HTML export feature exists in Rust (`--features html`) but is not yet
  exposed in the Swift config.
