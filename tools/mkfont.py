#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Font sources for our VGA BIOS (docs/VGA_BIOS_IMPL.md 1.5).

Source format (bios/vga/fonts/vga8xH.txt), one file per size:
    ; comment lines
    size 8x16
    glyph 00 <label>
    ........            H rows of 8 characters: '#' = on, '.' = off
    ...
    glyph FF <label>

Commands:
    build  FILE.txt -o FILE.bin        256 x H bytes, bit 7 = leftmost pixel
    check  FILE.txt                    report errors and missing / empty glyphs
    import-pcface GRAPH.txt -o FILE.txt [--source TEXT --licence TEXT]
    import-font8x8 DIR -o FILE.txt     dhepper/font8x8 headers, mapped to CP437 via Unicode
    derive FILE.txt --height H -o OUT.txt   rough starting point for another height
    preview FILE.txt                   print the font as a text sheet (16 glyphs per row)
"""
import argparse, re, sys

# CP437 -> Unicode (00-1F and 7F are the IBM graphic symbols)
CP437_LOW = ("\u0000☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼")
def cp437_char(c):
    if c < 0x20: return CP437_LOW[c] if c else " "
    if c == 0x7F: return "⌂"
    return bytes([c]).decode("cp437")


class FontError(Exception):
    pass


def parse(path):
    """-> (height, {code: [row bytes]}, header comment lines)"""
    height, glyphs, header, cur, rows = None, {}, [], None, []
    def close(lineno):
        if cur is not None:
            if len(rows) != height:
                raise FontError(f"{path}:{lineno}: glyph {cur:02X} has {len(rows)} rows, expected {height}")
            glyphs[cur] = rows[:]
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    for n, raw in enumerate(lines, 1):
        line = raw.rstrip()
        if line.startswith(";"):
            if height is None: header.append(line)
            continue
        if not line.strip():
            if cur is not None and 0 < len(rows) < height:
                raise FontError(f"{path}:{n}: blank line inside glyph {cur:02X}")
            continue
        m = re.match(r"size\s+8x(\d+)(\s+alt)?\s*$", line)
        if m:
            height = int(m.group(1))
            if height not in (8, 14, 16):
                raise FontError(f"{path}:{n}: height must be 8, 14 or 16")
            continue
        m = re.match(r"glyph\s+([0-9A-Fa-f]{2})\b", line)
        if m:
            if height is None: raise FontError(f"{path}:{n}: 'size' must come first")
            close(n)
            code = int(m.group(1), 16)
            if glyphs and code <= max(glyphs) or code in glyphs:
                raise FontError(f"{path}:{n}: glyph {code:02X} out of order or repeated")
            cur, rows = code, []
            continue
        if cur is None: raise FontError(f"{path}:{n}: pixel row outside a glyph")
        bits = line.strip()
        if len(bits) != 8 or set(bits) - set("#."):
            raise FontError(f"{path}:{n}: row must be 8 characters of '#' and '.': {bits!r}")
        if len(rows) == height: raise FontError(f"{path}:{n}: glyph {cur:02X} has more than {height} rows")
        rows.append(int(bits.replace("#", "1").replace(".", "0"), 2))
    close(len(lines))
    if height is None: raise FontError(f"{path}: no 'size' line")
    return height, glyphs, header


def write(path, height, glyphs, header):
    out = list(header) + [f"size 8x{height}"]
    for c in range(256):
        out.append(f"glyph {c:02X}  {cp437_char(c) if c else ''}".rstrip())
        for r in glyphs.get(c, [0] * height):
            out.append(format(r, "08b").replace("1", "#").replace("0", "."))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


def cmd_build(a):
    h, g, _ = parse(a.file)
    missing = [c for c in range(256) if c not in g]
    if missing: raise FontError(f"{a.file}: missing glyphs {' '.join('%02X' % c for c in missing[:16])}")
    with open(a.o, "wb") as f:
        f.write(bytes(b for c in range(256) for b in g[c]))


def cmd_check(a):
    h, g, _ = parse(a.file)
    missing = [c for c in range(256) if c not in g]
    empty = [c for c in range(1, 256) if c in g and not any(g[c]) and c not in (0x20, 0xFF)]
    print(f"{a.file}: 8x{h}, {len(g)} glyphs")
    if missing: print("  missing:", " ".join("%02X" % c for c in missing))
    if empty: print("  empty (still to draw?):", " ".join("%02X" % c for c in empty))
    if not missing and not empty: print("  OK")


def cmd_import_pcface(a):
    glyphs, cur, rows = {}, None, []
    for line in open(a.graph, encoding="utf-8"):
        m = re.match(r"-----.*\((\d+)\)", line)
        if m:
            if cur is not None: glyphs[cur] = rows
            cur, rows = int(m.group(1)), []
            continue
        m = re.match(r"0x[0-9a-f]{2} ([.@]{8,9})", line)
        if m: rows.append(int(m.group(1)[:8].replace("@", "1").replace(".", "0"), 2))
    if cur is not None: glyphs[cur] = rows
    h = len(glyphs[0x41])
    write(a.o, h, glyphs, [f"; Vayner Systems VGA BIOS font - 8x{h}, code page 437",
                           f"; source: {a.source}", f"; licence: {a.licence}"])


def cmd_import_font8x8(a):
    import glob
    uni = {}
    for path in sorted(glob.glob(a.dir + "/font8x8_*.h")):
        text = open(path, encoding="utf-8", errors="replace").read()
        m = re.search(r"\[(\d+)\]\[8\]", text)
        base = {"basic": 0x0000, "control": 0x0080, "ext_latin": 0x00A0, "greek": 0x0390,
                "box": 0x2500, "block": 0x2580}.get(path.split("font8x8_")[1][:-2])
        if base is None: continue
        for i, m in enumerate(re.finditer(r"\{\s*((?:0x[0-9A-Fa-f]{2},?\s*){8})\}", text)):
            vals = [int(x, 16) for x in re.findall(r"0x[0-9A-Fa-f]{2}", m.group(1))]
            # font8x8: bit 0 = leftmost pixel -> reverse to bit 7 = leftmost
            uni[base + i] = [int(format(v, "08b")[::-1], 2) for v in vals]
    glyphs, missing = {}, []
    for c in range(256):
        u = ord(cp437_char(c)) if c else 0
        if u in uni: glyphs[c] = uni[u]
        else: glyphs[c] = [0] * 8; missing.append(c)
    write(a.o, 8, glyphs, ["; Vayner Systems VGA BIOS font - 8x8, code page 437",
                           "; source: font8x8 by Daniel Hepper (github.com/dhepper/font8x8), from Marcel Sondaar's",
                           ";   font8_8.asm crediting the IBM public-domain VGA fonts; mapped to CP437 via Unicode",
                           "; licence: public domain",
                           "; not in the source (drawn empty): " + " ".join("%02X" % c for c in missing)])
    print(f"{len(missing)} CP437 glyphs not in font8x8 (left empty to draw):", " ".join("%02X" % c for c in missing))


def cmd_derive(a):
    h, g, header = parse(a.file)
    H = a.height
    if H == h: raise FontError("same height")
    # keep the rows nearest the cell's middle band: drop rows evenly from the top and bottom
    drop = h - H
    if drop > 0:
        top = drop // 2
        sel = list(range(top, top + H))
    else:
        sel = [None] * ((-drop) // 2) + list(range(h)) + [None] * (-drop - (-drop) // 2)
    out = {c: [g[c][i] if i is not None else 0 for i in sel] for c in g}
    # box drawing / blocks (B0-DF) must reach the cell edges and keep their single-row lines:
    # remove (or repeat) rows that equal a neighbour, alternating from the bottom and the top
    for c in range(0xB0, 0xE0):
        rows, k = list(g[c]), 0
        while len(rows) != H:
            n = len(rows)
            order = range(n - 1, 0, -1) if k % 2 == 0 else range(1, n)
            i = next((i for i in order if rows[i] == rows[i - 1]), n - 1 if k % 2 == 0 else 1)
            if len(rows) > H: del rows[i]
            else: rows.insert(i, rows[i])
            k += 1
        out[c] = rows
    write(a.o, H, out, [f"; Vayner Systems VGA BIOS font - 8x{H}, code page 437",
                        f"; derived automatically from {a.file} (rows cropped; B0-DF stretched) - a starting",
                        ";   point to redraw, not a finished font"] +
          [l for l in header if "licence" in l or "source" in l])


def cmd_preview(a):
    h, g, _ = parse(a.file)
    for base in range(0, 256, 16):
        print(" ".join(f"{c:02X}      " for c in range(base, base + 16)))
        for r in range(h):
            print(" ".join(format(g.get(c, [0] * h)[r], "08b").replace("1", "#").replace("0", " ")
                           for c in range(base, base + 16)))
        print()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    s = p.add_subparsers(dest="cmd", required=True)
    b = s.add_parser("build"); b.add_argument("file"); b.add_argument("-o", required=True); b.set_defaults(f=cmd_build)
    c = s.add_parser("check"); c.add_argument("file"); c.set_defaults(f=cmd_check)
    i = s.add_parser("import-pcface"); i.add_argument("graph"); i.add_argument("-o", required=True)
    i.add_argument("--source", default="PC Face (github.com/susam/pcface)"); i.add_argument("--licence", default="see source")
    i.set_defaults(f=cmd_import_pcface)
    j = s.add_parser("import-font8x8"); j.add_argument("dir"); j.add_argument("-o", required=True); j.set_defaults(f=cmd_import_font8x8)
    d = s.add_parser("derive"); d.add_argument("file"); d.add_argument("--height", type=int, required=True)
    d.add_argument("-o", required=True); d.set_defaults(f=cmd_derive)
    v = s.add_parser("preview"); v.add_argument("file"); v.set_defaults(f=cmd_preview)
    a = p.parse_args()
    try:
        a.f(a)
    except FontError as e:
        sys.exit(f"mkfont: {e}")


if __name__ == "__main__":
    main()
