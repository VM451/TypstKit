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
- Real-world conformance: 92-page Thai co-op report (complex-script
  shaping, system fonts, 31 assets) — pages 1/2/92 pixel-identical to CLI.
- FR-6 measured (debug): cold 663ms, warm no-op 709us, small-edit 25ms —
  memoization survives compiles (typst-cli watch semantics).
- typst wraps file errors as `failed to load file (<raw>)` — the
  missing-package sentinel is always paren-wrapped in practice; extract
  tokens by terminating at spec-invalid characters, NOT whitespace.
- `simctl spawn` runs raw ios-sim binaries directly (no app bundle);
  spawned processes see host /tmp paths. Harness: scripts/test-ios-sim.sh.
- Registry: packages.typst.org/<ns>/<name>-<version>.tar.gz, gzip tar,
  content-md5 header for verification.
- Signing on this host: Apple Development cert + team TV65VT5D4V work with
  `-allowProvisioningUpdates` for the iPad (_A1Y_ iPad10th gen, iOS 27.2.1).
  xcodegen 2.46 is installed for generating example projects.
- xcodegen app projects need GENERATE_INFOPLIST_FILE: YES or an explicit
  Info.plist or code signing fails with a confusing error.

## Binary size measurements (fat LTO, codegen-units=1, strip)

- Static archives are ~299 MB per ios slice / ~602 MB macos lipo — these
  are misleading; the linker dead-strips per object.
- Linked+stripped into a trivial binary: 56 MB for both macos-arm64 and
  ios-arm64 (without dropping embedded fonts). Dominated by typst's own
  icu/hayro/font data. `embedded-fonts` cargo feature gates the font
  payload (FR-10) but the compiler data dominates regardless.

## Status / roadmap

- M0 VALIDATED on macOS + iOS simulator + demo app:
  - swift test 17/17 green against release XCFramework (compile,
    concurrency/cancellation, package spec/cache/download, end-to-end
    @preview download-on-demand compile against live registry).
  - iOS sim: raw export example compiles under simctl spawn, SVG
    byte-identical to CLI; TypstKitDemo app (Examples/TypstKitDemo,
    xcodegen) consumes the package via local SwiftPM path, compiles a
    doc in ~42ms on sim and renders the page in SwiftUI. Physical iPad
    install+signing verified; launch requires manual device unlock.
  - M0 decision: min OS iOS 16 / macOS 13 (PRD section 9 proposal accepted).
- IN PROGRESS (as of 2026-12-03 late): clean rebuild of all 4 tier-2
  release slices with corrected deployment targets (was 27.0, now iOS
  16.0 / macOS 13.0). cargo does not fingerprint env vars — target dirs
  were cleaned. Log: /tmp/xcf-rebuild-minos.log. Backup of validated v27
  XCFramework: /tmp/typstkit-xcf-v27-backup. After completion:
  re-verify sentinel strings in all slices, re-run swift test, drop
  demo app deploymentTarget back to 16-17, re-run sim harness.
- NEXT after rebuild: physical-device validation (iPad launch), then
  M2 release mechanics (release.sh dry run), conformance corpus in-repo,
  tar-extraction security audit (path traversal, memory bounds), stress
  tests (M4), DocC + example polish (M5).
- Cancel-while-queued race documented in TypstCompiler.compile (M4).
- HTML export feature exists in Rust (`--features html`) but is not yet
  exposed in the Swift config — wire-up is done, needs validation.
