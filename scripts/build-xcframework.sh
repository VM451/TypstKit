#!/usr/bin/env bash
# build-xcframework.sh — build TypstKitFFICore.xcframework for all Apple platforms.
#
# Usage:
#   scripts/build-xcframework.sh [--debug] [--tier2-only] [--with-tier3]
#
# Tier-2 targets build with the stable toolchain. Tier-3 targets
# (Intel iOS simulator, Mac Catalyst, visionOS) need a nightly toolchain with
# the rust-src component and build with -Zbuild-std; they are included only
# with --with-tier3.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT/rust"
OUT_DIR="$ROOT/build/xcframework"
PROFILE="release"
TIER3=0

for arg in "$@"; do
    case "$arg" in
        --debug) PROFILE="debug" ;;
        --with-tier3) TIER3=1 ;;
        --tier2-only) TIER3=0 ;;
        *) echo "unknown argument: $arg" >&2; exit 64 ;;
    esac
done

# Lowered priority + serialized heavyweight build when the helper exists.
HEAVY=""
if [ -x "$HOME/.agents/bin/agent-heavyweight" ]; then
    HEAVY="$HOME/.agents/bin/agent-heavyweight"
fi

cd "$RUST_DIR"

# Deployment target per platform. Milestone-0 decision (PRD section 9):
# iOS 16 / macOS 13 minimums. rustc reads these at compile time for Apple
# targets; note cargo does not fingerprint env vars, so changing these
# requires a clean rebuild of affected targets.
deployment_env() {
    case "$1" in
        *-darwin)   echo "MACOSX_DEPLOYMENT_TARGET=13.0" ;;
        *-macabi)   echo "IPHONEOS_DEPLOYMENT_TARGET=16.0" ;;
        *-visionos*) echo "XROS_DEPLOYMENT_TARGET=1.0" ;;
        *-ios*)     echo "IPHONEOS_DEPLOYMENT_TARGET=16.0" ;;
    esac
}

cargo_build() {
    local target="$1"
    echo "==> cargo build ($PROFILE) for $target"
    export $(deployment_env "$target")
    if [ "$PROFILE" = "release" ]; then
        $HEAVY cargo build --release --target "$target" -p typst-kit-core
    else
        $HEAVY cargo build --target "$target" -p typst-kit-core
    fi
}

cargo_build_std() {
    local target="$1"
    echo "==> cargo +nightly build -Zbuild-std ($PROFILE) for $target"
    export $(deployment_env "$target")
    # psm 0.1.x (via stacker <- typst-eval) selects Mach-O vs ELF assembly
    # through a CFG_TARGET_OS_* preprocessor conditional that does not know
    # visionos, falling into the ELF branch and failing with unknown
    # directives. visionOS arm64 uses the identical Mach-O aapcs64 assembly
    # as iOS, so injecting the ios define is correct. Scoped to cc-crates
    # for this target only.
    case "$target" in
        *-visionos*)
            local cflags_var="CFLAGS_${target//-/_}"
            export "$cflags_var=-DCFG_TARGET_OS_ios"
            export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
            ;;
    esac
    if [ "$PROFILE" = "release" ]; then
        $HEAVY cargo +nightly build --release -Zbuild-std --target "$target" -p typst-kit-core
    else
        $HEAVY cargo +nightly build -Zbuild-std --target "$target" -p typst-kit-core
    fi
}

lib_path() {
    echo "$RUST_DIR/target/$1/$PROFILE/libtypst_kit_core.a"
}

# --- Tier 2 -----------------------------------------------------------------

# x86_64-apple-ios (Intel simulator) is a standard tier-2 rustc target
# with prebuilt std — it does not need the nightly build-std path.
# macabi (Mac Catalyst) is likewise a tier-2 rustc target with prebuilt
# std. visionOS alone remains on the nightly build-std path.
TIER2_TARGETS=(
    aarch64-apple-darwin
    x86_64-apple-darwin
    aarch64-apple-ios
    aarch64-apple-ios-sim
    x86_64-apple-ios
    aarch64-apple-ios-macabi
    x86_64-apple-ios-macabi
)

for target in "${TIER2_TARGETS[@]}"; do
    cargo_build "$target"
done

# --- Tier 3 (optional) -------------------------------------------------------

if [ "$TIER3" = "1" ]; then
    for target in aarch64-apple-visionos aarch64-apple-visionos-sim; do
        cargo_build_std "$target"
    done
fi

# --- lipo + xcframework assembly ---------------------------------------------

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/lipo"

lipo2() {
    # lipo2 <out> <target-a> <target-b>
    local out="$OUT_DIR/lipo/$1"
    mkdir -p "$(dirname "$out")"
    if [ -f "$(lib_path "$3")" ]; then
        xcrun lipo -create "$(lib_path "$2")" "$(lib_path "$3")" -output "$out"
    else
        # Single-arch slice (tier-3 partner missing): copy as-is.
        cp "$(lib_path "$2")" "$out"
    fi
}

# macOS: arm64 + x86_64
lipo2 macos/libtypst_kit_core.a aarch64-apple-darwin x86_64-apple-darwin
# iOS device: arm64 only
mkdir -p "$OUT_DIR/lipo/ios"
cp "$(lib_path aarch64-apple-ios)" "$OUT_DIR/lipo/ios/libtypst_kit_core.a"
# iOS simulator: arm64-sim + x86_64
lipo2 ios-sim/libtypst_kit_core.a aarch64-apple-ios-sim x86_64-apple-ios

XCF_ARGS=(
    -library "$OUT_DIR/lipo/macos/libtypst_kit_core.a"
    -library "$OUT_DIR/lipo/ios/libtypst_kit_core.a"
    -library "$OUT_DIR/lipo/ios-sim/libtypst_kit_core.a"
)

# Catalyst
if [ -f "$(lib_path aarch64-apple-ios-macabi)" ]; then
    lipo2 ios-macabi/libtypst_kit_core.a aarch64-apple-ios-macabi x86_64-apple-ios-macabi
    XCF_ARGS+=(-library "$OUT_DIR/lipo/ios-macabi/libtypst_kit_core.a")
fi

# visionOS
if [ -f "$(lib_path aarch64-apple-visionos)" ]; then
    mkdir -p "$OUT_DIR/lipo/visionos"
    cp "$(lib_path aarch64-apple-visionos)" "$OUT_DIR/lipo/visionos/libtypst_kit_core.a"
    XCF_ARGS+=(-library "$OUT_DIR/lipo/visionos/libtypst_kit_core.a")
fi
if [ -f "$(lib_path aarch64-apple-visionos-sim)" ]; then
    mkdir -p "$OUT_DIR/lipo/visionos-sim"
    cp "$(lib_path aarch64-apple-visionos-sim)" "$OUT_DIR/lipo/visionos-sim/libtypst_kit_core.a"
    XCF_ARGS+=(-library "$OUT_DIR/lipo/visionos-sim/libtypst_kit_core.a")
fi

echo "==> creating TypstKitFFICore.xcframework"
xcodebuild -create-xcframework "${XCF_ARGS[@]}" -output "$OUT_DIR/TypstKitFFICore.xcframework"

# Strip vestigial embedded LLVM bitcode (~70% of archive size). The
# bitcode is unusable downstream: fat LTO already consumed it rustc-side
# and Apple's linker cannot parse rust's newer bitcode format.
echo "==> stripping embedded bitcode"
bash "$(dirname "$0")/strip-xcframework-bitcode.sh" "$OUT_DIR/TypstKitFFICore.xcframework"

echo "==> done: $OUT_DIR/TypstKitFFICore.xcframework"

# Size report per slice.
echo "==> slice sizes"
find "$OUT_DIR/TypstKitFFICore.xcframework" -name "*.a" -exec ls -lh {} \; | awk '{print $5, $9}'
