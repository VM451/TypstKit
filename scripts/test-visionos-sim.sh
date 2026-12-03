#!/usr/bin/env bash
# test-visionos-sim.sh — prove TypstKit compiles Typst on the visionOS Simulator.
#
# Builds the export example for aarch64-apple-visionos-sim (nightly
# build-std tier-3 path) and runs it via simctl spawn. Requires the
# visionOS simulator runtime: xcodebuild -downloadPlatform visionOS
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT/rust"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export XROS_DEPLOYMENT_TARGET=1.0
# psm asm workaround — see build-xcframework.sh
export CFLAGS_aarch64_apple_visionos_sim="-DCFG_TARGET_OS_ios"

PROFILE="${PROFILE:-release}"
if [ "$PROFILE" = release ]; then CARGO_PROFILE_FLAG=--release; else CARGO_PROFILE_FLAG=; fi
echo "==> building export example for aarch64-apple-visionos-sim ($PROFILE)"
(cd "$RUST_DIR" && cargo +nightly build $CARGO_PROFILE_FLAG -Zbuild-std --example export --target aarch64-apple-visionos-sim -p typst-kit-core 2>&1 | tail -2)

BIN="$RUST_DIR/target/aarch64-apple-visionos-sim/$PROFILE/examples/export"
[ -x "$BIN" ] || { echo "missing binary: $BIN" >&2; exit 1; }

# Find or create a booted Apple Vision Pro simulator.
DEVICE=$(xcrun simctl list devices -j | python3 -c "
import json,sys
d=json.load(sys.stdin)
for cat,devs in d['devices'].items():
    if 'xrOS' in cat or 'visionOS' in cat:
        for v in devs:
            if 'Vision' in v.get('name','') and v.get('isAvailable',True):
                print(v['udid']); sys.exit(0)
" 2>/dev/null | head -1)
if [ -z "$DEVICE" ]; then
    echo "==> no visionOS device found; creating one"
    RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
for r in json.load(sys.stdin)['runtimes']:
    if 'xrOS' in r.get('identifier','') or 'visionOS' in r.get('identifier',''):
        if r.get('isAvailable',True): print(r['identifier']); break
" | head -1)
    [ -n "$RUNTIME" ] || { echo "no visionOS runtime — run: xcodebuild -downloadPlatform visionOS" >&2; exit 1; }
    DEVICE=$(xcrun simctl create "TypstKit-VisionPro" "com.apple.CoreSimulator.SimDeviceType.Apple-Vision-Pro" "$RUNTIME")
fi
echo "==> device: $DEVICE"

STATE=$(xcrun simctl list devices -j | python3 -c "import json,sys; d=json.load(sys.stdin); print([v['state'] for cat in d['devices'].values() for v in cat if v['udid']=='$DEVICE'][0])" 2>/dev/null || echo unknown)
if [ "$STATE" != "Booted" ]; then
    echo "==> booting simulator"
    xcrun simctl boot "$DEVICE" || true
    sleep 8
fi

WORK=/tmp/typstkit-xros-test
rm -rf "$WORK" && mkdir -p "$WORK"
cat > "$WORK/hello.typ" <<'TYP'
= Hello visionOS
#lorem(20)
$ x^2 + y^2 = z^2 $
TYP

echo "==> spawning compile on the visionOS simulator"
OUT=$(xcrun simctl spawn "$DEVICE" "$BIN" "$WORK/hello.typ" "$WORK/xroskit" 2>&1) || true
echo "$OUT"

echo "==> verifying artifacts"
fail=0
for f in "$WORK/xroskit.pdf" "$WORK/xroskit-p1.svg" "$WORK/xroskit-p1.png"; do
    if [ -s "$f" ]; then echo "  ok: $f ($(stat -f%z "$f") bytes)"; else echo "  MISSING: $f"; fail=1; fi
done
head -c4 "$WORK/xroskit.pdf" 2>/dev/null | grep -q "%PDF" && echo "  ok: PDF magic" || { echo "  bad PDF magic"; fail=1; }
[ "$fail" = 0 ] && echo "==> VISIONOS SIMULATOR VALIDATION PASSED" || { echo "==> VALIDATION FAILED"; exit 1; }
