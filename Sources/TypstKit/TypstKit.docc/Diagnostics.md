# Diagnostics

Errors, warnings and hints as structured, editor-ready values.

## Structured results

Compilation never throws for document problems. Instead,
``CompilationResult`` carries either the document plus warnings, or the
full diagnostic list — errors first, each tagged by ``Severity``:

```swift
switch await compiler.compile(main: "main.typ") {
case .success(let document, let warnings):
    for warning in warnings { annotate(warning) }
case .failure(let diagnostics):
    for diagnostic in diagnostics { annotate(diagnostic) }
case .cancelled:
    break
}
```

## Ranges for editors

Each ``TypstDiagnostic`` carries the file plus ``TypstDiagnostic/utf8Range``
and ``TypstDiagnostic/utf16Range`` offsets and line/column when upstream
provides them. UTF-16 offsets map directly onto `NSRange`, which is what
`NSTextView` and `UITextView` need:

```swift
if let range = diagnostic.utf16Range {
    let nsRange = NSRange(range, in: textView.text)
    textView.layoutManager.addTemporaryAttribute(
        .underlineColor, value: NSColor.red, forCharacterRange: nsRange)
}
```

Hints and chained context (show-rule tracebacks) are preserved in
``TypstDiagnostic/hints`` and related fields.

## Crash safety

Rust panics are contained at the FFI boundary and surface as
``TypstError`` — a malformed document can never take down your app.
Compilation also runs on a large-stack worker thread because Typst
recurses deeply in nested markup; the size is configurable through
``TypstCompiler/Configuration/compileStackSize``.
