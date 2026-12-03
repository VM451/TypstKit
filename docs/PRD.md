PRD: TypstKit – Native Swift Package for Typst
Working name: TypstKit. Status: Draft v1. Platforms: iOS, iPadOS, macOS (plus Mac Catalyst and visionOS as secondary targets).
1. Summary
TypstKit is a Swift package that lets native Apple apps compile Typst documents (to PDF, SVG, PNG and optionally HTML) by embedding the original, unmodified Typst compiler (written in Rust), not a Swift reimplementation. The Rust code is built once into an XCFramework and exposed through a small, idiomatic, async Swift API. Developers add one SwiftPM dependency and get Typst.
2. Background and Problem
Typst (github.com/typst/typst) is a modern markup-based typesetting system. Apple-platform apps that want Typst today have three bad options: shell out to the CLI (impossible on iOS/iPadOS and sandboxed macOS), run it in a web view via WASM (slow, awkward, no native file access), or rewrite it in Swift.
A previous attempt to rewrite Typst in Swift worked partially but behaved inconsistently. Typst's layout engine, math, text shaping, show/set rule system, scripting language and incremental compilation (comemo) are large and subtle; a rewrite will always drift from upstream and fall behind with every release.
Decision: do not rewrite. Wrap the upstream Rust implementation and ship it as a Swift package.
3. Goals
1.  Upstream fidelity. Output matches the official Typst CLI for the same inputs, fonts and package versions.
2.  One-line integration. .package(url:) in SwiftPM, no Rust toolchain required for consumers.
3.  Native Swift API. async/await, Sendable, typed errors, structured diagnostics.
4.  All Apple platforms. iOS, iPadOS, macOS (arm64 + x86_64), Mac Catalyst, visionOS; simulators included.
5.  Sustainable upgrades. Bumping to a new Typst release should be a mostly mechanical, scripted task.
6.  App Store safe. Static linking, no JIT, no private APIs, privacy manifest included.
4. Non-Goals
- Rewriting or forking Typst's compiler logic in Swift.
- Shipping an editor, preview UI or syntax highlighter (may be a separate package later).
- Exposing the Typst CLI features (typst watch, typst init, typst update).
- Linux, Windows and Android support in v1.
- Bundling the whole typst/packages repository inside the app by default (see 7.4).
5. Target Users
- Indie and app developers building notes, document, resume, report or education apps: render Typst to PDF/image inside their app.
- The package owner's own native apps: reliable Typst rendering with minimal maintenance.
- Power users with sandboxed apps: use Typst packages (@preview/...) offline after first download.
6. Architecture
6.1 Layers
    Swift App
       |
    TypstKit (Swift)         - public API, actors, async, error mapping
       |
    TypstKitFFI (generated)  - Swift bindings to the Rust layer
       |
    TypstKitCore (Rust)      - thin glue crate depending on upstream `typst` crates
       |
    upstream typst, typst-pdf, typst-svg, typst-render, typst-kit, typst-assets
6.2 Key decisions
- Compiler source: upstream Typst crates, pinned by version in Cargo.lock, unmodified — fidelity and easy upgrades.
- Glue layer: small Rust crate typst-kit-core implementing a custom World — Typst is a library; the CLI's file-system assumptions don't fit sandboxed apps.
- Swift binding: UniFFI (preferred) or swift-bridge / hand-written C ABI with cbindgen — final choice in Milestone 0.
- Distribution: pre-built XCFramework as a SwiftPM binaryTarget, hosted on GitHub Releases with checksum — consumers need no Rust toolchain.
- Linking: static library — App Store friendly, no dynamic loading.
6.3 Rust build targets
- macOS Apple Silicon: aarch64-apple-darwin
- macOS Intel: x86_64-apple-darwin
- iOS/iPadOS device: aarch64-apple-ios
- iOS Simulator (Apple Silicon): aarch64-apple-ios-sim
- iOS Simulator (Intel): x86_64-apple-ios
- Mac Catalyst: aarch64-apple-ios-macabi, x86_64-apple-ios-macabi
- visionOS (secondary): aarch64-apple-visionos, aarch64-apple-visionos-sim
tvOS and watchOS are out of scope for v1.
7. Functional Requirements
7.1 Compilation
- FR-1 Compile a Typst source string (main file) to a TypstDocument object.
- FR-2 Export a document to PDF (options: PDF/A standards where upstream supports them, page ranges, document identifier, timestamp), SVG per page, and PNG/raster per page at a given scale (pixels per point).
- FR-3 Optional: HTML export behind a feature flag, experimental upstream.
- FR-4 Multi-file projects: virtual file system (in-memory dictionary of path -> Data) and/or a root directory URL (security-scoped bookmarks supported).
- FR-5 Support sys.inputs (key/value strings passed into the document).
- FR-6 Incremental recompilation: a long-lived TypstCompiler instance reuses Typst's memoization cache so re-compiling after small edits is fast, as in typst watch.
- FR-7 Cancellation: a running compile can be cancelled via Swift structured concurrency (Task.cancel).
7.2 Diagnostics
- FR-8 Errors and warnings as structured values: severity, message, hints, file, line/column range (UTF-8 and UTF-16 offsets for easy NSRange mapping), stack trace.
- FR-9 Never crash the host app: Rust panics are caught at the FFI boundary and surfaced as a Swift error.
7.3 Fonts
- FR-10 Embedded default fonts from typst-assets enabled by default, with a build flag to exclude them and shrink binary size.
- FR-11 Load additional fonts from: font file URLs, Data blobs, app bundle, optionally system fonts.
- FR-12 Font search results deterministic: same set of fonts yields same output.
7.4 Packages (typst/packages)
- FR-13 Download on demand (default): resolve @preview/name:version from the official registry, cache in Application Support or Caches, verify, unpack, reuse offline.
- FR-14 Pre-bundled: host ships a chosen subset of packages in the app bundle.
- FR-15 Custom resolver: host supplies a Swift protocol implementation (PackageProvider).
- FR-16 Expose progress and errors for package downloads; allow disabling network entirely.
- FR-17 API to list cached packages and clear the cache.
7.5 Concurrency and Threading
- FR-18 Public API is async and Sendable-correct under Swift 6 strict concurrency. Compilation runs off the main thread.
- FR-19 Compilation runs on a thread with a large stack; size configurable with a safe default.
- FR-20 A single TypstCompiler is an actor; multiple instances can compile in parallel.
8. Proposed Public API (sketch)
    import TypstKit
    let compiler = try TypstCompiler(configuration: .init(
        fonts: .default,
        packages: .downloadOnDemand(cache: .automatic),
        inputs: ["title": "Report"]
    ))
    try await compiler.setSource("= Hello\n#lorem(40)", for: "main.typ")
    try await compiler.setFile(imageData, for: "logo.png")
    let result = try await compiler.compile(main: "main.typ")
    switch result {
    case .success(let document, let warnings):
        let pdf: Data   = try document.exportPDF(.init())
        let png: Data   = try document.renderPage(0, pixelsPerPoint: 2)
        let svg: String = try document.exportSVG(page: 0)
    case .failure(let diagnostics):
        diagnostics.forEach { print($0.message, $0.range) }
    }
Design rules: value types for results, typed TypstError, no Rust types leaking, PackageProvider/FontProvider/FileProvider protocols for customization.
9. Non-Functional Requirements
- Fidelity: for the test corpus, output equivalent to the official Typst CLI of the same version (pixel diff tolerance for PNG, structural diff for PDF/SVG).
- Performance: cold compile of a one-page document under ~1s on iPhone-class device; incremental recompile well under 100ms; validated in Milestone 1.
- Binary size: per-slice size tracked in CI; release profile uses LTO, codegen-units=1, strip; embedded fonts optional.
- Memory: no leaks across repeated compiles; documented peak memory for large documents.
- Safety: no unsafe outside FFI glue; no panics crossing the boundary.
- Privacy: PrivacyInfo.xcprivacy included; network only when package download enabled.
- Min OS: set in Milestone 0 (proposal: iOS 16 / macOS 13).
- Swift: Swift 6 language mode compatible; Xcode current stable.
10. Build, Release and Versioning
- Repository layout: Package.swift, Sources/TypstKit, rust/typst-kit-core, scripts/build-xcframework.sh, Tests/, Examples/.
- Build script: one command builds all target triples, runs lipo per platform, generates Swift bindings, assembles TypstKitFFI.xcframework.
- CI (GitHub Actions macOS runners): build all slices, test on macOS and iOS Simulator, checksum, publish release asset, update Package.swift binary target URL.
- Versioning: semver; bundled Typst version in release notes and as TypstKit.typstVersion. Typst minor bump normally triggers TypstKit minor bump.
- Upgrade workflow: bump crate versions -> rebuild -> conformance suite -> fix World/API drift -> release.
- Dependency hygiene: cargo audit and cargo deny in CI.
11. Testing and Quality
1.  Conformance suite: corpus of .typ files compiled by both official CLI and TypstKit; outputs diffed automatically.
2.  Unit tests for the Swift layer: errors, diagnostics mapping, cancellation, file providers.
3.  Package tests: resolution, caching, offline mode, corrupted download handling.
4.  Platform tests: macOS, iOS Simulator, at least one physical iOS device before releases.
5.  Stress tests: deep recursion, huge documents, many images, rapid repeated recompiles.
6.  Example apps: minimal macOS and iOS sample apps as integration tests and documentation.
12. Licensing and Compliance
- Typst is Apache-2.0; TypstKit license TBD (MIT or Apache-2.0 recommended); must include upstream notices.
- Bundled fonts carry own licenses (mostly OFL); ship THIRD_PARTY_LICENSES generated from cargo about or similar.
- Packages in typst/packages each have own license; download-on-demand avoids redistribution.
- "Typst" is a trademark of the Typst project; make clear this is an unofficial wrapper.
13. Risks and Mitigations
- Upstream API changes: pin versions; thin glue crate; conformance suite; upgrade script.
- Binary size too large: feature flags, optional fonts, LTO and strip, report sizes in CI.
- Deep recursion crashes: large-stack worker thread; catch-all error handling; stress tests.
- Rust tier-3 targets (visionOS) need nightly toolchain: mark secondary; build only on tagged releases.
- Package download blocked: pre-bundle and custom provider options.
- Memory pressure on older iPhones: memory benchmarks, ability to evict compile cache.
- Binding generator limitations: keep FFI surface tiny; hand-write public Swift layer on top.
14. Milestones
0. Spike: pick binding approach; compile "Hello Typst" to PDF on macOS, iOS device and simulator; measure binary size.
1. Core compile: custom World, in-memory files, embedded fonts, PDF/SVG/PNG export, structured diagnostics.
2. XCFramework and SwiftPM: build script, all slices, checksum release, consumable via .package(url:).
3. Fonts and packages: system/custom fonts, @preview download and cache, pre-bundle and custom provider.
4. Hardening: cancellation, panic safety, incremental compile, conformance suite, performance benchmarks.
5. v1.0: docs (DocC), example apps, privacy manifest, license files, CI automation.
6. Later: HTML export, Linux, preview-view package, SwiftUI helpers.
15. Success Metrics
- 100% of the conformance corpus matches the official CLI within tolerance.
- A new Typst release is integrated and released in under one working day.
- A fresh app adds the package and renders its first PDF in under 10 minutes, without installing Rust.
- Zero crashes attributed to the Rust layer over a full release cycle.
16. Open Questions
1.  UniFFI vs swift-bridge vs hand-written C ABI: decide in Milestone 0.
2.  Include embedded fonts by default, or ship as separate optional package target?
3.  Minimum OS versions.
4.  Which export formats are required for v1 (PDF, PNG, SVG assumed; HTML optional)?
5.  Should the package offer a typst query / metadata extraction API?
6.  Should pre-bundled package vendoring ship as a SwiftPM build-tool plugin or plain script?
7.  Package name and license choice.
