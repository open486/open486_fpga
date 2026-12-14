#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Request vectors for the phase 2 model (docs/CORE3_FPU.md, "Phase 2"): fpu3n_ex requests (ops 0-14) as the control
half issues them, biased toward the rare cases phase 2 moves out of fpu3n_dp: special operands, denormal and
pseudo-denormal operands, unnormals, tiny / huge / near-overflow results, every precision / rounding control, masked
and unmasked UE / OE / DE / IE.

  p2gen.py --seed S --n N [--ops 0,1,...] [--directed] > vectors.hex
Line format (hex): op a b cw fmt den scale   (tools/fpu3n/p2ref_tb.v reads it)
"""
import argparse
import random

M64 = (1 << 64) - 1
J = 1 << 63

R = random.Random()


def mk(s, e, m):
    return (s << 79) | ((e & 0x7FFF) << 64) | (m & M64)


def rsig(full=True):
    m = R.getrandbits(64)
    k = R.random()
    if k < 0.2:
        m &= (M64 << R.randrange(64)) & M64              # short significand
    elif k < 0.3:
        m |= M64 >> R.randrange(64)                      # long run of ones (rounding carries)
    elif k < 0.35:
        m = M64                                          # all ones
    elif k < 0.40:
        m = 0
    elif k < 0.45:                                       # half-way patterns at the single / double / extended lsb
        p = R.choice([40, 39, 41, 11, 10, 12, 0, 1, 2])
        m = (m & (M64 << (p + 1))) | (1 << p) if p < 64 else m
    if full:
        m |= J
    return m & M64


def val(kind=None, e=None):
    """One operand of a class (or a random class)."""
    s = R.getrandbits(1)
    if kind is None:
        kind = R.choices(['mid', 'any', 'lo', 'hi', 'den', 'pden', 'zero', 'inf', 'qnan', 'snan', 'unn', 'pnan',
                          'pinf', 'sdedge', 'one'],
                         [20, 8, 10, 8, 12, 3, 6, 4, 3, 3, 3, 2, 1, 8, 2])[0]
    if kind == 'mid':
        return mk(s, 16383 + R.randint(-70, 70) if e is None else e, rsig())
    if kind == 'any':
        return mk(s, R.randint(1, 0x7FFE), rsig())
    if kind == 'lo':
        return mk(s, R.randint(1, 140) if R.random() < 0.8 else R.randint(1, 0x1FFF), rsig())
    if kind == 'hi':
        return mk(s, 0x7FFE - R.randint(0, 140) if R.random() < 0.8 else R.randint(0x6000, 0x7FFE), rsig())
    if kind == 'den':
        m = rsig(False) & ~J
        if m == 0:
            m = 1 << R.randrange(63)
        return mk(s, 0, m)
    if kind == 'pden':
        return mk(s, 0, rsig())
    if kind == 'zero':
        return mk(s, 0, 0)
    if kind == 'inf':
        return mk(s, 0x7FFF, J)
    if kind == 'qnan':
        return mk(s, 0x7FFF, rsig() | (1 << 62))
    if kind == 'snan':
        m = rsig() & ~(1 << 62)
        if m & ((1 << 62) - 1) == 0:
            m |= 1 << R.randrange(62)
        return mk(s, 0x7FFF, m)
    if kind == 'unn':
        return mk(s, R.randint(1, 0x7FFE), rsig(False) & ~J)
    if kind == 'pnan':
        m = rsig(False) & ~J
        if m == 0:
            m = 1
        return mk(s, 0x7FFF, m)
    if kind == 'pinf':
        return mk(s, 0x7FFF, 0)
    if kind == 'sdedge':                                 # single / double range edges
        c = R.choice([16383 - 126, 16383 + 127, 16383 - 1022, 16383 + 1023, 16383 - 149, 16383 - 1074])
        return mk(s, c + R.randint(-30, 30), rsig())
    if kind == 'one':
        return mk(s, 16383, J)
    raise ValueError(kind)


def cwr(pr=None):
    masks = 0x3F if R.random() < 0.5 else R.getrandbits(6)
    if R.random() < 0.15:
        masks &= ~R.choice([0x10, 0x08, 0x02, 0x01])     # one of UE / OE / DE / IE unmasked
    pc = R.choice([0, 1, 2, 3]) if pr is None else pr
    rc = R.getrandbits(2)
    return (rc << 10) | (pc << 8) | 0x40 | masks


def exp_of(x):
    return (x >> 64) & 0x7FFF


def nexp(x):
    """The normalized exponent (fpu_arith's xa) of a finite nonzero value."""
    e = exp_of(x)
    m = x & M64
    if e == 0:
        z = 64 - m.bit_length()
        return 1 - z
    return e


def setexp(x, e):
    return (x & ~(0x7FFF << 64)) | ((e & 0x7FFF) << 64)


def vec(op):
    """One request of op, as the control issues it."""
    cw = cwr()
    fmt = 0
    den = 0
    sc = 0
    a = val()
    b = val()
    if op in (0, 1):
        k = R.random()
        if k < 0.25:                                     # cancellation, near-equal
            b = a ^ R.getrandbits(21)
            if R.random() < 0.5:
                b = setexp(b, exp_of(a) + R.choice([-1, 1]))
            if R.random() < 0.5:
                b ^= 1 << 79
        elif k < 0.45:                                   # tiny range
            a = val(R.choice(['lo', 'den', 'pden']))
            b = val(R.choice(['lo', 'den', 'pden', 'zero']))
            if R.random() < 0.5:
                b = setexp(a, exp_of(a) + R.randint(-2, 2)) ^ (R.getrandbits(30)) ^ (1 << 79)
                if exp_of(b) == 0x7FFF:
                    b = setexp(b, 1)
        elif k < 0.55:                                   # near overflow
            a = val('hi', None); b = val('hi', None)
            a = setexp(a, 0x7FFE - R.randint(0, 2)); b = setexp(b, 0x7FFE - R.randint(0, 66))
        if R.random() < 0.08:
            fmt = R.choice([1, 2, 3])
    elif op == 2:
        k = R.random()
        if k < 0.35:                                     # product near the tiny / huge boundaries
            ea = R.randint(1, 0x7FFE)
            tgt = R.choice([1, 0, -1, -63, -64, -65, 2, 32766, 32767, 32765, -24575, 32766 + 24576,
                            -66, -40, 60, 1 - 24576, 32767 + 24575])
            tgt += R.randint(-3, 3)
            eb = tgt + 16383 - ea
            if 1 <= eb <= 0x7FFE:
                a = mk(R.getrandbits(1), ea, rsig()); b = mk(R.getrandbits(1), eb, rsig())
        elif k < 0.5:
            a = val(R.choice(['den', 'pden', 'lo'])); b = val(R.choice(['mid', 'hi', 'any']))
            if R.random() < 0.5:
                a, b = b, a
        if R.random() < 0.08:
            fmt = R.choice([1, 2, 3])
    elif op == 3:
        k = R.random()
        if k < 0.35:
            eb = R.randint(1, 0x7FFE)
            tgt = R.choice([1, 0, -1, -63, -64, 2, 32766, 32767, -66, 60]) + R.randint(-3, 3)
            ea = tgt - 16383 + eb
            if 1 <= ea <= 0x7FFE:
                a = mk(R.getrandbits(1), ea, rsig()); b = mk(R.getrandbits(1), eb, rsig())
        elif k < 0.5:
            a = val(R.choice(['den', 'pden', 'lo', 'mid'])); b = val(R.choice(['den', 'pden', 'hi', 'mid']))
            if R.random() < 0.5:
                a, b = b, a
        if R.random() < 0.15:
            fmt = R.choice([1, 2, 3])
    elif op == 4:
        if R.random() < 0.3:
            a = val(R.choice(['den', 'pden', 'lo', 'hi']))
        if R.random() < 0.15:
            fmt = R.choice([1, 2, 3])
    elif op == 5:
        fmt = R.choice([0, 1, 2, 3, 1, 2])
        if R.random() < 0.5:
            if fmt == 1:
                c = R.choice([16383 - 126, 16383 + 127, 16383 - 149, 16383 - 150, 16383 + 128])
            elif fmt == 2:
                c = R.choice([16383 - 1022, 16383 + 1023, 16383 - 1074, 16383 - 1075, 16383 + 1024])
            else:
                c = R.choice([1, 0x7FFE, 2, 0x7FFD])
            a = mk(R.getrandbits(1), max(1, min(0x7FFE, c + R.randint(-3, 3))), rsig())
    elif op in (6, 7, 14):
        if R.random() < 0.6:
            e = R.choice([16382, 16381, 16383, 16384, 16398, 16397, 16414, 16413, 16445, 16446, 16447, 16442, 16441,
                          R.randint(16300, 16460)])
            a = mk(R.getrandbits(1), e, rsig())
            if R.random() < 0.2:                         # x.5 cases
                sh = 16446 - e
                if 1 <= sh < 64:
                    a = (a & ~((1 << sh) - 1) & ~(0x7FFF << 64 | 1 << 79)) | (1 << (sh - 1)) | (a & (0xFFFF << 64))
                    a |= J
        if op == 14:
            fmt = R.getrandbits(2)
            if R.random() < 0.3:                         # range edges
                lim = {0: 15, 1: 31, 2: 63, 3: 59}[fmt]
                e = 16383 + lim + R.randint(-1, 0)
                a = mk(R.getrandbits(1), e, rsig())
                if fmt == 3 and R.random() < 0.5:
                    v = 10 ** 18 - R.randint(0, 3) + R.randint(-1, 1)
                    z = 64 - v.bit_length()
                    a = mk(R.getrandbits(1), 16446 - z, v << z)
                elif R.random() < 0.5:
                    v = (1 << lim) - R.randint(0, 2)
                    z = 64 - v.bit_length()
                    a = mk(R.getrandbits(1), 16446 - z, (v << z) | R.getrandbits(z) if z else v << z)
    elif op == 8:
        k = R.random()
        if R.random() < 0.3:
            a = val(R.choice(['den', 'pden', 'lo', 'hi']))
        xa = nexp(a) if (exp_of(a) not in (0x7FFF,) and (a & M64)) else 16383
        if k < 0.5:
            tgt = R.choice([1, 0, -1, -63, -64, -65, -66, -67, 32766, 32767, 32768, 1 - 24576, -24576, -24577,
                            32766 + 24576, 32767 + 24576, 32765 + 24576, 2, 60, -40]) + R.randint(-2, 2)
            sc = tgt - xa
        elif k < 0.7:
            sc = R.choice([65535, -65535])
        else:
            sc = R.randint(-70, 70) if R.random() < 0.5 else R.randint(-40000, 40000)
        sc = max(-65535, min(65535, sc))
    elif op in (9, 10):
        # finite nonzero, normalized exponent of b at most one above a's; n = the difference or a partial step
        cw = 0x037F
        fmt = 3
        small = R.random() < 0.3
        for _ in range(100):
            if small:                                    # remainders in / near the denormal range
                a = val(R.choice(['den', 'pden', 'lo'])); b = val(R.choice(['den', 'pden', 'lo']))
                if exp_of(a): a = setexp(a, R.randint(1, 80))
                if exp_of(b): b = setexp(b, R.randint(1, 80))
            else:
                a = val(R.choice(['mid', 'mid', 'any', 'lo', 'den', 'pden']))
                b = val(R.choice(['mid', 'mid', 'any', 'lo', 'den', 'pden']))
            if op == 10 and R.random() < 0.2 and exp_of(a) and exp_of(a) < 0x7FFE and b & J:
                b = setexp(b, exp_of(a) + 1)              # half mode
            if R.random() < 0.6 and exp_of(a) not in (0,) and b & J:
                d = R.randint(-1, 70)
                eb = exp_of(a) - d
                if 1 <= eb <= 0x7FFE:
                    b = setexp(b, eb)
            if (a & M64) == 0 or (b & M64) == 0:
                continue
            xa, xb = nexp(a), nexp(b)
            d = xa - xb
            if d < -1 or (d == -1 and op == 9):
                continue
            if d == -1:
                sc = 0x100
            elif d >= 64:
                sc = 0x80 | (32 + (d & 31))
            else:
                sc = d
            break
        else:
            a = mk(0, 16383, J); b = mk(0, 16383, J); sc = 0
    elif op in (11, 12):
        if R.random() < 0.3:
            b = a ^ R.getrandbits(3)
        if R.random() < 0.2:
            b = setexp(a ^ (1 << 79), exp_of(a))
    elif op == 13:
        fmt = R.getrandbits(1)
        if fmt == 0:
            v = R.getrandbits(64)
            k = R.random()
            if k < 0.3:
                v = v >> R.randrange(64)
            elif k < 0.4:
                v = (-(v >> R.randrange(64))) & M64
            elif k < 0.45:
                v = R.choice([0, 1, M64, 1 << 63, (1 << 63) - 1, 1 << 15, (1 << 32) - 1])
            a = mk(0, 0x403E, v)
        else:                                            # LDF's denormal path: m32 / m64 denormal fraction
            if R.random() < 0.5:
                f = R.getrandbits(23) or 1
                a = mk(R.getrandbits(1), 16297, f)
            else:
                f = R.getrandbits(52) or 1
                a = mk(R.getrandbits(1), 15372, f)
    # den: the operand came from a denormal m32 / m64 (CVT'd: a normal extended value)
    if R.random() < 0.04 and op not in (9, 10, 13):
        den = R.getrandbits(2)
    if op == 13:
        cw = 0x037F if R.random() < 0.5 else cw
    return op, a, b, cw, fmt, den, sc & 0x3FFFF


def directed():
    """Edge cases for every row of the phase 2 table, every PC / RC, masked and unmasked UE / OE / DE / IE."""
    out = []
    specials = [mk(0, 0, 0), mk(1, 0, 0), mk(0, 0x7FFF, J), mk(1, 0x7FFF, J), mk(0, 0x7FFF, J | 1 << 62 | 5),
                mk(1, 0x7FFF, J | 1 << 62), mk(0, 0x7FFF, J | 3), mk(1, 0x7FFF, J | 1 << 40),
                mk(0, 0, 1), mk(1, 0, (1 << 63) - 1), mk(0, 0, J), mk(1, 0, J | 1), mk(0, 1, J), mk(1, 1, M64),
                mk(0, 1, (1 << 63) - 1), mk(0, 0x7FFF, 0), mk(0, 0x7FFF, 1 << 62), mk(0, 0x3FFF, J), mk(1, 0x3FFF, J),
                mk(0, 0x7FFE, M64), mk(1, 0x7FFE, J), mk(0, 16382, J), mk(0, 16382, J | 1), mk(1, 16381, M64),
                mk(0, 0x3FFF, 1 << 62)]
    cws = []
    for pc in (0, 1, 2, 3):
        for rc in (0, 1, 2, 3):
            cws.append((rc << 10) | (pc << 8) | 0x7F)
    for um in (0x3F & ~0x10, 0x3F & ~0x08, 0x3F & ~0x02, 0x3F & ~0x01, 0x20, 0x00):
        for rc in (0, 1, 2, 3):
            cws.append((rc << 10) | (3 << 8) | 0x40 | um)
    for op in (0, 1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 14):
        fmts = [0, 1, 2, 3] if op in (5, 14) else [0]
        for a in specials:
            for b in (specials if op in (0, 1, 2, 3, 11, 12) else [mk(0, 0x3FFF, J)]):
                for cw in (cws if op not in (0, 1, 2, 3, 11, 12) else cws[::5]):
                    for fmt in fmts:
                        sc = 0
                        if op == 8:
                            sc = R.choice([1, -1, 65535, -65535, 0, 16383, -16383, -16444, 24576])
                        out.append((op, a, b, cw, fmt, 0, sc & 0x3FFFF))
    # tiny / huge boundaries exactly: products / quotients / scales landing at emin - k and emax + k
    for op in (2, 3, 8, 5):
        for cw in cws:
            for tgt in (-1, 0, 1, 2, -62, -63, -64, -65, -66, -67, -68, 32765, 32766, 32767, 32768,
                        1 - 24576, -24576, 32767 + 24576, 32766 + 24576):
                for m in (J, M64, J | 1, J | (1 << 40), M64 >> 1 | J, J | (1 << 10), J | (3 << 39)):
                    s = R.getrandbits(1)
                    if op == 2:
                        ea = 16383; eb = tgt
                        if not 1 <= eb <= 0x7FFE:
                            ea = 16383 + (tgt - 16383) // 2; eb = tgt + 16383 - ea
                        if 1 <= ea <= 0x7FFE and 1 <= eb <= 0x7FFE:
                            out.append((2, mk(s, ea, m), mk(0, eb, J), cw, 0, 0, 0))
                    elif op == 3:
                        ea = tgt; eb = 16383
                        if not 1 <= ea <= 0x7FFE:
                            eb = 16383 - (tgt - 16383) // 2; ea = tgt - 16383 + eb
                        if 1 <= ea <= 0x7FFE and 1 <= eb <= 0x7FFE:
                            out.append((3, mk(s, ea, m), mk(0, eb, J), cw, 0, 0, 0))
                    elif op == 8:
                        out.append((8, mk(s, 16383, m), 0, cw, 0, 0, (tgt - 16383) & 0x3FFFF))
                    else:
                        for fmt, base in ((1, 16383 - 126), (2, 16383 - 1022), (1, 16383 + 127), (2, 16383 + 1023)):
                            e = base + (tgt if abs(tgt) < 70 else 0)
                            if 1 <= e <= 0x7FFE:
                                out.append((5, mk(s, e, m), 0, cw, fmt, 0, 0))
    # class boundaries (MID = 2000h-5FFDh) for ADD / SUB / MUL, every mask combination that matters
    edges = [0x1FFF, 0x2000, 0x2001, 0x5FFC, 0x5FFD, 0x5FFE, 0x5FFF, 0x6000, 0x7FFE, 1, 2, 0x43, 0x44]
    for op in (0, 1, 2):
        for ea in edges:
            for eb in edges:
                for masks in (0x3F, 0x37, 0x2F, 0x27, 0x3D):
                    for rc in (0, 1, 2, 3):
                        for m in (J, M64):
                            cw = (rc << 10) | (3 << 8) | 0x40 | masks
                            out.append((op, mk(R.getrandbits(1), ea, m), mk(R.getrandbits(1), eb, M64 if op == 2 else J | R.getrandbits(63)), cw, 0, 0, 0))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--n', type=int, default=10000)
    ap.add_argument('--ops', default='0,1,2,3,4,5,6,7,8,9,10,11,12,13,14')
    ap.add_argument('--directed', action='store_true')
    args = ap.parse_args()
    R.seed(args.seed)
    ops = [int(x) for x in args.ops.split(',')]
    w = {0: 3, 1: 2, 2: 3, 3: 2, 4: 1, 5: 3, 6: 1, 7: 1, 8: 2, 9: 1, 10: 1, 11: 1, 12: 1, 13: 1, 14: 2}
    vs = directed() if args.directed else [vec(R.choices(ops, [w[o] for o in ops])[0]) for _ in range(args.n)]
    for op, a, b, cw, fmt, den, sc in vs:
        print('%02x %020x %020x %04x %x %x %05x' % (op, a, b, cw, fmt, den, sc))


if __name__ == '__main__':
    main()
