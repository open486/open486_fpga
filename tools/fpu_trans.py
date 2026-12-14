#!/usr/bin/env python3
"""Random transcendental x87 tests (FSIN FCOS FSINCOS FPTAN F2XM1 FYL2X FYL2XP1 FPATAN)
with results from the host CPU, for sim/fpu/tb_fpu.v +tol=N (results within N units in
the last place; transcendentals differ between x87 generations).

  fpu_trans.py OUT [--count N] [--seed S] [--ops fsin,...]

Each test is a program: FLD m80 B (second operand), FLD m80 A, the operation, then the
final FNSAVE image (same file format as tools/fpu_programs.py). Where the result is an
ordinary finite number, the expected value is the exact one (computed with 120-digit
decimals and rounded to extended), not the host's: the host's x87 reduces trig arguments
with a 66-bit pi and is far off for large arguments. Flags and special cases stay the
host's.
"""
import argparse, os, random, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fpu_programs import ROOT
from decimal import Decimal as D, getcontext
import fpu_ucode

getcontext().prec = 120
PI = fpu_ucode.pi()


def val(v):
    s = v >> 79; e = (v >> 64) & 0x7FFF; m = v & ((1 << 64) - 1)
    if e == 0x7FFF or (e != 0 and not m >> 63): return None
    x = D(m) / (D(2) ** 63) * (D(2) ** (max(e, 1) - 16383))
    return -x if s else x


def sincos(x):
    k = (x / (PI / 2)).to_integral_value()
    r = x - k * PI / 2
    s = D(0); c = D(0); t = r; n = 1
    eps = D(10) ** -115
    while abs(t) > eps:                        # sin series
        s += t; t = -t * r * r / ((n + 1) * (n + 2)); n += 2
    t = D(1); n = 0
    while abs(t) > eps:                        # cos series
        c += t; t = -t * r * r / ((n + 1) * (n + 2)); n += 2
    q = int(k) % 4
    return [(s, c), (c, -s), (-s, -c), (-c, s)][q]


def atan(t):                                   # t >= 0
    if t > 1: return PI / 2 - atan(1 / t)
    if t > D('0.25'): return 2 * atan(t / (1 + (1 + t * t).sqrt()))
    s = D(0); p = t; n = 1
    while abs(p) / n > D(10) ** -115:
        s += p / n if (n // 2) % 2 == 0 else -p / n
        p *= t * t; n += 2
    return s


def exact(op, a, b):
    """the exact result(s) for FNSAVE slots, or None"""
    x = val(a); y = val(b)
    if x is None or y is None: return None
    if op in ('fsin', 'fcos', 'fsincos', 'fptan'):
        if x == 0 or abs(x) >= D(2) ** 63: return None
        sn, cs = sincos(x)
        return {'fsin': [sn], 'fcos': [cs], 'fsincos': [cs, sn], 'fptan': [D(1), sn / cs]}[op]
    if op == 'f2xm1':
        if x == 0 or abs(x) > 1: return None
        return [(x * D(2).ln()).exp() - 1]
    if op == 'fyl2x':
        if x <= 0 or x == 1 or y == 0: return None
        return [y * x.ln() / D(2).ln()]
    if op == 'fyl2xp1':
        if x == 0 or y == 0 or x <= -1: return None
        return [y * (1 + x).ln() / D(2).ln()]
    if op == 'fpatan':
        if x == 0 or y == 0: return None
        r = atan(abs(y) / abs(x))
        if x < 0: r = PI - r
        return [-r if y < 0 else r]
    return None

OPS = {   # name: (ModR/M of D9 xx, two operands)
    'fsin': (0xFE, False), 'fcos': (0xFF, False), 'fsincos': (0xFB, False), 'fptan': (0xF2, False),
    'f2xm1': (0xF0, False), 'fyl2x': (0xF1, True), 'fyl2xp1': (0xF9, True), 'fpatan': (0xF3, True),
}


def ext(s, e, m):
    return (s << 79) | (e << 64) | m


def rnd_m(r):
    return r.getrandbits(64) | (1 << 63)


def special(r):
    s = r.getrandbits(1)
    return r.choice([ext(s, 0, 0), ext(s, 0x7FFF, 1 << 63), ext(s, 0x7FFF, 0xC000000000000000 | r.getrandbits(62)),
                     ext(s, 0, r.getrandbits(40) + 1)])


def operand(r, op, second):
    if r.random() < 0.06:
        v = special(r)
        if op == 'fyl2xp1' and not second and ((v >> 64) & 0x7FFF) == 0x7FFF and not (v & ((1 << 63) - 1)):
            v = 0                               # +-inf is outside FYL2XP1's domain (undefined)
        return v
    s = r.getrandbits(1)
    if op in ('fsin', 'fcos', 'fsincos', 'fptan'):
        k = r.random()
        if k < 0.05: e = r.randint(0x3FFF + 63, 0x3FFF + 70)        # out of range
        elif k < 0.15: e = r.randint(0x3FFF + 20, 0x3FFF + 62)
        elif k < 0.25: e = r.randint(0x3FFF - 60, 0x3FFF - 2)
        else: e = r.randint(0x3FFF - 2, 0x3FFF + 10)
        return ext(s, e, rnd_m(r))
    if op == 'f2xm1':
        return ext(s, r.randint(0x3FFF - 40, 0x3FFE), rnd_m(r)) if r.random() < 0.95 else ext(s, 0x3FFF, 1 << 63)
    if op == 'fyl2x':
        if second: return ext(s, r.randint(0x3FFF - 10, 0x3FFF + 10), rnd_m(r))
        if r.random() < 0.3: return ext(0, r.choice([0x3FFE, 0x3FFF]), rnd_m(r))   # near 1
        return ext(0 if r.random() < 0.95 else 1, r.randint(0x3FFF - 200, 0x3FFF + 200), rnd_m(r))
    if op == 'fyl2xp1':
        if second: return ext(s, r.randint(0x3FFF - 10, 0x3FFF + 10), rnd_m(r))
        return ext(s, r.randint(0x3FFF - 60, 0x3FFD), rnd_m(r) & 0x95FFFFFFFFFFFFFF | (1 << 63))
    # fpatan
    return ext(s, r.randint(0x3FFF - 30, 0x3FFF + 30), rnd_m(r))


def edge_cases(ops):
    """(op, x, b): exact, 'nice' arguments (0, +-1, multiples of pi/12, degrees, equal |x| |y|)"""
    nice = [D(0), D(1), D(2), D('0.5'), D('0.25'), D(3), D(10), D(100), D('0.1'), D('1e-10'),
            D(1000000), D(2) ** 62, D(2) ** 63, D(2) ** 64]
    nice += [PI * k / 12 for k in range(1, 49)] + [PI * k / 180 for k in (1, 5, 30, 45, 60, 89, 90, 91, 179, 180, 181, 359, 360)]
    vals = []
    for v in nice:
        e = fpu_ucode.ext(v) if v != 0 else 0
        vals += [e, e | (1 << 79)]
    one = fpu_ucode.ext(1)
    out = []
    for op in ops:
        two = OPS[op][1]
        if not two:
            for v in vals: out.append((op, v, one))
        else:
            small = [fpu_ucode.ext(v) if v else 0 for v in (D(0), D(1), D(2), D('0.5'), D(3), D('0.1'), PI, D('1e-10'))]
            small += [v | (1 << 79) for v in small]
            small += [ext(0, 0x7FFF, 1 << 63), ext(1, 0x7FFF, 1 << 63)]
            for x in small:
                for y in small: out.append((op, x, y))
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out')
    p.add_argument('--count', type=int, default=2000)
    p.add_argument('--seed', type=int, default=1)
    p.add_argument('--ops', default=','.join(OPS))
    p.add_argument('--edge', action='store_true', help='enumerated edge-case operands instead of random ones')
    a = p.parse_args()
    r = random.Random(a.seed)
    exe = os.path.join(ROOT, 'build', 'fpu', 'x87prog')
    if not os.path.exists(exe):
        subprocess.check_call(['gcc', '-O1', '-o', exe, os.path.join(ROOT, 'tools', 'x87prog.c')])
    ops = a.ops.split(',')
    progs = []
    for op, x, b in (edge_cases(ops) if a.edge else []):
        modrm, _ = OPS[op]
        progs.append(([(3, 0x2B, b.to_bytes(10, 'little')), (3, 0x2B, x.to_bytes(10, 'little')),
                       (1, modrm, b'')], op, x, b))
    for _ in range(0 if a.edge else a.count):
        op = r.choice(ops)
        modrm, two = OPS[op]
        b = operand(r, op, True) if two else ext(0, 0x3FFF, 1 << 63)
        x = operand(r, op, False)
        progs.append(([(3, 0x2B, b.to_bytes(10, 'little')), (3, 0x2B, x.to_bytes(10, 'little')),
                       (1, modrm, b'')], op, x, b))
    inp = []
    for prog, _, _, _ in progs:
        inp.append('P')
        for esc, modrm, data in prog:
            inp.append('I %d %02X %s' % (esc, modrm, data.ljust(108, b'\0').hex().upper()))
        inp.append('E')
    out = subprocess.run([exe], input='\n'.join(inp) + '\n', capture_output=True, text=True,
                         check=True).stdout.split('\n')
    o = iter(out)
    with open(a.out, 'w') as f:
        for prog, op, x, b in progs:
            f.write('P\n')
            for esc, modrm, data in prog:
                _, sw, ax, after = next(o).split()
                f.write('I %d %02X %s %s %s %s\n' % (esc, modrm, data.ljust(108, b'\0').hex().upper(),
                                                     sw, ax, after))
            img = bytearray(bytes.fromhex(next(o).split()[1]))
            ex = exact(op, x, b)
            if ex is not None:
                for slot, v in enumerate(ex):
                    host = int.from_bytes(img[28 + slot * 10: 38 + slot * 10], 'little')
                    he = (host >> 64) & 0x7FFF
                    if 0 < he < 0x7FFF and v != 0:    # replace ordinary finite results only
                        img[28 + slot * 10: 38 + slot * 10] = fpu_ucode.ext(v).to_bytes(10, 'little')
            f.write('S %s\n' % img.hex().upper())
    print('wrote %d tests to %s' % (len(progs), a.out))


if __name__ == '__main__':
    main()
