#!/usr/bin/env bash
# release.sh — package TypstKitFFICore.xcframework for SwiftPM distribution.
#
# Usage: scripts/release.sh <version>
#
# Zips the assembled XCFramework, computes the SwiftPM checksum, prints the
# binaryTarget stanza for Package.swift, and writes the zip + checksum into
# build/release/. Upload the zip as a GitHub release asset and update the
# URL/checksum in Package.swift (this script rewrites the manifest when run
# with --rewrite).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:?usage: release.sh <version> [--rewrite]}"
REWRITE=0
[ "${2:-}" = "--rewrite" ] && REWRITE=1

XCF="$ROOT/build/xcframework/TypstKitFFICore.xcframework"
if [ ! -d "$XCF" ]; then
    echo "no XCFramework at $XCF — run scripts/build-xcframework.sh first" >&2
    exit 1
fi

OUT="$ROOT/build/release"
mkdir -p "$OUT"
ZIP="$OUT/TypstKitFFICore.xcframework.zip"
rm -f "$ZIP"

echo "==> zipping"
(cd "$(dirname "$XCF")" && zip -qry "$ZIP" TypstKitFFICore.xcframework)

CHECKSUM="$(swift package compute-checksum "$ZIP")"
echo "==> checksum: $CHECKSUM"
echo "$CHECKSUM" > "$OUT/checksum.txt"
ls -lh "$ZIP"

URL="https://github.com/VM451/TypstKit/releases/download/$VERSION/TypstKitFFICore.xcframework.zip"

if [ "$REWRITE" = "1" ]; then
    python3 - "$ROOT/Package.swift" "$URL" "$CHECKSUM" <<'PYEOF'
import re, sys
path, url, checksum = sys.argv[1], sys.argv[2], sys.argv[3]
src = open(path).read()
src = re.sub(r'url: "https://github\.com/[^"]+TypstKitFFICore\.xcframework\.zip"',
             f'url: "{url}"', src)
src = re.sub(r'checksum: "[0-9a-f]{64}"', f'checksum: "{checksum}"', src)
open(path, 'w').write(src)
print("==> Package.swift rewritten")
PYEOF
fi

cat <<EOF

Next steps:
  1. Tag and create the GitHub release: gh release create $VERSION
  2. Upload: gh release upload $VERSION "$ZIP"
  3. Commit the rewritten Package.swift (if --rewrite was used).
EOF
