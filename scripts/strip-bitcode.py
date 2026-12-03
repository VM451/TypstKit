#!/usr/bin/env python3
"""Strip __LLVM,__bitcode sections from every member of a static archive.

Handles BSD-style ar archives (macOS), duplicate member names, and extended
name encoding. Rewrites the archive and rebuilds the symbol table with ranlib.
"""
import os, struct, subprocess, sys, tempfile, shutil

def parse_ar(path):
    data = open(path, "rb").read()
    assert data[:8] == b"!<arch>\n", "not an ar archive"
    members = []
    pos = 8
    strtab = None
    while pos + 60 <= len(data):
        hdr = data[pos:pos+60]
        assert hdr[58:60] == b"\x60\n", f"bad header terminator at {pos}"
        name_raw = hdr[0:16].decode("utf-8", "replace").strip()
        size = int(hdr[48:58].decode().strip())
        body_start = pos + 60
        if name_raw.startswith("#1/"):
            nlen = int(name_raw[3:])
            name = data[body_start:body_start+nlen].decode()
            body = data[body_start+nlen:body_start+size]
        elif name_raw == "//":
            strtab = data[body_start:body_start+size]
            pos = body_start + size + (size % 2)
            continue
        elif name_raw.startswith("/") and name_raw[1:].isdigit() and strtab:
            off = int(name_raw[1:])
            end = strtab.index(b"\n", off)
            name = strtab[off:end].decode().rstrip("/")
            body = data[body_start:body_start+size]
        else:
            name = name_raw.rstrip("/")
            body = data[body_start:body_start+size]
        members.append((name, body))
        pos = body_start + size + (size % 2)
    return members

def write_ar(path, members):
    out = [b"!<arch>\n"]
    for name, body in members:
        if len(name) > 15 or " " in name:
            nb = name.encode()
            hdr_name = f"#1/{len(nb)}"
            content = nb + body
        else:
            hdr_name = name + ("/" if len(name) < 16 else "")
            content = body
        hdr = hdr_name.ljust(16) + "0".ljust(12) + "0".ljust(6) + "0".ljust(6) + "100644".ljust(8) + str(len(content)).ljust(10) + "\x60\n"
        out.append(hdr.encode())
        out.append(content)
        if len(content) % 2:
            out.append(b"\n")
    open(path, "wb").write(b"".join(out))

def main():
    src, dst = sys.argv[1], sys.argv[2]
    objcopy = os.path.expanduser("~/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/aarch64-apple-darwin/bin/rust-objcopy")
    env = dict(os.environ, DYLD_FALLBACK_LIBRARY_PATH=os.path.expanduser("~/.rustup/toolchains/stable-aarch64-apple-darwin/lib"))
    members = parse_ar(src)
    print(f"members: {len(members)}, input {os.path.getsize(src)/1e6:.1f} MB")
    out_members = []
    total_before = total_after = stripped_count = 0
    tmpdir = tempfile.mkdtemp()
    try:
        for i, (name, body) in enumerate(members):
            if name in ("__.SYMDEF", "__.SYMDEF SORTED") or name.startswith("__."):
                continue  # symbol tables rebuilt via ranlib
            fin = os.path.join(tmpdir, "in.o")
            fout = os.path.join(tmpdir, "out.o")
            open(fin, "wb").write(body)
            total_before += len(body)
            r = subprocess.run([objcopy, "--remove-section=__LLVM,__bitcode", fin, fout],
                               capture_output=True, env=env)
            if r.returncode == 0 and os.path.exists(fout):
                newbody = open(fout, "rb").read()
                if len(newbody) < len(body):
                    stripped_count += 1
                out_members.append((name, newbody))
                total_after += len(newbody)
            else:
                out_members.append((name, body))  # non-mach-o member, keep as-is
                total_after += len(body)
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)
    write_ar(dst, out_members)
    subprocess.run(["ranlib", dst], capture_output=True)
    print(f"members stripped: {stripped_count}")
    print(f"bodies: {total_before/1e6:.1f} MB -> {total_after/1e6:.1f} MB ({100*(total_before-total_after)/max(total_before,1):.0f}% removed)")
    print(f"archive: {os.path.getsize(dst)/1e6:.1f} MB")

if __name__ == "__main__":
    main()
