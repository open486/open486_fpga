#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# checkpat.py: checks a screen capture (QEMU screendump, PNG / PPM) against GDITEST's fixed picture
# ("GDITEST pattern"). This is the check that the picture on the display is the one GDI drew - mode, pitch, start
# address, pixel format, palette - which GDITEST's own read-back cannot see (it reads through the same surface).
#   checkpat.py SHOT W H BPP [DEFPAL]   exit 0 = PASS; DEFPAL (8 bpp): the 20 colours GDITEST defpal printed
#   ("RRGGBB RRGGBB ..."), else the classic static colours
import sys
from PIL import Image

STATICS = [(0, 0, 0), (0x80, 0, 0), (0, 0x80, 0), (0x80, 0x80, 0), (0, 0, 0x80), (0x80, 0, 0x80), (0, 0x80, 0x80),
           (0xC0, 0xC0, 0xC0), (0xC0, 0xDC, 0xC0), (0xA6, 0xCA, 0xF0), (0xFF, 0xFB, 0xF0), (0xA0, 0xA0, 0xA4),
           (0x80, 0x80, 0x80), (0xFF, 0, 0), (0, 0xFF, 0), (0xFF, 0xFF, 0), (0, 0, 0xFF), (0xFF, 0, 0xFF),
           (0, 0xFF, 0xFF), (0xFF, 0xFF, 0xFF)]


def expected(x, y, w, h, bpp, pal=STATICS):
    edge = x == 0 or y == 0 or x == w - 1 or y == h - 1 or x * (h - 1) // (w - 1) == y
    if bpp == 16:
        if edge:
            return (31, 63, 31)
        return (x * 31 // (w - 1), y * 63 // (h - 1), (x ^ y) & 31)
    return pal[19] if edge else pal[x * 20 // w]


def main():
    shot, w, h, bpp = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
    pal = STATICS
    if len(sys.argv) > 5:
        pal = [(int(c[0:2], 16), int(c[2:4], 16), int(c[4:6], 16)) for c in sys.argv[5].split()]
    im = Image.open(shot).convert('RGB')
    if im.size != (w, h):
        print('checkpat: %s is %dx%d, expected %dx%d: FAIL' % (shot, im.size[0], im.size[1], w, h))
        return 1
    px = im.load()
    bad = 0
    first = None
    for y in range(h):
        for x in range(w):
            r, g, b = px[x, y]
            got = (r >> 3, g >> 2, b >> 3) if bpp == 16 else (r, g, b)
            want = expected(x, y, w, h, bpp, pal)
            if got != want:
                bad += 1
                if first is None:
                    first = (x, y, got, want)
    print('checkpat: %s %dx%dx%d: %d pixels wrong%s: %s' %
          (shot, w, h, bpp, bad, '' if first is None else ' (first %s)' % (first,), 'FAIL' if bad else 'PASS'))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
