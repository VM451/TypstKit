#!/usr/bin/env bash
# conformance.sh — PRD section 11 conformance harness.
#
# Compiles every document in Tests/Conformance/corpus with both the
# official typst CLI and TypstKit's export example, then diffs outputs:
#   SVG  — must be byte-identical (proven deterministic in the spike)
#   PNG  — pixel comparison, per-page, zero diff tolerance by default
#   PDF  — page count equal, size within 5% (timestamps/IDs differ)
#
# Prerequisites: typst CLI on PATH (or TYPST_CLI), a built export example
# (cargo build --release --example export, or EXPORT_BIN pointing at one).
# Usage: scripts/conformance.sh [--corpus DIR] [-v]
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORPUS="$ROOT/Tests/Conformance/corpus"
WORK="$(mktemp -d /tmp/typstkit-conformance.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
VERBOSE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --corpus) CORPUS="$2"; shift 2 ;;
        -v) VERBOSE=1; shift ;;
        *) echo "unknown arg: $1" >&2; exit 64 ;;
    esac
done

TYPST_CLI="${TYPST_CLI:-$(command -v typst || true)}"
[ -n "$TYPST_CLI" ] || { echo "typst CLI not found" >&2; exit 65; }
EXPORT_BIN="${EXPORT_BIN:-$ROOT/rust/target/release/examples/export}"
[ -x "$EXPORT_BIN" ] || { echo "export example not built: $EXPORT_BIN" >&2; exit 65; }

pass=0; fail=0; declare -a failures

note() { [ "$VERBOSE" = 1 ] && echo "    $1"; }

for doc in "$CORPUS"/*.typ; do
    name="$(basename "$doc" .typ)"
    mkdir -p "$WORK/$name"
    ref="$WORK/$name/ref"
    kit="$WORK/$name/kit"
    problems=""

    # Reference outputs from the official CLI.
    cli_failed=0
    if ! "$TYPST_CLI" compile "$doc" "$ref.pdf" 2>"$WORK/$name/cli-pdf.log"; then
        cli_failed=1
    fi
    "$TYPST_CLI" compile --format svg "$doc" "$ref-{p}.svg" >/dev/null 2>&1
    "$TYPST_CLI" compile --format png --ppi 144 "$doc" "$ref-{p}.png" >/dev/null 2>&1

    # TypstKit outputs (system fonts on, matching the CLI default).
    kit_failed=0
    if ! "$EXPORT_BIN" "$doc" "$kit" --system-fonts >"$WORK/$name/kit.log" 2>&1; then
        kit_failed=1
    fi

    # Negative-case fidelity: a document the CLI rejects must also be
    # rejected by TypstKit. Both-failing is conformance, not failure.
    if [ "$cli_failed" = 1 ] || [ "$kit_failed" = 1 ]; then
        if [ "$cli_failed" = 1 ] && [ "$kit_failed" = 1 ]; then
            echo "PASS $name (both reject, as expected)"
            pass=$((pass + 1))
        else
            side=cli; [ "$cli_failed" = 1 ] && side=cli || side=kit
            echo "FAIL $name — compile mismatch (cli_failed=$cli_failed kit_failed=$kit_failed): $(tr '\n' ' ' <"$WORK/$name/kit.log" | head -c 120)"
            fail=$((fail + 1))
            failures+=("$name")
        fi
        continue
    fi

    # --- SVG: byte-identical on page 1 ---
    if [ -f "$ref-1.svg" ] && [ -f "$kit-p1.svg" ]; then
        if cmp -s "$ref-1.svg" "$kit-p1.svg"; then
            note "svg: byte-identical"
        else
            problems="$problems svg-differs"
        fi
    else
        problems="$problems svg-missing"
    fi

    # --- PNG: pixel comparison per exported page ---
    for kitpng in "$kit"-p*.png; do
        [ -f "$kitpng" ] || continue
        page="${kitpng##*-p}"; page="${page%.png}"
        refpng="$ref-$page.png"
        if [ ! -f "$refpng" ]; then
            problems="$problems png-page${page}-missing-ref"
            continue
        fi
        result=$(python3 "$ROOT/scripts/pngdiff.py" "$refpng" "$kitpng" 2>&1)
        if [ $? -ne 0 ]; then
            problems="$problems png-page${page}-differs(${result})"
        else
            note "png page $page: identical"
        fi
    done

    # --- PDF: page count and size tolerance ---
    if [ -f "$ref.pdf" ] && [ -f "$kit.pdf" ]; then
        refpages=$(grep -a -c "/Type */Page[^s]" "$ref.pdf" 2>/dev/null || echo 0)
        kitpages=$(grep -a -c "/Type */Page[^s]" "$kit.pdf" 2>/dev/null || echo 0)
        # fallback: count /Type /Pages? use kit-reported page count instead
        refsize=$(stat -f%z "$ref.pdf")
        kitsize=$(stat -f%z "$kit.pdf")
        if [ "$refpages" != "$kitpages" ]; then
            problems="$problems pdf-pagecount($refpages!=$kitpages)"
        fi
        if [ "$refsize" -gt 0 ]; then
            ratio=$(python3 -c "print(abs($kitsize - $refsize) / max($refsize, 1))")
            big=$(python3 -c "print(1 if $ratio > 0.05 else 0)")
            [ "$big" = 1 ] && problems="$problems pdf-size-ratio($ratio)"
        fi
    else
        problems="$problems pdf-missing"
    fi

    if [ -z "$problems" ]; then
        echo "PASS $name"
        pass=$((pass + 1))
    else
        echo "FAIL $name —$problems"
        fail=$((fail + 1))
        failures+=("$name")
    fi
done

echo "---"
echo "conformance: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
