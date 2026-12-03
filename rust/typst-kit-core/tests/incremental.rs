//! FR-6: a long-lived engine should recompile small edits fast by reusing
//! comemo's memoization cache, like `typst watch`.

use std::time::Instant;

use typst_kit_core::{CompileOutcome, EngineConfig, TypstEngine};

fn engine() -> std::sync::Arc<TypstEngine> {
    TypstEngine::new(EngineConfig {
        include_embedded_fonts: true,
        include_system_fonts: false,
        font_data: vec![],
        font_paths: vec![],
        inputs: Default::default(),
        package_root: None,
        project_root: None,
        enable_html: false,
        stack_size_bytes: None,
    })
    .unwrap()
}

fn compile(engine: &TypstEngine) {
    match engine.compile("main.typ".into()) {
        CompileOutcome::Success { .. } => {}
        other => panic!("compile failed: {:?}", matches!(other, CompileOutcome::Failure{..})),
    }
}

#[test]
fn recompile_after_small_edit_is_fast() {
    let engine = engine();
    // A document with enough substance that compilation is measurable:
    // several pages of structured content.
    let mut body = String::from("#set text(size: 11pt)\n");
    for i in 0..60 {
        body.push_str(&format!("= Section {i}\n#lorem(80)\n\n$ x_{i} = y^2 $\n\n"));
    }
    engine.set_source("main.typ".into(), body.clone());

    // Cold compile.
    let cold = Instant::now();
    compile(&engine);
    let cold = cold.elapsed();

    // Warm no-op recompile (nothing changed).
    let warm = Instant::now();
    compile(&engine);
    let warm = warm.elapsed();

    // Small edit: tweak one word deep in the document.
    let edited = body.replacen("Section 30", "Section Thirty", 1);
    engine.set_source("main.typ".into(), edited);
    let incr = Instant::now();
    compile(&engine);
    let incr = incr.elapsed();

    eprintln!("cold={cold:?} warm={warm:?} incremental={incr:?}");

    // The warm compile should be drastically faster than cold, and the
    // small-edit recompile should not pay full cold cost.
    assert!(warm < cold / 2, "warm {warm:?} not much faster than cold {cold:?}");
    assert!(incr < cold, "incremental {incr:?} should beat cold {cold:?}");
}
