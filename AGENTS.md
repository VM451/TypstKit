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

- M0 VALIDATED (macOS + iOS simulator + consumer integration at iOS 16).
- M1 core compile, M3 fonts/packages — complete and tested.
- M2 DONE: public repo github.com/VM451/TypstKit, tag 0.1.0 pushed,
  GitHub release published with the 803 MB four-slice XCFramework asset,
  and a fresh consumer project validated end-to-end (`.package(url:)` ->
  first PDF, checksum verified). Commit after release-asset rewrite:
  `build(release): point binary target at 0.1.0 release asset`.
- CI: .github/workflows/ci.yml (rust tests, all slices, swift test,
  conformance, iOS-sim job, audit/licences hygiene). Untested on runners
  — first real run may need fixes.
- Physical-device validation still blocked: app signed+installed on iPad
  _A1Y_ but launch needs manual unlock; device connection also flaky.
  Retry `xcrun devicectl device process launch --device
  00008101-001E31C00CA3A01E dev.typstkit.TypstKitDemo` when unlocked.
- NEXT: physical-device validation; size optimization (zip 803 MB,
  linked slice ~56 MB); DocC docs; visionOS tier-3 (nightly build-std);
  HTML export stays M6.

## Size optimization: bitcode stripping (proven, rollout in progress)

- Root cause of the ~800 MB distribution: every object compiled with
  cargo fat LTO carries an embedded `__LLVM,__bitcode` section. It is
  pure dead weight: LTO already consumed it rustc-side, and Apple's
  linker CANNOT parse rust's newer LLVM bitcode (`Not an int attribute`
  error from nm) — so ld never uses it. Measured: 52.6% of the main
  crate object, ~79% of typical dependency objects, 72% of the whole
  macOS arm64 archive.
- `-C embed-bitcode=no` is REJECTED as incompatible with `-C lto`, so
  post-processing is the only path.
- Tooling landed: `scripts/strip-bitcode.py` (python ar parser/rewriter
  handling BSD extended names + duplicate members; apple `ar` has NO -N
  flag so extraction-by-index is impossible — hence the parser) and
  `scripts/strip-xcframework-bitcode.sh` (thins, strips, re-lipos every
  slice in place). rust-objcopy needs
  DYLD_FALLBACK_LIBRARY_PATH=~/.rustup/toolchains/stable-aarch64-apple-darwin/lib
  or it dies with libLLVM.dylib missing.
- Validated: stripped archive 312 -> 91 MB macOS arm64; C link test
  pulling 20 FFI symbols links and runs.
- COMPLETE: strip validated end-to-end and shipped as release 0.1.1.
  swift test 24/24 passed against stripped slices from a clean .build;
  fresh consumer validated 0.1.1 (`.package(url:)` -> checksum-verified
  download -> first PDF). Zip: 766 MB (0.1.0) -> 226 MB (0.1.1).
  Checksum 0.1.1: d4894ceda071a8ef5a4a30bf3e6ac5a7a26fd1341e917b757a5223d81abcb3a8
  Release id 468437172. The 0.1.0 release still exists with the
  unstripped asset; 0.1.1 supersedes it (consider deleting 0.1.0 or
  marking it pre-release).
- IMPORTANT: build-xcframework.sh does NOT strip automatically yet.
  After any slice rebuild, rerun scripts/strip-xcframework-bitcode.sh
  before scripts/release.sh. Better: integrate the strip into
  build-xcframework.sh directly at assembly time.
- Credential note: `security find-internet-password -s github.com`
  HANGS when the keychain is locked; use
  `printf 'protocol=https\nhost=github.com\n\n' | git credential fill`
  instead (works non-interactively). `timeout` does not exist on macOS.

- RELEASE FLOW NOTE: 0.1.1 asset upload + consumer validation complete. DocC catalog landed (Sources/TypstKit/TypstKit.docc). CI running on runners — first full run UNVERIFIED at this writing; check https://github.com/VM451/TypstKit/actions and fix runner issues as they surface.
  Remaining known work: integrate strip into build-xcframework.sh;
  physical-device validation (still blocked); DocC docs; visionOS
  tier-3; delete or demote the 0.1.0 GitHub release.

## visionOS (tier-3) — validated and shipped in 0.2.0

- Build path: nightly toolchain + `-Zbuild-std` (installed
  `nightly --profile minimal --component rust-src`). Script handles it
  with `--with-tier3`.
- psm 0.1.32 (via stacker <- typst-eval) fails on visionos: its asm
  platform conditional knows darwin/macos/ios/tvos but NOT visionos,
  falling into ELF directives Mach-O rejects. Workaround integrated in
  build-xcframework.sh: `CFLAGS_<target with underscores>=-DCFG_TARGET_OS_ios`
  — visionOS arm64 uses identical Mach-O aapcs64 assembly. Proper fix
  should be upstreamed to psm eventually.
- DEVELOPER_DIR must be exported for tier-3 cc builds (cc crate SDK
  detection invokes xcrun; xcode-select here points at CLT).
- XROS_DEPLOYMENT_TARGET=1.0 for full device coverage (visionOS 27
  era toolchain still accepts it; objects verified platform 11 device /
  12 simulator, minos 1.0).
- Nested agent-heavyweight DEADLOCKS: never wrap build-xcframework.sh
  itself in agent-heavyweight — the script already serializes internally.
- Do NOT re-strip an already-copied xcframework slice: strip happens in
  place at assembly; the archives in rust/target stay pristine.
- scripts/test-visionos-sim.sh runs the compile on the visionOS
  simulator (needs `xcodebuild -downloadPlatform visionOS` once, multi-GB).
- Release 0.2.0 = six slices, 300 MB zip, checksum
  dece304a2e6444163ed31c27a77c77c0fe12207956c9dc114a84c6e8e934486b
