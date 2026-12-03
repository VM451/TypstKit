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

- M0 VALIDATED — macOS, iOS simulator (runtime screenshot proof), and
  consumer integration at the iOS 16 minimum. Final release XCFramework
  passes scripts/validate-release.sh 5/5: slice integrity (iOS 16.0 /
  macOS 13.0 embedded, correct sentinel), swift test 24/24, cargo test
  9/9 (incl. RSS leak check + 2000-deep recursion stress), conformance
  13/13 byte-identical SVG / pixel-identical PNG, demo consumer build.
  Physical-device validation: app signed+installed on iPad _A1Y_, but
  launch blocked on manual device unlock — retry devicectl launch when
  the user unlocks it, then capture the TYPSTKIT-VALIDATION os_log line.
- Min OS decided: iOS 16 / macOS 13. x86_64-apple-ios (Intel sim) is
  tier-2 — do not reclassify it with the nightly targets.
- M2 release mechanics proven: scripts/release.sh zips (547 MB) +
  checksums correctly; publishing blocked on git remote (user decision).
- M3 package system complete incl. FR-15 custom providers and FR-16
  progress events; tar extraction hardened (caps, PAX, sanitization).
- NEXT: physical-device validation when unlocked; git remote + first
  GitHub release (scripts assume VM451/TypstKit placeholder); Catalyst
  slices (macabi tier-2) as a fast follow; conformance corpus growth;
  size optimization investigation (embedded-fonts off, icu trimming);
  M5 DocC/CI. HTML export stays out of v1 API (M6).
