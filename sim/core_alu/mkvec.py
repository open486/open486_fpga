#!/usr/bin/env python3
"""raw.txt (from ./gen) -> vectors.txt with the undefined-flags mask per case (EFLAGS bits)."""
OF, SF, ZF, AF, PF, CF = 0x800, 0x80, 0x40, 0x10, 0x4, 0x1
out = open('vectors.txt', 'w')
for ln in open('raw.txt'):
    op, sz, a, b, c, fi, r, fo = ln.split(); op = int(op); sz = int(sz); c = int(c, 16)
    w = (8, 16, 32)[sz]
    u = 0
    if op in (1, 4, 6): u = AF                                  # or and xor
    elif op in (12, 13):                                        # rol ror (count mod width; 0: nothing)
        n = c % w if sz < 2 else c
        u = OF if (n > 1 or (n == 0 and c > 1)) else 0
    elif op in (14, 15):                                        # rcl rcr
        n = c % (w + 1) if sz < 2 else c
        u = OF if n > 1 else 0
    elif op in (16, 17, 18): u = (AF | (OF if c > 1 else 0)) if c else 0
    elif op in (19, 20): u = (AF | (OF if c > 1 else 0)) if c else 0
    elif op in (21, 22): u = OF
    elif op in (23, 24): u = OF | SF | ZF | PF
    elif op in (25, 26, 27, 28): u = OF | SF | AF | PF
    elif op in (29, 30): u = CF | OF | SF | AF | PF
    out.write('%d %d %s %s %02x %s %s %s %08x\n' % (op, sz, a, b, c, fi, r, fo, u))
