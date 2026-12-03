//! Exports a .typ file to PDF/SVG/PNG using the TypstKit core.
//! Used by the conformance harness to diff against the official CLI.
//!
//! Usage: export <input.typ> <out-prefix> [--input k=v]...
//! Writes <out-prefix>.pdf, <out-prefix>-p1.svg, <out-prefix>-p1.png

use std::collections::HashMap;

use typst_kit_core::{CompileOutcome, EngineConfig, PdfExportOptions, TypstEngine};

fn main() {
    let mut args = std::env::args().skip(1);
    let input = args.next().expect("usage: export <input.typ> <out-prefix>");
    let prefix = args.next().expect("usage: export <input.typ> <out-prefix>");

    let mut inputs = HashMap::new();
    for arg in args {
        if let Some(rest) = arg.strip_prefix("--input") {
            let rest = rest.trim_start_matches('=');
            if let Some((k, v)) = rest.split_once('=') {
                inputs.insert(k.to_string(), v.to_string());
            }
        }
    }

    let text = std::fs::read_to_string(&input).expect("read input");
    let config = EngineConfig {
        include_embedded_fonts: true,
        include_system_fonts: false,
        font_data: vec![],
        font_paths: vec![],
        inputs,
        package_root: None,
        enable_html: false,
        stack_size_bytes: None,
    };
    let engine = TypstEngine::new(config).expect("engine");
    engine.set_source("main.typ".into(), text);
    match engine.compile("main.typ".into()) {
        CompileOutcome::Success { document, warnings } => {
            for w in &warnings {
                eprintln!("warning: {}", w.message);
            }
            let pdf = document
                .export_pdf(PdfExportOptions::default())
                .expect("pdf export");
            std::fs::write(format!("{prefix}.pdf"), pdf).expect("write pdf");
            let svg = document.export_svg(0).expect("svg export");
            std::fs::write(format!("{prefix}-p1.svg"), svg).expect("write svg");
            let png = document.render_png(0, 2.0).expect("png export");
            std::fs::write(format!("{prefix}-p1.png"), png).expect("write png");
            println!("ok pages={}", document.page_count());
        }
        CompileOutcome::Failure { diagnostics } => {
            for d in &diagnostics {
                eprintln!("{:?}: {}", d.severity, d.message);
            }
            std::process::exit(1);
        }
        CompileOutcome::Cancelled => {
            eprintln!("cancelled");
            std::process::exit(2);
        }
    }
}
