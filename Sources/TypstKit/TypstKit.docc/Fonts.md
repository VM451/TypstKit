# Fonts

Control exactly which fonts documents can use.

## Embedded fonts

By default TypstKit ships the upstream embedded font set (Libertinus
Serif, New Computer Modern, DejaVu Sans Mono and others), so documents
render identically everywhere with zero setup.

## System fonts

System fonts are opt-in because they make output depend on the host
machine:

```swift
var configuration = TypstCompiler.Configuration()
configuration.fonts.includeSystem = true
```

## Custom fonts

Provide font files or raw data at configuration time — before the first
compile:

```swift
configuration.fonts.fileURLs = [bundleFontsDirectory]
configuration.fonts.data = [variableFontData]
```

Font file URLs may point at individual font files or directories, which
are scanned recursively. Accepted formats are the ones upstream Typst
accepts: TTF, OTF, TTC, OTC.

## Determinism

Given the same font set, search results are deterministic and output is
reproducible across runs and machines. If reproducible artifacts matter,
prefer embedded plus explicitly provided fonts over system fonts, and pin
a fixed timestamp in ``PDFExportOptions``.
