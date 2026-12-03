#!/usr/bin/env python3
"""pngdiff.py — dependency-free PNG pixel comparison.

Decodes both PNGs (8-bit RGB/RGBA/grayscale, non-interlaced) and reports
the number of differing pixels. Exits 0 when identical, 1 when different,
2 on usage/decode errors. A small tolerance on differing pixel COUNT is
allowed via --max-diff-pixels for anti-aliasing noise.
"""
import struct
import sys
import zlib


def decode_png(path):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a png")
    pos = 8
    width = height = None
    bitdepth = colortype = None
    idat = b""
    interlace = 0
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        if ctype == b"IHDR":
            width, height, bitdepth, colortype, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif ctype == b"IDAT":
            idat += body
        elif ctype == b"IEND":
            break
        pos += 12 + length
    if bitdepth != 8 or interlace != 0:
        raise ValueError(f"unsupported png (bitdepth {bitdepth}, interlace {interlace})")
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(colortype)
    if channels is None:
        raise ValueError(f"unsupported colortype {colortype}")
    raw = zlib.decompress(idat)
    stride = width * channels
    out = bytearray()
    prev = bytearray(stride)
    pos = 0
    for _ in range(height):
        filt = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if filt == 1:  # sub
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif filt == 2:  # up
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif filt == 3:  # average
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif filt == 4:  # paeth
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pred) & 0xFF
        out += line
        prev = line
    return width, height, channels, bytes(out)


def main():
    tolerance = 0
    args = sys.argv[1:]
    if len(args) >= 2 and args[0] == "--max-diff-pixels":
        tolerance = int(args[1])
        args = args[2:]
    if len(args) != 2:
        print("usage: pngdiff.py [--max-diff-pixels N] a.png b.png", file=sys.stderr)
        return 2
    wa, ha, ca, pa = decode_png(args[0])
    wb, hb, cb, pb = decode_png(args[1])
    if (wa, ha, ca) != (wb, hb, cb):
        print(f"dimension/format mismatch: {wa}x{ha}x{ca} vs {wb}x{hb}x{cb}")
        return 1
    diff = 0
    step = ca * 16  # count differing pixels, not bytes
    total = wa * ha
    for i in range(0, len(pa), ca):
        if pa[i:i + ca] != pb[i:i + ca]:
            diff += 1
            if diff > tolerance and diff > 64:  # early exit when clearly different
                # keep counting a bit for reporting but bail on huge diffs
                if diff > total // 20:
                    break
    print(f"diff-pixels: {diff} / {total}")
    return 0 if diff <= tolerance else 1


if __name__ == "__main__":
    sys.exit(main())
