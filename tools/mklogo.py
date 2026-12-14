#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Make the POST logo of the system BIOS from the company logo SVG (bios/sys/logo_data.S).

    mklogo.py LOGO.svg -o bios/sys/logo_data.S --mode12h [--height 96] [--png preview.png]
    mklogo.py LOGO.svg -o OUT.S [--cols 8] [--rows 3] [--png preview.png]      (old text-cell logo)

--mode12h (what bios/sys/logo.S draws): the symbol and the "VAYNER / SYSTEMS" wordmark side by
side as one 640x480x16 (mode 12h) bitmap - see mode12h() below. Without it: the old text logo,

The SVG is rendered with headless Chrome (rsvg / cairosvg / Inkscape are not available here),
the "V" symbol (everything above the first wide blank band) is cropped and resampled to
cols x rows text cells of 8x16 pixels, and each cell becomes one character glyph (codes C0h..,
the line-drawing range: in 9-dot text modes the hardware repeats column 8, so the cells join
up without gaps). A cell is drawn in red (attribute 04h) when most of its ink is the logo's red,
else in bright white (0Fh) on black. 8 x 3 cells keep the symbol's proportions on a 4:3 screen
(720 x 400 text pixels are 1.35 times taller than wide).
"""
import argparse, os, struct, subprocess, sys, tempfile, zlib

CHROME = 'google-chrome'


def render(svg, w, h, bg='fff'):
    # (the window is made taller than the image: headless Chrome's viewport is smaller than --window-size,
    #  40 px extra cut the bottom of a 500 px image - the "SYSTEMS" line)
    tmp = tempfile.mkdtemp(prefix='mklogo_')
    html = os.path.join(tmp, 'w.html')
    png = os.path.join(tmp, 'r.png')
    open(html, 'w').write('<html><body style="margin:0;background:#%s;overflow:hidden">'
                          '<img src="file://%s" style="width:%dpx;height:%dpx;display:block"></body></html>'
                          % (bg, os.path.abspath(svg), w, h))
    subprocess.run([CHROME, '--headless=new', '--disable-gpu', '--no-sandbox', '--hide-scrollbars',
                    '--screenshot=' + png, '--window-size=%d,%d' % (w, h + 200),
                    '--default-background-color=%sff' % (bg * 2 if len(bg) == 3 else bg), 'file://' + html],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120, check=True)
    return read_png(png)


def read_png(path):
    d = open(path, 'rb').read()
    assert d[:8] == b'\x89PNG\r\n\x1a\n'
    i, idat = 8, b''
    while i < len(d):
        n = struct.unpack('>I', d[i:i + 4])[0]
        t = d[i + 4:i + 8]
        c = d[i + 8:i + 8 + n]
        if t == b'IHDR':
            w, h, depth, ctype, _, _, inter = struct.unpack('>IIBBBBB', c)
            assert depth == 8 and inter == 0 and ctype in (2, 6), 'unsupported PNG'
        elif t == b'IDAT':
            idat += c
        i += 12 + n
    bpp = 4 if ctype == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    rows, prev, p = [], bytearray(stride), 0
    for y in range(h):
        f = raw[p]
        line = bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append([tuple(line[x * bpp:x * bpp + 3]) for x in range(w)])
        prev = line
    return w, h, rows


def classify(rgb):
    r, g, b = rgb
    if r + g + b > 600:
        return 0                         # background
    if r > 120 and r > g * 2 and r > b * 2:
        return 2                         # red
    return 1                             # dark grey


# ---------------------------------------------------------------- mode 12h (640x480x16) bitmap
RED = (0xAB, 0x19, 0x2D)                 # the logo's red (#ab192d); its dark grey (#1d252c) is drawn white on black
SS = 8                                   # supersampling of the Chrome render (anti-aliased edges)
SCREEN_X, SCREEN_Y = 0, 16               # where the bitmap goes (x a multiple of 8; left-aligned with the text)
GAP = 24                                 # symbol -> wordmark
# 16 colours: 0 black, 7 light grey and 15 white for the text (as the standard palette), 1-6 white and
# 8-13 red at 1/7..6/7 for the anti-aliased edges, 14 the logo red
PALETTE = ([(0, 0, 0)] + [tuple(round(255 * k / 7) for _ in range(3)) for k in range(1, 7)] + [(0xAA, 0xAA, 0xAA)]
           + [tuple(round(c * k / 7) for c in RED) for k in range(1, 7)] + [RED, (255, 255, 255)])


def coverage(svg, scale):
    """The SVG at `scale` px per viewBox unit: the red parts and the dark parts as two coverage maps
    (0..255 each) - rendered red / blue on black, so each channel is one part's anti-aliased coverage."""
    import re
    src = open(svg).read()
    vb = [float(v) for v in re.search(r'viewBox="([^"]+)"', src).group(1).replace(',', ' ').split()]
    tmp = tempfile.mkdtemp(prefix='mklogo_')
    path = os.path.join(tmp, 'c.svg')
    open(path, 'w').write(src.replace('#ab192d', '#ff0000').replace('#1d252c', '#0000ff'))
    w, h = round(vb[2] * scale), round(vb[3] * scale)
    W, H, rows = render(path, w, h, bg='000')
    return w, h, [[(p[0], p[2]) for p in row[:w]] for row in rows[:h]]


def bands(cov):
    """[(y0, y1, x0, x1)] of the inked bands, top to bottom (blank gaps between them)."""
    out, y0 = [], None
    for y, row in enumerate(cov + [[]]):
        ink = any(r or b for r, b in row)
        if ink and y0 is None:
            y0 = y
        elif not ink and y0 is not None:
            xs = [x for yy in range(y0, y) for x, (r, b) in enumerate(cov[yy]) if r or b]
            out.append((y0, y, min(xs), max(xs) + 1))
            y0 = None
    return out


def shrink(cov, y0, y1, x0, x1):
    """Supersampled box (SS px units) -> target pixels [(red, white) coverage 0..1], box widened to whole pixels."""
    ty0, tx0 = y0 // SS, x0 // SS
    th, tw = -(-y1 // SS) - ty0, -(-x1 // SS) - tx0
    out = []
    for ty in range(th):
        line = []
        for tx in range(tw):
            r = b = 0
            for sy in range((ty0 + ty) * SS, (ty0 + ty + 1) * SS):
                row = cov[sy] if sy < len(cov) else []
                for sx in range((tx0 + tx) * SS, (tx0 + tx + 1) * SS):
                    if sx < len(row):
                        r += row[sx][0]
                        b += row[sx][1]
            line.append((r / (255 * SS * SS), b / (255 * SS * SS)))
        out.append(line)
    return out


def nearest(cr, cw):
    c = [min(255, cr * RED[i] + cw * 255) for i in range(3)]
    return min(range(16), key=lambda k: sum((c[i] - PALETTE[k][i]) ** 2 for i in range(3)))


def packbits(data):
    out, i, n = bytearray(), 0, len(data)
    while i < n:
        j = i
        while j + 1 < n and data[j + 1] == data[i] and j - i < 127:
            j += 1
        if j > i:                                   # a run of 2..128
            out += bytes((257 - (j - i + 1), data[i]))
            i = j + 1
            continue
        j = i                                       # literals up to the next run of 3
        while j < n and j - i < 128 and not (j + 2 < n and data[j] == data[j + 1] == data[j + 2]):
            j += 1
        out += bytes((j - i - 1,)) + data[i:j]
        i = j
    return bytes(out)


def mode12h(a):
    """The POST logo as a mode 12h bitmap: the symbol `--height` px high on the left, the wordmark
    ("VAYNER" `--word` px high, "SYSTEMS" under it, as in the SVG) to its right, ending a text row above
    the symbol's bottom (the banner goes in that row, beside the symbol). Colours: 16-colour palette
    above (the DAC is set by logo.S); data: four bit planes, PackBits-compressed, one after the other."""
    probe = coverage(a.svg, 20)
    b = bands(probe[2])
    assert len(b) >= 2, 'expected the symbol and the wordmark'
    sym, word = b[0], (b[1][0], b[-1][1], min(x[2] for x in b[1:]), max(x[3] for x in b[1:]))
    s_sc = a.height / ((sym[1] - sym[0]) / 20)           # px per unit
    w_sc = a.word / ((b[1][1] - b[1][0]) / 20)
    c = coverage(a.svg, s_sc * SS)[2]
    sb = bands(c)[0]
    simg = shrink(c, *sb)
    c = coverage(a.svg, w_sc * SS)[2]
    wb = bands(c)
    wimg = shrink(c, wb[1][0], wb[-1][1], min(x[2] for x in wb[1:]), max(x[3] for x in wb[1:]))
    sh, sw = len(simg), len(simg[0])
    wh, ww = len(wimg), len(wimg[0])
    wx = -(-(SCREEN_X + sw + GAP) // 8) * 8 - SCREEN_X    # the wordmark starts on a text column
    banner_row = (SCREEN_Y + sh) // 16 - 1                 # the last text row beside the symbol
    wy = banner_row * 16 - 8 - wh - SCREEN_Y
    assert wy >= 0, 'wordmark taller than the space above the banner row'
    W = -(-(wx + ww) // 8) * 8
    H = sh
    img = [[0] * W for _ in range(H)]
    for y in range(sh):
        for x in range(sw):
            img[y][x] = nearest(*simg[y][x])
    for y in range(wh):
        for x in range(ww):
            img[wy + y][wx + x] = nearest(*wimg[y][x])
    planes = b''
    for p in range(4):
        raw = bytearray()
        for y in range(H):
            for bx in range(W // 8):
                v = 0
                for i in range(8):
                    if img[y][bx * 8 + i] >> p & 1:
                        v |= 0x80 >> i
                raw.append(v)
        planes += packbits(bytes(raw))
    out = ['# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)', '#',
           '# Generated by tools/mklogo.py --mode12h from %s - do not edit.' % os.path.basename(a.svg),
           '# POST logo for mode 12h (640x480x16): %d x %d pixels at (%d, %d), 16-colour palette, four bit planes'
           % (W, H, SCREEN_X, SCREEN_Y),
           '# (plane 0 first), each PackBits-compressed (%d bytes in all, %d raw).' % (len(planes), W * H // 2), '',
           '        .set LOGO_X, %d                  # byte column' % (SCREEN_X // 8),
           '        .set LOGO_Y, %d                 # pixel row' % SCREEN_Y,
           '        .set LOGO_WB, %d                # bytes per row' % (W // 8),
           '        .set LOGO_H, %d                 # rows' % H,
           '        .set LOGO_BANNER, 0x%02X%02X       # row, column of the banner (beside the symbol, under the wordmark)'
           % (banner_row, (SCREEN_X + wx) // 8),
           '        .set LOGO_TEXT_ROW, %d          # first text row below the logo' % (-(-(SCREEN_Y + H) // 16) + 1), '',
           'logo_dac:                               # DAC 0-15 (6 bits per component)']
    for k, col in enumerate(PALETTE):
        out.append('        .byte   0x%02X, 0x%02X, 0x%02X    # %2d  #%02x%02x%02x' % (
            *(round(v * 63 / 255) for v in col), k, *col))
    out.append('logo_planes:')
    for i in range(0, len(planes), 16):
        out.append('        .byte   ' + ', '.join('0x%02X' % v for v in planes[i:i + 16]))
    out.append('')
    open(a.o, 'w').write('\n'.join(out))
    print('mode 12h logo: %dx%d px, symbol %dx%d, wordmark %dx%d at %d,%d; %d bytes compressed (%d raw)'
          % (W, H, sw, sh, ww, wh, wx, wy, len(planes), W * H // 2))
    if a.png:                                          # a 640x480 preview of the logo's corner of the screen
        PW, PH = 640, SCREEN_Y + H + 32
        px = bytearray(PW * PH * 3)
        for y in range(H):
            for x in range(W):
                o = ((SCREEN_Y + y) * PW + SCREEN_X + x) * 3
                px[o:o + 3] = bytes(PALETTE[img[y][x]])
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import vgadump_cmp
        vgadump_cmp.write_png(a.png, PW, PH, bytes(px))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('svg')
    ap.add_argument('-o', required=True)
    ap.add_argument('--cols', type=int, default=8)
    ap.add_argument('--rows', type=int, default=3)
    ap.add_argument('--png', help='write a preview of the cells')
    ap.add_argument('--mode12h', action='store_true', help='mode 12h bitmap (what bios/sys/logo.S draws)')
    ap.add_argument('--height', type=int, default=96, help='--mode12h: symbol height in pixels')
    ap.add_argument('--word', type=int, default=36, help='--mode12h: "VAYNER" height in pixels')
    a = ap.parse_args()
    if a.mode12h:
        return mode12h(a)
    w, h, img = render(a.svg, 910, 1000)
    cls = [[classify(p) for p in row] for row in img]
    # the symbol: from the first inked row to the first band of >= 2 % blank rows
    inked = [any(c for c in row) for row in cls]
    y0 = inked.index(True)
    y1, blank = y0, 0
    for y in range(y0, h):
        if inked[y]:
            y1, blank = y + 1, 0
        else:
            blank += 1
            if blank > h // 50:
                break
    xs = [x for y in range(y0, y1) for x in range(w) if cls[y][x]]
    x0, x1 = min(xs), max(xs) + 1
    W, H = a.cols * 8, a.rows * 16
    pix = [[0] * W for _ in range(H)]
    for ty in range(H):
        for tx in range(W):
            sy0, sy1 = y0 + (y1 - y0) * ty // H, y0 + (y1 - y0) * (ty + 1) // H
            sx0, sx1 = x0 + (x1 - x0) * tx // W, x0 + (x1 - x0) * (tx + 1) // W
            n = cnt1 = cnt2 = 0
            for sy in range(sy0, max(sy1, sy0 + 1)):
                for sx in range(sx0, max(sx1, sx0 + 1)):
                    c = cls[sy][sx]
                    n += 1
                    cnt1 += c == 1
                    cnt2 += c == 2
            if (cnt1 + cnt2) * 2 >= n:
                pix[ty][tx] = 2 if cnt2 > cnt1 else 1
    glyphs, attrs = [], []
    for cy in range(a.rows):
        for cx in range(a.cols):
            red = grey = 0
            for r in range(16):
                for bit in range(8):
                    p = pix[cy * 16 + r][cx * 8 + bit]
                    red += p == 2
                    grey += p == 1
            ink = 2 if red > grey else 1
            # a cell has one foreground colour: the minority ink's pixels are left out (background) rather
            # than drawn in the wrong colour (a white dot at the red triangle's tip, next to the V)
            rows = []
            for r in range(16):
                byte = 0
                for bit in range(8):
                    p = pix[cy * 16 + r][cx * 8 + bit]
                    if p == ink:
                        byte |= 0x80 >> bit
                    elif p:
                        pix[cy * 16 + r][cx * 8 + bit] = 0
                rows.append(byte)
            glyphs.append(rows)
            attrs.append(0x04 if ink == 2 else 0x0F)
    n = a.cols * a.rows
    assert n <= 32, 'at most 32 cells (C0h-DFh)'
    out = ['# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)', '#',
           '# Generated by tools/mklogo.py from %s - do not edit.' % os.path.basename(a.svg),
           '# POST logo: %d x %d text cells, glyphs for characters C0h-%02Xh (8x16), cell attributes.'
           % (a.cols, a.rows, 0xC0 + n - 1), '',
           '        .set LOGO_COLS, %d' % a.cols, '        .set LOGO_ROWS, %d' % a.rows,
           '        .set LOGO_FIRST, 0xC0', '', 'logo_glyphs:']
    for i, g in enumerate(glyphs):
        out.append('        .byte   ' + ', '.join('0x%02X' % b for b in g) + '    # %02Xh' % (0xC0 + i))
    out.append('logo_attrs:')
    out.append('        .byte   ' + ', '.join('0x%02X' % x for x in attrs))
    out.append('')
    open(a.o, 'w').write('\n'.join(out))
    for y in range(H):
        print(''.join(' #R'[p] for p in pix[y]))
    if a.png:
        sc = 4
        px = bytearray()
        for y in range(H * sc):
            for x in range(W * sc):
                p = pix[y // sc][x // sc]
                px += bytes((0, 0, 0) if not p else (0xAA, 0, 0) if p == 2 else (255, 255, 255))
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import vgadump_cmp
        vgadump_cmp.write_png(a.png, W * sc, H * sc, bytes(px))


if __name__ == '__main__':
    main()
