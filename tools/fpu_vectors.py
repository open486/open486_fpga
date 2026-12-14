#!/usr/bin/env python3
"""Random x87 arithmetic test vectors with golden results from the host CPU.

  fpu_vectors.py OUT [--count N] [--seed S] [--ops add,sub,mul,div,sqrt]

Writes OUT with one vector per line:  OP CW A B R SW   (hex; OP 0 add 1 sub 2 mul 3 div
4 sqrt 5 fst32 6 fst64 7 rndint). R / SW are what the host x87 leaves in ST0 / the status word (build/fpu/x87ref,
from tools/x87ref.c). Operands lean towards the hard cases: denormals, zeros,
infinities, NaNs, unsupported encodings, exponents near the limits, and nearly equal
values (cancellation).
"""
import argparse, os, random, subprocess, sys

OPS = ['add', 'sub', 'mul', 'div', 'sqrt', 'fst32', 'fst64', 'rndint']
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')


def rnd_mant(r):
    k = r.random()
    if k < 0.1:
        return 0x8000000000000000                       # a power of two
    if k < 0.2:
        return 0xFFFFFFFFFFFFFFFF
    if k < 0.3:                                         # few bits set
        m = 0x8000000000000000
        for _ in range(r.randint(1, 3)):
            m |= 1 << r.randint(0, 62)
        return m
    if k < 0.4:                                         # short significand (exact at 24 / 53 bits)
        bits = r.choice([24, 53])
        return (r.getrandbits(bits) | (1 << (bits - 1))) << (64 - bits)
    return r.getrandbits(64) | 0x8000000000000000


def rnd_operand(r):
    s = r.getrandbits(1)
    k = r.random()
    if k < 0.04:  return s << 79                                      # zero
    if k < 0.07:  return (s << 79) | (0x7FFF << 64) | 0x8000000000000000   # infinity
    if k < 0.09:  return (s << 79) | (0x7FFF << 64) | 0xC000000000000000 | r.getrandbits(62)   # QNaN
    if k < 0.11:  return (s << 79) | (0x7FFF << 64) | 0x8000000000000000 | (r.getrandbits(61) + 1)  # SNaN
    if k < 0.12:  return (s << 79) | (r.randint(1, 0x7FFE) << 64) | r.getrandbits(63)   # unnormal
    if k < 0.20:  return (s << 79) | r.getrandbits(r.randint(1, 64))                     # denormal
    if k < 0.30:  return (s << 79) | (r.randint(1, 80) << 64) | rnd_mant(r)            # near underflow
    if k < 0.40:  return (s << 79) | (r.randint(0x7FB0, 0x7FFE) << 64) | rnd_mant(r)   # near overflow
    if k < 0.75:  return (s << 79) | (r.randint(0x3FFF - 70, 0x3FFF + 70) << 64) | rnd_mant(r)
    return (s << 79) | (r.randint(1, 0x7FFE) << 64) | rnd_mant(r)


def near(r, a):
    """b close to a: same exponent (or one off), a few low bits different."""
    e = (a >> 64) & 0x7FFF
    if e in (0, 0x7FFF):
        return rnd_operand(r)
    e = max(1, min(0x7FFE, e + r.choice([-1, 0, 0, 1])))
    m = (a & ((1 << 64) - 1)) ^ r.getrandbits(r.randint(1, 64))
    m |= 0x8000000000000000
    return (r.getrandbits(1) << 79) | (e << 64) | m


def rnd_cw(r):
    masks = 0x3F if r.random() < 0.6 else r.getrandbits(6)
    pc = r.choice([0, 2, 3, 3])
    rc = r.getrandbits(2)
    return 0x0040 | masks | (pc << 8) | (rc << 10)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out')
    p.add_argument('--count', type=int, default=20000)
    p.add_argument('--seed', type=int, default=1)
    p.add_argument('--ops', default=','.join(OPS))
    a = p.parse_args()
    r = random.Random(a.seed)
    ops = a.ops.split(',')
    ref = os.path.join(ROOT, 'build', 'fpu', 'x87ref')
    if not os.path.exists(ref):
        subprocess.check_call(['gcc', '-O1', '-o', ref, os.path.join(ROOT, 'tools', 'x87ref.c')])
    cases = []
    for _ in range(a.count):
        op = r.choice(ops)
        x = rnd_operand(r)
        y = near(r, x) if (op in ('add', 'sub') and r.random() < 0.3) else rnd_operand(r)
        if op in ('sqrt', 'fst32', 'fst64', 'rndint'):
            y = 0
        cases.append((op, rnd_cw(r), x, y))
    inp = ''.join('%s %04X %020X %020X\n' % c for c in cases)
    out = subprocess.run([ref], input=inp, capture_output=True, text=True, check=True).stdout.split('\n')
    with open(a.out, 'w') as f:
        for (op, cw, x, y), res in zip(cases, out):
            rr, sw = res.split()
            f.write('%d %04X %020X %020X %s %s\n' % (OPS.index(op), cw, x, y, rr, sw))
    print('wrote %d vectors to %s' % (len(cases), a.out))


if __name__ == '__main__':
    main()
