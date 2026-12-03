#!/usr/bin/env bash
# generate-bindings.sh — generate UniFFI Swift bindings + FFI header.
#
# Outputs:
#   Sources/TypstKitFFI/typst_kit_core.swift      — generated Swift bindings
#   Sources/TypstKitFFIC/include/typst_kit_coreFFI.h — generated C header
#
# Requires a host (macOS) build of typst-kit-core. Uses the workspace-pinned
# uniffi-bindgen tool so generator and runtime versions always match.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT/rust"
SWIFT_OUT="$ROOT/Sources/TypstKitFFI"
HEADER_OUT="$ROOT/Sources/TypstKitFFIC/include"
PROFILE="${1:-release}"

# The metadata extraction reads a macOS host build.
LIB=""
for candidate in \
    "$RUST_DIR/target/aarch64-apple-darwin/$PROFILE/libtypst_kit_core.dylib" \
    "$RUST_DIR/target/aarch64-apple-darwin/$PROFILE/libtypst_kit_core.a" \
    "$RUST_DIR/target/$PROFILE/libtypst_kit_core.dylib" \
    "$RUST_DIR/target/$PROFILE/libtypst_kit_core.a"; do
    if [ -f "$candidate" ]; then
        LIB="$candidate"
        break
    fi
done

if [ -z "$LIB" ]; then
    echo "no host build found; run cargo build -p typst-kit-core first" >&2
    exit 1
fi

mkdir -p "$SWIFT_OUT" "$HEADER_OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cd "$RUST_DIR"
cargo run -p uniffi-bindgen-tool -- generate \
    --library "$LIB" \
    --language swift \
    --out-dir "$TMP" \


# Move outputs into their targets.
cp "$TMP"/*.swift "$SWIFT_OUT/"
cp "$TMP"/*.h "$HEADER_OUT/"
# SwiftPM only honors include/module.modulemap, regardless of the module name.
cp "$TMP"/*.modulemap "$HEADER_OUT/module.modulemap"

echo "==> bindings generated:"
ls "$SWIFT_OUT" "$HEADER_OUT"
