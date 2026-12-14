#!/usr/bin/env python3
"""Generate hw/rtl/fpu/fpu_ucode.vh: the FPU's transcendental microprograms and their
constants.

  fpu_ucode.py [OUT]

Microcode (fpu.v runs it, every operation in extended precision, 64-bit significand,
round to nearest): 8 temporaries T0..T7, a constant ROM K[0..255]. Instruction word:
  [31:28] op  [27:25] d  [24:22] a  [21:19] b  [18:14] n  [13:8] -  [7:0] imm
ops:
  END                     the program is done (a = 2, b = 3: fpu.v then reads T2 / T3)
  ADD / SUB / MUL / DIV   T[d] = T[a] op T[b]
  ADDK / SUBK / MULK      T[d] = T[a] op K[imm]
  KSUB                    T[d] = K[imm] - T[a]
  LDK                     T[d] = K[imm]
  HORN                    T[d] = Horner polynomial in T[a]: K[imm] * T[a]^n + ... + K[imm+n]
  CMPK                    flag C = |T[a]| > K[imm]
  BRF                     if flag number b (0 = C, 1.. set by fpu.v) is clear, jump to imm
Constants are computed exactly (Python decimal, 100 digits) and rounded to nearest.
"""
import os, sys
from decimal import Decimal as D, getcontext

getcontext().prec = 100
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')


def pi():
    getcontext().prec += 10
    def atan_inv(x):
        x = D(x); s = D(0); t = 1 / x; n = 1; x2 = x * x; sign = 1
        eps = D(10) ** -(getcontext().prec)
        while True:
            term = t / n
            if term < eps: break
            s += sign * term; t /= x2; n += 2; sign = -sign
        return s
    r = 16 * atan_inv(5) - 4 * atan_inv(239)
    getcontext().prec -= 10
    return +r


def fact(n):
    f = 1
    for i in range(2, n + 1): f *= i
    return f


def ext(v):
    """Decimal -> 80-bit extended, round to nearest even."""
    v = D(v)
    if v == 0: return 0
    s = 1 if v < 0 else 0
    v = abs(v)
    e = 0
    while v >= 2: v /= 2; e += 1
    while v < 1: v *= 2; e -= 1
    m = v * (D(2) ** 63)
    mi = int(m)
    frac = m - mi
    if frac > D('0.5') or (frac == D('0.5') and mi & 1): mi += 1
    if mi == 1 << 64: mi >>= 1; e += 1
    return (s << 79) | ((16383 + e) << 64) | mi


PI = pi()
LN2 = D(2).ln()
SQRT3 = D(3).sqrt()

K = []                                  # (name, value)
def konst(name, v):
    K.append((name, v)); return len(K) - 1

k_one     = konst('1', 1)
k_two     = konst('2', 2)
k_pi      = konst('pi', PI)
k_pi_2    = konst('pi/2', PI / 2)
k_pi_6    = konst('pi/6', PI / 6)
k_sqrt3   = konst('sqrt(3)', SQRT3)
k_tan15   = konst('tan(pi/12)', 2 - SQRT3)
k_ln2     = konst('ln(2)', LN2)
k_2log2e  = konst('2*log2(e)', 2 / LN2)
# argument reduction: fpu.v divides by P1 = pi/2 rounded to 64 bits (C90FDAA22168C235);
# P2 = pi/2 - P1 is the correction, r = (x - k P1) - k P2
P1 = D(0xC90FDAA22168C235) / (D(2) ** 63)
k_p2      = konst('pi/2 - P1', PI / 2 - P1)
# sin(r) = r * P(r^2), P(z) = sum (-1)^k z^k / (2k+1)!, k = 0..10, highest first
k_sin = len(K)
for k in range(10, -1, -1): konst('sin c%d' % k, D((-1) ** k) / fact(2 * k + 1))
# cos(r) = Q(r^2), Q(z) = sum (-1)^k z^k / (2k)!, k = 0..10
k_cos = len(K)
for k in range(10, -1, -1): konst('cos c%d' % k, D((-1) ** k) / fact(2 * k))
# e^y - 1 = y * E(y), E(y) = sum y^k / (k+1)!, k = 0..20
k_exp = len(K)
for k in range(20, -1, -1): konst('exp c%d' % k, D(1) / fact(k + 1))
# atanh(z) = z * A(z^2), A(w) = sum w^k / (2k+1), k = 0..14
k_ath = len(K)
for k in range(14, -1, -1): konst('atanh c%d' % k, D(1) / (2 * k + 1))
# atan(t) = t * T(t^2), T(w) = sum (-1)^k w^k / (2k+1), k = 0..18
k_atn = len(K)
for k in range(18, -1, -1): konst('atan c%d' % k, D((-1) ** k) / (2 * k + 1))

OPS = dict(END=0, ADD=1, SUB=2, MUL=3, DIV=4, ADDK=5, SUBK=6, MULK=7, KSUB=8, LDK=9,
           HORN=10, CMPK=11, BRF=12)

def I(op, d=0, a=0, b=0, n=0, imm=0):
    # END names T2 / T3 in its a / b fields: fpu.v reads the temporaries through the
    # ports the a / b fields address, and its after-program step (X_UPOST) needs those two
    if op == 'END': a, b = 2, 3
    return (OPS[op] << 28) | (d << 25) | (a << 22) | (b << 19) | (n << 14) | (imm & 0xFF)

PROG = []                               # (label or None, word)
LABELS = {}
def label(name): LABELS[name] = len(PROG)
def emit(*a, **k): PROG.append(I(*a, **k))

# ---- SINCOS_RED: T0 = x - k P1 (exact), T1 = k -> T0 = x - k pi/2, then SINCOS
label('SINCOS_RED')
emit('MULK', d=1, a=1, imm=k_p2)
emit('SUB', d=0, a=0, b=1)
# ---- SINCOS: T0 = r (reduced, |r| <= pi/4) -> T2 = sin r, T3 = cos r, T4 = T2/T3, T5 = T3/T2
label('SINCOS')
emit('MUL', d=1, a=0, b=0)                              # z = r^2
emit('HORN', d=2, a=1, n=10, imm=k_sin)
emit('MUL', d=2, a=2, b=0)                              # sin r
emit('HORN', d=3, a=1, n=10, imm=k_cos)                 # cos r
emit('BRF', b=1, imm=0)                                 # flag 1 (tangent wanted) -> patched below
tan_branch = len(PROG) - 1
emit('DIV', d=4, a=2, b=3)                              # tan r
emit('DIV', d=5, a=3, b=2)                              # cot r
label('SINCOS_END')
emit('END')
PROG[tan_branch] = I('BRF', b=1, imm=LABELS['SINCOS_END'])

# ---- F2XM1: T0 = x -> T2 = 2^x - 1 = x * (ln2 * E(x ln2)); x is multiplied in last so a
#      tiny (denormal) x is rounded once
label('F2XM1')
emit('MULK', d=1, a=0, imm=k_ln2)                       # y = x ln 2 (the series argument)
emit('HORN', d=2, a=1, n=20, imm=k_exp)
emit('MULK', d=2, a=2, imm=k_ln2)
emit('MUL', d=2, a=2, b=0)
emit('END')

# ---- LOG2: T0 = m (in [1/sqrt2, sqrt2)), T6 = exponent e, T7 = y -> T2 = y * (e + log2(m));
#      with flag 2, T0 = x -> T2 = y * log2(1 + x)
label('LOG2')
emit('BRF', b=2, imm=0)                                 # patched: not FYL2XP1 -> LOG2_M
lp1_branch = len(PROG) - 1
# FYL2XP1: log2(1 + x) = 2 log2(e) atanh(z), z = x w, w = 1 / (2 + x); x last (tiny x)
emit('ADDK', d=1, a=0, imm=k_two)
emit('LDK', d=5, imm=k_one)
emit('DIV', d=5, a=5, b=1)                              # w
emit('MUL', d=3, a=0, b=5)                              # z (for the series)
emit('MUL', d=4, a=3, b=3)
emit('HORN', d=2, a=4, n=14, imm=k_ath)
emit('MUL', d=2, a=2, b=5)
emit('MULK', d=2, a=2, imm=k_2log2e)
emit('MUL', d=2, a=2, b=7)                              # * y
emit('MUL', d=2, a=2, b=0)                              # * x
emit('END')
label('LOG2_M')
emit('SUBK', d=1, a=0, imm=k_one)                       # z = (m - 1) / (m + 1)
emit('ADDK', d=2, a=0, imm=k_one)
emit('DIV', d=3, a=1, b=2)
label('LOG2_Z')
emit('MUL', d=4, a=3, b=3)
emit('HORN', d=2, a=4, n=14, imm=k_ath)
emit('MUL', d=2, a=2, b=3)                              # atanh z = ln(m) / 2
emit('MULK', d=2, a=2, imm=k_2log2e)                    # log2 m
emit('ADD', d=2, a=2, b=6)                              # + e
emit('MUL', d=2, a=2, b=7)                              # * y
emit('END')
PROG[lp1_branch] = I('BRF', b=2, imm=LABELS['LOG2_M'])

# ---- ATAN: T0 = smaller magnitude, T1 = larger -> T2 = atan(T0/T1) in [0, pi/4], then
#      flag 3 (|y| > |x|): pi/2 - it; flag 4 (x < 0): pi - it
label('ATAN')
emit('DIV', d=2, a=0, b=1)                              # t
emit('LDK', d=6, imm=k_one)                             # (T6 = offset; set to 0 below)
emit('SUBK', d=6, a=6, imm=k_one)                       # T6 = 0
emit('CMPK', a=2, imm=k_tan15)
emit('BRF', b=0, imm=0)                                 # t <= tan(pi/12) -> ATAN_S
atan_branch = len(PROG) - 1
emit('MULK', d=3, a=2, imm=k_sqrt3)                     # t' = (t sqrt3 - 1) / (t + sqrt3)
emit('SUBK', d=3, a=3, imm=k_one)
emit('ADDK', d=4, a=2, imm=k_sqrt3)
emit('DIV', d=2, a=3, b=4)
emit('LDK', d=6, imm=k_pi_6)
label('ATAN_S')
emit('MUL', d=4, a=2, b=2)
emit('HORN', d=5, a=4, n=18, imm=k_atn)
emit('MUL', d=5, a=5, b=2)
emit('ADD', d=2, a=5, b=6)
emit('BRF', b=3, imm=0)                                 # not swapped -> ATAN_Q
swap_branch = len(PROG) - 1
emit('KSUB', d=2, a=2, imm=k_pi_2)
label('ATAN_Q')
emit('BRF', b=4, imm=0)                                 # x >= 0 -> ATAN_END
xneg_branch = len(PROG) - 1
emit('KSUB', d=2, a=2, imm=k_pi)
label('ATAN_END')
emit('END')
PROG[atan_branch] = I('BRF', b=0, imm=LABELS['ATAN_S'])
PROG[swap_branch] = I('BRF', b=3, imm=LABELS['ATAN_Q'])
PROG[xneg_branch] = I('BRF', b=4, imm=LABELS['ATAN_END'])


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'hw', 'rtl', 'fpu', 'fpu_ucode.vh')
    assert len(K) <= 256 and len(PROG) <= 256
    with open(out, 'w') as f:
        f.write('// Generated by tools/fpu_ucode.py - do not edit.\n')
        f.write('// Transcendental microprograms and constants for fpu.v.\n\n')
        for name, pc in LABELS.items():
            f.write('localparam [7:0] UC_%s = 8\'d%d;\n' % (name, pc))
        f.write('\nfunction [31:0] urom(input [7:0] pc);\n    case (pc)\n')
        for i, w in enumerate(PROG):
            f.write('    8\'d%d: urom = 32\'h%08X;\n' % (i, w))
        f.write('    default: urom = 32\'h00000000;\n    endcase\nendfunction\n\n')
        f.write('function [79:0] ukonst(input [7:0] i);\n    case (i)\n')
        for i, (name, v) in enumerate(K):
            f.write('    8\'d%d: ukonst = 80\'h%020X;   // %s\n' % (i, ext(v), name))
        f.write('    default: ukonst = 80\'d0;\n    endcase\nendfunction\n')
    print('wrote %s: %d instructions, %d constants' % (out, len(PROG), len(K)))


if __name__ == '__main__':
    main()
