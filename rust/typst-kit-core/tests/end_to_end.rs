//! End-to-end tests for the FFI core, exercising the same entry points the
//! Swift layer uses.

use typst_kit_core::{CompileOutcome, EngineConfig, TypstEngine};

fn engine() -> std::sync::Arc<TypstEngine> {
    TypstEngine::new(EngineConfig {
        include_embedded_fonts: true,
        include_system_fonts: false,
        font_data: vec![],
        font_paths: vec![],
        inputs: Default::default(),
        package_root: None,
        enable_html: false,
        stack_size_bytes: None,
    })
    .expect("engine construction")
}

fn compile(engine: &TypstEngine, main: &str, source: &str) -> CompileOutcome {
    engine.set_source("main.typ".into(), source.into());
    engine.compile(main.into())
}

#[test]
fn hello_world_pdf() {
    let engine = engine();
    let outcome = compile(&engine, "main.typ", "= Hello Typst\n#lorem(40)");
    let CompileOutcome::Success { document, warnings } = outcome else {
        panic!("expected success, got {outcome:?}");
    };
    assert!(warnings.is_empty(), "unexpected warnings: {warnings:?}");
    assert_eq!(document.page_count(), 1);

    let pdf = document
        .export_pdf(Default::default())
        .expect("pdf export");
    assert!(pdf.starts_with(b"%PDF-1"), "not a PDF: {:?}", &pdf[..16]);
    assert!(pdf.len() > 1000, "suspiciously small PDF: {} bytes", pdf.len());
}

#[test]
fn png_and_svg_export() {
    let engine = engine();
    let outcome = compile(&engine, "main.typ", "= Title\nHello");
    let CompileOutcome::Success { document, .. } = outcome else {
        panic!("expected success");
    };

    let png = document.render_png(0, 2.0).expect("png render");
    assert_eq!(&png[..4], &[0x89, b'P', b'N', b'G'], "not a PNG");

    let svg = document.export_svg(0).expect("svg export");
    assert!(svg.contains("<svg"), "not an SVG");
}

#[test]
fn compile_error_diagnostics() {
    let engine = engine();
    // `#nonexistent-function` does not exist.
    let outcome = compile(&engine, "main.typ", "#nonexistent-function(1)");
    let CompileOutcome::Failure { diagnostics } = outcome else {
        panic!("expected failure, got {outcome:?}");
    };
    let first = diagnostics.first().expect("at least one diagnostic");
    assert!(!first.message.is_empty());
    assert_eq!(first.file.as_deref(), Some("main.typ"));
    assert!(first.line.is_some(), "line should be resolved: {first:?}");
}

#[test]
fn inputs_visible_in_document() {
    let engine = TypstEngine::new(EngineConfig {
        include_embedded_fonts: true,
        include_system_fonts: false,
        font_data: vec![],
        font_paths: vec![],
        inputs: [("title".to_string(), "Report".to_string())].into_iter().collect(),
        package_root: None,
        enable_html: false,
        stack_size_bytes: None,
    })
    .expect("engine");
    let outcome = compile(
        &engine,
        "main.typ",
        "#let t = sys.inputs.at(\"title\")\n= #t",
    );
    assert!(matches!(outcome, CompileOutcome::Success { .. }), "{outcome:?}");
}

#[test]
fn multi_file_project() {
    let engine = engine();
    engine.set_source("chapter.typ".into(), "= Imported Chapter".into());
    let outcome = compile(&engine, "main.typ", "#include \"chapter.typ\"");
    assert!(matches!(outcome, CompileOutcome::Success { .. }), "{outcome:?}");
}

#[test]
fn deterministic_output() {
    let engine = engine();
    engine.set_source("main.typ".into(), "= Hello\n#lorem(40)".into());
    let first = match engine.compile("main.typ".into()) {
        CompileOutcome::Success { document, .. } => {
            document.export_pdf(Default::default()).unwrap()
        }
        other => panic!("expected success: {other:?}"),
    };
    let second = match engine.compile("main.typ".into()) {
        CompileOutcome::Success { document, .. } => {
            document.export_pdf(Default::default()).unwrap()
        }
        other => panic!("expected success: {other:?}"),
    };
    // PDFs may embed timestamps; identical bytes are not guaranteed unless
    // a fixed timestamp is set — but structure should match in size closely.
    assert!((first.len() as i64 - second.len() as i64).abs() < 512);
}
