#!/usr/bin/env bash
# validate-release.sh — full validation chain for a freshly assembled
# release XCFramework. Run after scripts/build-xcframework.sh completes.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
FAILED=0

step() { echo; echo "=== $1"; }

step "1/5 slice integrity: sentinel + deployment targets"
for slice in macos-arm64_x86_64 ios-arm64 ios-arm64_x86_64-simulator; do
    lib="build/xcframework/TypstKitFFICore.xcframework/$slice/libtypst_kit_core.a"
    refs=$(strings -a "$lib" 2>/dev/null | grep -c "typstkit-package-missing" || true)
    echo "  $slice: $refs sentinel refs"
    [ "$refs" -ge 1 ] || FAILED=1
done
python3 - <<'PYEOF'
import subprocess, sys
for slice in ["macos-arm64_x86_64", "ios-arm64", "ios-arm64_x86_64-simulator"]:
    lib = f"build/xcframework/TypstKitFFICore.xcframework/{slice}/libtypst_kit_core.a"
    out = subprocess.run(["otool", "-l", lib], capture_output=True, text=True).stdout
    blocks = [b for b in out.split("cmd ") if "LC_BUILD_VERSION" in b]
    minos = sorted({line.split()[-1] for b in blocks for line in b.splitlines() if "minos" in line})
    print(f"  {slice}: minos values {minos}")
    worst = max((tuple(int(x) for x in m.split('.')) for m in minos), default=(0,))
    limit = (13, 0) if "macos" in slice else (16, 0)
    if worst > limit:
        print(f"  ERROR: {slice} embeds deployment target above {limit}")
        sys.exit(1)
PYEOF
[ $? -eq 0 ] || FAILED=1

step "2/5 swift test suite"
if /Users/nitiptc/.agents/bin/agent-heavyweight env DEVELOPER_DIR="$DEVELOPER_DIR" swift test 2>&1 | tail -3 | grep -q "passed"; then
    echo "  swift test: PASS"
else
    echo "  swift test: FAIL"
    FAILED=1
fi

step "3/5 rust tests (incl. memory + stress)"
if (cd rust && /Users/nitiptc/.agents/bin/agent-heavyweight cargo test -p typst-kit-core 2>&1 | tail -5 | grep -q "test result: ok"); then
    echo "  cargo test: PASS"
else
    echo "  cargo test: FAIL (inspect manually)"
    FAILED=1
fi

step "4/5 conformance corpus"
EXPORT_BIN="$ROOT/rust/target/release/examples/export"
[ -x "$EXPORT_BIN" ] || EXPORT_BIN="$ROOT/rust/target/debug/examples/export"
if EXPORT_BIN="$EXPORT_BIN" bash scripts/conformance.sh 2>&1 | tail -1 | grep -q "0 failed"; then
    echo "  conformance: PASS"
else
    echo "  conformance: FAIL"
    FAILED=1
fi

step "5/5 consumer demo at iOS 16 minimum"
python3 - <<'PYEOF'
src = open("Examples/TypstKitDemo/project.yml").read()
if 'deploymentTarget: "27.0"' in src:
    src = src.replace('deploymentTarget: "27.0"', 'deploymentTarget: "16.0"')
    open("Examples/TypstKitDemo/project.yml", "w").write(src)
    print("  demo deploymentTarget lowered to 16.0")
else:
    print("  demo already at lower target")
PYEOF
(cd Examples/TypstKitDemo && xcodegen generate >/dev/null 2>&1)
if (cd Examples/TypstKitDemo && /Users/nitiptc/.agents/bin/agent-heavyweight xcodebuild -project TypstKitDemo.xcodeproj -scheme TypstKitDemo -destination 'generic/platform=iOS Simulator' -configuration Debug build 2>&1 | grep -q "BUILD SUCCEEDED"); then
    echo "  demo build at iOS 16 minimum: PASS"
else
    echo "  demo build: FAIL"
    FAILED=1
fi

echo
if [ "$FAILED" = 0 ]; then
    echo "RELEASE VALIDATION PASSED"
else
    echo "RELEASE VALIDATION INCOMPLETE — see failures above"
fi
exit "$FAILED"
