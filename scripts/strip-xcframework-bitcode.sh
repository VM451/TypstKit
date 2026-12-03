#!/bin/bash
# strip-xcframework-bitcode.sh <path-to-TypstKitFFICore.xcframework>
#
# Removes embedded __LLVM,__bitcode sections from every object in every
# staticlib slice. The bitcode is vestigial: fat LTO already consumed it
# rustc-side, and Apple's linker cannot even parse rust's newer LLVM
# bitcode format. Measured effect: ~71% archive size reduction (312 MB ->
# 91 MB macOS arm64), link-and-run validated.
set -euo pipefail
XCF="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
for slice in "$XCF"/*/; do
  archive="$slice/libtypst_kit_core.a"
  [ -f "$archive" ] || continue
  echo "== slice: $(basename "$slice")"
  # thin each arch, strip, re-lipo
  archs=$(lipo -archs "$archive")
  tmp=$(mktemp -d)
  outparts=()
  for arch in $archs; do
    if [ "$(echo "$archs" | wc -w)" -gt 1 ]; then
      lipo "$archive" -thin "$arch" -output "$tmp/in-$arch.a"
    else
      cp "$archive" "$tmp/in-$arch.a"
    fi
    python3 "$HERE/strip-bitcode.py" "$tmp/in-$arch.a" "$tmp/out-$arch.a"
    outparts+=("$tmp/out-$arch.a")
  done
  rm -f "$archive"
  if [ "${#outparts[@]}" -gt 1 ]; then
    lipo -create "${outparts[@]}" -output "$archive"
  else
    cp "${outparts[0]}" "$archive"
  fi
  ranlib "$archive" 2>/dev/null || true
  echo "   result: $(du -m "$archive" | cut -f1) MB"
  rm -rf "$tmp"
done
echo "done. xcframework total: $(du -sm "$XCF" | cut -f1) MB"
