#!/usr/bin/env python3
"""Vendor Typst packages for pre-bundled (offline) resolution — FR-14.

Usage:
  scripts/vendor-packages.py --out ./VendorPackages spec...
  scripts/vendor-packages.py --out ./VendorPackages --scan ./my-typst-files

Specs look like `@preview/cetz:0.3.1` or `preview/cetz:0.3.1` or
`cetz@0.3.1`. --scan recursively finds .typ files and extracts every
`@preview/name:version` import.

The output directory mirrors the registry layout:
  <out>/preview/<name>/<version>/...
Point `PackageResolution.prebundled(at:)` at <out>'s parent-of-namespace
root — i.e. pass <out> itself, since the resolver looks up
<root>/<namespace>/<name>/<version>.

Archives are verified against the registry's content-md5 header and
extracted with the same hardening rules as the in-app downloader
(path traversal filtered, non-regular entries skipped, size capped).

License reminder: bundled packages carry their own licenses. This script
copies any license files it finds to <out>/LICENSES/<name>-<version>/
and prints a reminder to surface them in the app's acknowledgements.
"""
import argparse, base64, gzip, hashlib, io, os, re, sys, tarfile, urllib.request

REGISTRY = "https://packages.typst.org"
MAX_INFLATED = 256 * 1024 * 1024  # gzip-bomb cap, mirrors TarArchive.swift
MAX_ENTRIES = 100_000

def parse_spec(text):
    m = re.match(r"^(?:@?(preview)/)?([a-z0-9_-]+)(?:@|:)([0-9]+\.[0-9]+\.[0-9]+[0-9a-zA-Z.+-]*)$", text.strip())
    if not m:
        raise ValueError(f"cannot parse spec: {text!r}")
    return (m.group(1) or "preview"), m.group(2), m.group(3)

def scan_imports(paths):
    specs = set()
    pat = re.compile(r"@preview/([a-z0-9_-]+):([0-9]+\.[0-9]+\.[0-9]+[0-9a-zA-Z.+-]*)")
    for root in paths:
        for dirpath, _, files in os.walk(root):
            for f in files:
                if f.endswith(".typ"):
                    try:
                        text = open(os.path.join(dirpath, f), encoding="utf-8").read()
                    except (UnicodeDecodeError, OSError):
                        continue
                    for name, ver in pat.findall(text):
                        specs.add(("preview", name, ver))
    return sorted(specs)

def sanitize(path):
    parts = [p for p in path.split("/") if p not in ("", ".", "..")]
    return "/".join(parts)

def vendor(ns, name, version, outroot):
    dest = os.path.join(outroot, ns, name, version)
    if os.path.isdir(dest):
        print(f"  cached  {ns}/{name}:{version}")
        return []
    url = f"{REGISTRY}/{ns}/{name}-{version}.tar.gz"
    print(f"  fetch   {url}")
    req = urllib.request.Request(url, headers={"User-Agent": "typstkit-vendor"})
    with urllib.request.urlopen(req) as resp:
        blob = resp.read()
        md5_header = resp.headers.get("content-md5")
    if md5_header:
        expected = base64.b64decode(md5_header).hex()
        actual = hashlib.md5(blob).hexdigest()
        if expected != actual:
            raise RuntimeError(f"md5 mismatch for {name}-{version}: {actual} != {expected}")
    raw = gzip.decompress(blob)
    if len(raw) > MAX_INFLATED:
        raise RuntimeError(f"inflated size cap exceeded for {name}-{version}")
    licenses = []
    count = 0
    with tarfile.open(fileobj=io.BytesIO(raw)) as tar:
        for member in tar:
            count += 1
            if count > MAX_ENTRIES:
                raise RuntimeError("entry count cap exceeded")
            if not member.isreg():
                continue
            rel = sanitize(member.name)
            if not rel:
                continue
            target = os.path.join(dest, rel)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with tar.extractfile(member) as fsrc, open(target, "wb") as fdst:
                fdst.write(fsrc.read())
            base = os.path.basename(rel).lower()
            if base.startswith(("license", "licence", "copying")):
                licenses.append(rel)
    for rel in licenses:
        ldir = os.path.join(outroot, "LICENSES", f"{name}-{version}")
        os.makedirs(ldir, exist_ok=True)
        with open(os.path.join(dest, rel)) as fsrc, open(os.path.join(ldir, os.path.basename(rel)), "w") as fdst:
            fdst.write(fsrc.read())
    print(f"  vendored {ns}/{name}:{version}" + (f" (+{len(licenses)} license files)" if licenses else " (NO LICENSE FILE FOUND)"))
    return licenses

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--scan", nargs="*", default=None)
    ap.add_argument("specs", nargs="*")
    args = ap.parse_args()
    specs = []
    for s in args.specs:
        specs.append(parse_spec(s))
    if args.scan:
        specs.extend(scan_imports(args.scan))
    specs = sorted(set(specs))
    if not specs:
        print("nothing to vendor — pass specs or --scan", file=sys.stderr)
        sys.exit(2)
    print(f"vendoring {len(specs)} package(s) into {args.out}")
    total_licenses = 0
    for ns, name, ver in specs:
        total_licenses += len(vendor(ns, name, ver, args.out))
    print(f"\ndone. point PackageResolution.prebundled(at:) at: {os.path.abspath(args.out)}")
    if total_licenses:
        print(f"NOTE: {total_licenses} license file(s) copied under {args.out}/LICENSES — surface them in your app's acknowledgements.")
    else:
        print("WARNING: no license files found; verify bundling rights manually.")

if __name__ == "__main__":
    main()
