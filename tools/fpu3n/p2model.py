#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Bit-exact model of FPU3N phase 2 (docs/CORE3_FPU.md, "Phase 2: rare cases as passes through the fast stages").

Phase 2 deletes fpu3n_dp's slow mode. Every request of the control half (an fpu3n_ex op 0-14 with its operands, cw,
fmt, den, scale) becomes:
  - a class-table response of the control (no pass): special operands, invalid operations, zero divide, unmasked DE;
  - or 1-4 passes through the fast pipeline (A1-A3 / M1-M5, then R), sequenced by the control's microcode, with
    temporaries in the internal format { s, e (18-bit two's complement), m[66:0] }; DIV / SQRT / PREM finish with
    one pass that fpu3n_ex injects itself.
This file models the pass kinds stage by stage (the fields phase 2 adds: operand format, rnd, A3 mode, FIN, the
exponent offset, tiny / huge / wrap in R) and the per-case sequences, and checks them against the as-built FPU
(tools/fpu3n/p2ref_tb.v: fpu3n_ex, and fpu_arith for ops 0-10).

  p2model.py --vec V.hex --ref R.txt [--show N] [--case NAME] [--before]
  p2model.py --dir OUT --seeds N [--show N] [--before]      (the files tools/fpu3n/p2run.sh leaves in OUT)
"""
import argparse
import collections
import sys

M64 = (1 << 64) - 1
M67 = (1 << 67) - 1
M68 = (1 << 68) - 1
J64 = 1 << 63
J67 = 1 << 66
INDEF = (1 << 79) | (0x7FFF << 64) | (0xC << 60)

OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_SQRT, OP_ROUND, OP_RNDINT, OP_RNDINT_ND, OP_SCALE, OP_PREM, OP_PREM1, \
    OP_CMP, OP_UCMP, OP_CVT, OP_FIST = range(15)
OPN = ['ADD', 'SUB', 'MUL', 'DIV', 'SQRT', 'ROUND', 'RNDINT', 'RNDINT_ND', 'SCALE', 'PREM', 'PREM1', 'CMP', 'UCMP',
       'CVT', 'FIST']

# ------------------------------------------------------------------------------------------------ classes
# the control's class cache (4 bits per register file slot / temporary, written with the value) plus the sign
ZERO, MID, LO, HI, DEN, INF, QNAN, SNAN, BAD = range(9)
CLN = ['ZERO', 'MID', 'LO', 'HI', 'DEN', 'INF', 'QNAN', 'SNAN', 'BAD']


def cls(x):
    e = (x >> 64) & 0x7FFF
    m = x & M64
    if e == 0x7FFF:
        if not m & J64:
            return BAD
        if m & (J64 - 1) == 0:
            return INF
        return QNAN if m & (1 << 62) else SNAN
    if e == 0:
        return ZERO if m == 0 else DEN                   # (a pseudo-denormal, J = 1, is DEN too)
    if not m & J64:
        return BAD
    if 0x2000 <= e <= 0x5FFD:                          # (MID x MID and MID + MID can be neither tiny nor huge)
        return MID
    return LO if e < 0x2000 else HI


def sgn(x):
    return (x >> 79) & 1


def ext(s, e, m):
    return (s << 79) | ((e & 0x7FFF) << 64) | (m & M64)


class IV:
    """Internal format: sign, exponent (18-bit two's complement, biased by 16383), 67-bit significand."""
    __slots__ = ('s', 'e', 'm')

    def __init__(self, s, e, m):
        assert -(1 << 17) <= e < (1 << 17), e
        assert 0 <= m <= M67
        self.s, self.e, self.m = s, e, m

    def __repr__(self):
        return 'IV(%d, %d, %017x)' % (self.s, self.e, self.m)


def widen(x):
    """An extended register value as a pass operand (at the control's RD): exponent field 0 reads as 1."""
    e = (x >> 64) & 0x7FFF
    return IV(sgn(x), e if e else 1, (x & M64) << 3)


# ------------------------------------------------------------------------------------------------ the pipeline
def lzc67(v):
    return 67 - v.bit_length()


def shr_sticky67(m, amt):
    """A1's alignment: m (67 bits) right by amt with a sticky bit; amt >= 67: only the sticky bit."""
    if amt >= 67:
        return 1 if m else 0
    lost = m & ((1 << amt) - 1)
    return (m >> amt) | (1 if lost else 0)


def prec_L(fmt, pc):
    if fmt == 1:
        return 43
    if fmt == 2:
        return 14
    if fmt == 3:
        return 3
    return 43 if pc == 0 else (3 if pc == 3 else 14)


def fmt_range(fmt):
    """emin / emax (biased by 16383) of the format a result is rounded to."""
    if fmt == 1:
        return 16257, 16510
    if fmt == 2:
        return 15361, 17406
    return 1, 32766


class P:
    """The result of the A path up to A3: s, e, m (67 bits), zero, carry-out (a3_hi), the A1 compare."""
    pass


def apath(a, b, *, sub=False, bz=False, noswap=False, int_=False, cvt=False, a3='norm'):
    """P0 -> A1 -> A2 -> A3 of the adder path. a, b: IV. Modes of A3: 'norm' (leading-zero count), 'raw' (no
    shift: FIN's denormalized value, INT)."""
    sa, sb = a.s, b.s ^ (1 if sub else 0)
    ed = a.e - b.e
    # A1: the larger exponent first; y aligned with a sticky bit
    swe = (ed < 0 and not noswap) or int_
    amt = (b.e - a.e) if swe else ed
    if int_:
        amt = a.e - b.e                                # (INT: P0 sets the shift to 16446 - e itself)
    sw = swe and not int_
    ym, xm = (a.m, b.m) if sw else (b.m, a.m)
    yz = False if swe else bz
    if yz:
        yal = 0
    elif amt < 0 or amt >= 67:
        yal = 1 if ym else 0
    else:
        yal = shr_sticky67(ym, amt)
    s = sb if sw else sa
    ys = sa if sw else sb
    subf = sa != sb
    xe = b.e if sw else a.e
    dz = ed == 0
    mgt = (b.m >> 3) > (a.m >> 3)                      # (64-bit compare, as now)
    meq = (b.m >> 3) == (a.m >> 3)
    dzs = dz and mgt and not bz and not cvt and not int_
    # compare (CMP / UCMP): b larger in magnitude, equal
    bgt = swe or (dz and mgt)
    eq = dz and meq
    gt = (not sa) if sa != sb else (bgt if sa else (not bgt and not eq))
    cc = 0b100 if (sa == sb and eq) else (0b000 if gt else 0b001)
    # A2
    xi, yi = (yal, xm) if dzs else (xm, yal)
    s2 = ys if dzs else s
    total = (xi - yi) & M68 if subf else (xi + yi)
    p = P()
    p.s, p.sub, p.cc, p.sum = s2, subf, cc, total
    # A3
    p.zero = total == 0
    if a3 == 'raw':
        assert not total >> 67 or int_
        p.m, p.e, p.hi = total & M67, xe, False
    elif total >> 67 and not cvt:
        p.m, p.e, p.hi = (total >> 1) | (total & 1), xe + 1, True
    else:
        v = total & M67
        z = lzc67(v)
        p.m, p.e, p.hi = (v << z) & M67, xe - z, False
    return p


def mpath(a, b):
    """P0 -> M1-M5: the 64 x 64 product, the top 67 bits with a sticky bit, 1-bit normalization (as m5_m)."""
    pr = (a.m >> 3) * (b.m >> 3)
    e = a.e + b.e - 16383
    if pr >> 127:
        m = ((pr >> 62) << 1) | (((pr >> 61) & 1) | (1 if pr & ((1 << 61) - 1) else 0))
        e += 1
    else:
        m = (((pr >> 61) & ((1 << 66) - 1)) << 1) | (1 if pr & ((1 << 61) - 1) else 0)
    p = P()
    p.s, p.m, p.e, p.zero, p.hi, p.sub = a.s ^ b.s, m & M67, e, pr == 0, False, False
    return p


def rnd67(m, L, rc, s):
    """R's rounding of a 67-bit significand at the kept lsb L: (rounded 67 bits, carry out, inc, inexact)."""
    lone = 1 << L
    rb = 1 if m & (lone >> 1) else 0
    sb = 1 if m & ((lone >> 1) - 1) else 0
    lb = 1 if m & lone else 0
    inx = rb | sb
    if rc == 0:
        inc = rb & (sb | lb)
    elif rc == 1:
        inc = inx & s
    elif rc == 2:
        inc = inx & (1 - s)
    else:
        inc = 0
    kept = m & ~(lone - 1) & M67
    r = kept + (lone if inc else 0)
    cy = r >> 67
    if cy:
        r = 1 << 66
    return r, cy, inc, inx


def pack(fmt, s, e, m67):
    """fmt 1 / 2: the memory image from the extended layout (exponent field 0: a denormal of the target)."""
    if fmt == 1:
        pe = 0xFF if e == 0x7FFF else (0 if e == 0 else (e - 16383 + 127) & 0xFF)
        return (s << 31) | (pe << 23) | ((m67 >> 43) & ((1 << 23) - 1))
    pe = 0x7FF if e == 0x7FFF else (0 if e == 0 else (e - 16383 + 1023) & 0x7FF)
    return (s << 63) | (pe << 52) | ((m67 >> 14) & ((1 << 52) - 1))


class Res:
    __slots__ = ('r', 'wr', 'exc', 'c1', 'cc', 'ccw', 'q', 'qrnd', 'iv', 'passes', 'path', 't57')

    def __init__(self, r=0, wr=1, exc=0, c1=0, cc=0, ccw=0, q=0, qrnd=0):
        self.r, self.wr, self.exc, self.c1, self.cc, self.ccw, self.q, self.qrnd = r, wr, exc, c1, cc, ccw, q, qrnd
        self.iv = None
        self.t57 = False
        self.passes = 0
        self.path = ''


PE, UE, OE, ZE, DE, IE = 0x20, 0x10, 0x08, 0x04, 0x02, 0x01
TINY_AFTER = True                                        # #57 (fixed): tininess after rounding; --before: as fpu_arith


def tiny_after(e, m, L, rc, s, emin):
    """#57 option: is the value (normalized: m[66] = 1, exponent e) still below 2^emin once rounded at L with an
    unbounded exponent (the 486's tininess after rounding)? Only e = emin - 1 can round up to 2^emin."""
    if e != emin - 1:
        return e < emin
    return not rnd67(m, L, rc, s)[1]


# ------------------------------------------------------------------------------------------------ pass trace
# --trace FILE: every pass the sequences make, as fpu3n_dp sees it (the pass word, operands) with its expected
# output, for sim/fpu3n/tb_p2pass.v. Line (hex): w ea ma eb mb sc kind x1 x2 x3 x4
#   w = mul | rnd<<1 | raw<<2 | fin<<3 | rndi<<4 | nsw<<5 | int<<6 | cmp<<7 | cvt<<8 | zk<<9 | fmt<<10 | cw<<12 |
#       sa<<24 | az<<25 | sb<<26 | bz<<27;  ea / eb / sc: 20-bit two's complement
#   kind 0: rounded  x1 = r, x2 = wr, x3 = exc, x4 = c1     kind 1: unrounded  x1 = s, x2 = e, x3 = m
#   kind 2: compare  x1 = cc                                 kind 3: INT  x1 = r[63:0], x2 = wr, x3 = IE
TRACE = None
CUR_CW = 0x37F


def tr(exp, a, b, *, mul=0, rnd=1, raw=0, fin=0, rndi=0, nsw=0, int_=0, cmp=0, cvt=0, zk=0, fmt=0, cw=None, az=None,
       bz=None, sc=0):
    if TRACE is None:
        return
    cw = CUR_CW if cw is None else cw
    az = (1 if a.m == 0 else 0) if az is None else az
    bz = (1 if b.m == 0 else 0) if bz is None else bz
    w = (mul | rnd << 1 | raw << 2 | fin << 3 | rndi << 4 | nsw << 5 | int_ << 6 | cmp << 7 | cvt << 8 | zk << 9 |
         fmt << 10 | (cw & 0xFFF) << 12 | a.s << 24 | az << 25 | b.s << 26 | bz << 27)
    m20 = (1 << 20) - 1
    TRACE.append('%07x %05x %017x %05x %016x %05x ' % (w, a.e & m20, a.m, b.e & m20, b.m >> 3, sc & m20) + exp)


def tx_r(res):
    return '0 %020x %x %02x %x' % (res.r, res.wr, res.exc, res.c1)


def tx_iv(v):
    return '1 %x %05x %017x 0' % (v.s, v.e & ((1 << 20) - 1), v.m)


def zero_sign(p, rc, keep=False):
    """R's exact-zero sign: an effective subtraction gives +0 (-0 rounding down); an addition of two zeros, and a
    FIN / PREM pass (keep), the sign it carries."""
    if keep or not p.sub:
        return p.s
    return 1 if rc == 1 else 0


def r_fast(p, fmt, pc, rc, om, zsign=None):
    """R for a one-pass result (rnd = 1: ADD / SUB / MUL / CVT / PREM's injected pass, fmt 0 / 3). The class rules
    guarantee the result is neither tiny nor (with OE unmasked) huge; a masked overflow is R's as now."""
    res = Res()
    if p.zero:
        res.r = ext(zsign if zsign is not None else zero_sign(p, rc), 0, 0)
        return res
    assert fmt in (0, 3)
    L = prec_L(fmt, pc)
    r, cy, inc, inx = rnd67(p.m, L, rc, p.s)
    emin, emax = fmt_range(fmt)
    assert p.m >> 66 and p.e >= emin, 'one-pass result tiny'
    if p.e > emax or (cy and p.e == emax):
        assert om, 'one-pass result huge with OE unmasked'
        oinf = rc == 0 or (rc == 1 and p.s) or (rc == 2 and not p.s)
        ones = {43: M64 & ~((1 << 40) - 1), 14: M64 & ~((1 << 11) - 1), 3: M64}[L]
        res.r = ext(p.s, 0x7FFF, J64) if oinf else ext(p.s, emax, ones)
        res.exc = OE | PE
        res.c1 = 1 if oinf else 0
        return res
    res.r = ext(p.s, p.e + 1 if cy else p.e, r >> 3)
    res.exc = PE if inx else 0
    res.c1 = inc
    return res


def fin_pass(v, fmt, pc, rc, um, om, *, rndi=False):
    res = fin_pass0(v, fmt, pc, rc, um, om, rndi=rndi)
    emin = 16383 if rndi else fmt_range(fmt)[0]
    tr(tx_r(res), v, IV(v.s, emin, 0), fin=1, raw=1, rndi=1 if rndi else 0, nsw=0 if (um or rndi) else 1, zk=1,
       fmt=fmt, cw=(um << 4) | (om << 3) | (pc << 8) | (rc << 10), bz=1)
    return res


def fin_pass0(v, fmt, pc, rc, um, om, *, rndi=False):
    """FIN: v (internal: normalized, or an exact zero; RNDI also takes a widened denormal) rounded once to fmt with
    every x87 rule. P0 puts b = 0 at exponent emin (the format's smallest normal; RNDI: 16383) and computes v's flags
    (tiny / huge / at emax / the wrap tests) from its exponent; A1 shifts v right to emin when it is below (the
    denormalization, sticky kept; with UE unmasked b is a forced zero and nothing moves); A3 raw; R rounds at L
    (RNDI: from the exponent) and picks the result by the flags: masked overflow, the +-24576 wraps, the denormal's
    exponent (0, or emin when the rounding carried into J), the packed memory image."""
    emin, emax = fmt_range(fmt)
    if rndi:
        emin, emax = 16383, 32766
    res = Res()
    res.path = 'fin'
    if v.m == 0:                                       # an exact zero keeps its sign
        res.r = ext(v.s, 0, 0)
        if fmt in (1, 2):
            res.r = pack(fmt, v.s, 0, 0)
        return res
    assert rndi or v.m >> 66, 'FIN input not normalized'
    shift = um or rndi
    if shift:
        p = apath(v, IV(v.s, emin, 0), a3='raw')
    else:
        p = apath(v, IV(v.s, emin, 0), bz=True, noswap=True, a3='raw')
    L = max(3, 66 - (p.e - 16383)) if rndi else prec_L(fmt, pc)
    r, cy, inc, inx = rnd67(p.m, L, rc, p.s)
    s = v.s
    j = p.m >> 66
    e = v.e                                            # (the flags come from v's exponent, A1)
    tiny = e < emin or (e == emin and not j)
    if tiny and not shift and TINY_AFTER and e == emin - 1 and cy:
        # #57 with UE unmasked (nothing denormalized: r is v rounded at L, unbounded exponent): it rounds up to
        # 2^emin, so it is not tiny - the ordinary result (PE, C1), no UE, stored
        tiny = False
        res.t57 = True
    oinf = rc == 0 or (rc == 1 and s) or (rc == 2 and not s)
    ovf = not tiny and (e > emax or (cy and e == emax))
    exc, c1, wr = 0, inc, 1
    if ovf:
        exc |= OE
        owrap = fmt in (0, 3) and ((e - 24576) > emax or (cy and (e - 24576) == emax))
        if owrap and not om:
            exc |= PE; c1 = 1; out = ext(s, 0x7FFF, J64)
        elif om:
            exc |= PE; c1 = 1 if oinf else 0
            ones = {43: M64 & ~((1 << 40) - 1), 14: M64 & ~((1 << 11) - 1), 3: M64}[L]
            out = ext(s, 0x7FFF, J64) if oinf else ext(s, emax, ones)
        else:
            out = ext(s, (e + 1 if cy else e) - 24576, r >> 3)
            exc |= PE if inx else 0
            if fmt in (1, 2):
                wr = 0; exc &= ~PE; c1 = 0
    elif tiny and not shift and fmt in (0, 3) and e + 24576 < 1:
        exc |= UE | PE; c1 = 0; out = ext(s, 0, 0)    # (uwrap: even the wrap stays below the range)
    elif tiny and not shift:
        exc |= UE
        out = ext(s, (e + 1 if cy else e) + 24576, r >> 3)
        exc |= PE if inx else 0
        if fmt in (1, 2):
            wr = 0; exc &= ~PE; c1 = 0
    else:
        if tiny:
            e_out = emin if (r >> 66) else 0           # (a denormal: J after the rounding picks emin or 0)
            if rndi and not (r >> 66):
                e_out = 0
        else:
            e_out = e + 1 if cy else e
        out = ext(s, e_out, r >> 3)
        exc |= PE if inx else 0
        if tiny and inx and not rndi:
            res.t57 = not tiny_after(v.e, v.m, L, rc, v.s, emin)
            if not (TINY_AFTER and res.t57):
                exc |= UE
    if wr and fmt in (1, 2):
        out = pack(fmt, s, (out >> 64) & 0x7FFF, ((out & M64) << 3))
    res.r, res.exc, res.c1, res.wr = out, exc, c1, wr
    return res


def norm_pass(x):
    """NORM: x + 0 normalized (A3 'norm'), rnd = 0: the internal value (exponent may be < 1)."""
    v = widen(x)
    p = apath(v, IV(v.s, v.e, 0), bz=True, a3='norm')
    assert not p.zero
    tr(tx_iv(IV(p.s, p.e, p.m)), v, IV(v.s, v.e, 0), rnd=0, bz=1, az=0)
    return IV(p.s, p.e, p.m)


def opi_pass(op, a, b, rc):
    """ADD / SUB / MUL with rnd = 0: the internal (unrounded, normalized) value; an exact zero with R's zero sign."""
    bt = IV(b.s ^ (1 if op == OP_SUB else 0), b.e, b.m)
    if op == OP_MUL:
        p = mpath(a, b)
        if a.m == 0 or b.m == 0:
            tr(tx_iv(IV(a.s ^ b.s, 0, 0)), a, bt, mul=1, rnd=0)
            return IV(a.s ^ b.s, 0, 0)
    else:
        p = apath(a, b, sub=op == OP_SUB, a3='norm')
    v = IV(zero_sign(p, rc), 0, 0) if p.zero else IV(p.s, p.e, p.m)
    tr(tx_iv(v), a, bt, mul=1 if op == OP_MUL else 0, rnd=0)
    return v


# ------------------------------------------------------------------------------------------------ div unit
def div_q(na, nb):
    """fpu3n_div / the radix-2 loop, DIV: q = 68 quotient bits (q[67] = na >= nb), stk = remainder != 0."""
    q, r = divmod(na << 67, nb)
    return q, r != 0


def isqrt(n):
    x = 1 << ((n.bit_length() + 1) // 2)
    while True:
        y = (x + n // x) // 2
        if y >= x:
            return x
        x = y


def sqrt_q(na, xa_odd):
    R_ = (na << 71) if xa_odd else (na << 72)
    q = isqrt(R_)
    return q, (R_ - q * q) != 0


def prem_q(na, nb, n, prem1):
    """n + 1 quotient bits; rem2 = twice the partial remainder (as the loop leaves it)."""
    q, r = divmod(na << n, nb)
    rem2 = 2 * r
    rnd = prem1 and rem2 >= nb and (rem2 != nb or (q & 1))
    return q & ((1 << 68) - 1), rem2, rnd


# ------------------------------------------------------------------------------------------------ the control
def is_nan(c):
    return c in (QNAN, SNAN)


# The S stage's class check: the control's class code K per slot (3 bits: ZERO MID LO HI DEN INF QNAN SBAD), the
# micro-op's check group, and cw. A micro-op whose operands pass issues as one pass (ZERO is handled in the pass);
# else it traps into its rare routine (class table, prefix passes, then re-executed with an override).
def kcode(c):
    return {ZERO: 'ZERO', MID: 'MID', LO: 'LO', HI: 'HI', DEN: 'DEN', INF: 'INF', QNAN: 'QNAN', SNAN: 'SBAD',
            BAD: 'SBAD'}[c]


def fast_ok(op, ka, kb, cw, fmt, den):
    dm, om = (cw >> 1) & 1, (cw >> 3) & 1
    fin = ('ZERO', 'MID', 'LO', 'HI')
    if den & 1 and not dm and op not in (OP_ROUND, OP_RNDINT_ND, OP_FIST, OP_CVT):
        return False
    if den & 2 and not dm and op in (OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_CMP, OP_UCMP):
        return False
    if op in (OP_ADD, OP_SUB):                         # GA
        g = ('ZERO', 'MID') + (('HI',) if om else ())
        return fmt in (0, 3) and ka in g and kb in g
    if op == OP_MUL:                                   # GM
        return fmt in (0, 3) and ka in ('ZERO', 'MID') and kb in ('ZERO', 'MID')
    if op == OP_DIV:                                   # GD
        return ka in fin and kb in fin
    if op in (OP_SQRT, OP_ROUND, OP_SCALE):            # GD / GF
        return ka in fin
    if op in (OP_RNDINT, OP_RNDINT_ND):                # GR
        return ka in fin or (ka == 'DEN' and (dm or op == OP_RNDINT_ND))
    if op == OP_FIST:                                  # GI
        return ka in fin + ('DEN',)
    if op in (OP_CMP, OP_UCMP):                        # GC (an infinity compares as a number in A1)
        g = fin + ('INF',) + (('DEN',) if dm else ())
        return ka in g and kb in g
    return True


def p2_exec(op, a, b, cw, fmt, den, scale, stats=None):
    """One fpu3n_ex request, phase 2 style. Returns Res (r, wr, exc, c1, cc, ccw, q, qrnd) as fpu3n_ex gives it."""
    global CUR_CW
    CUR_CW = cw
    im, dm, zm, om, um = cw & 1, (cw >> 1) & 1, (cw >> 2) & 1, (cw >> 3) & 1, (cw >> 4) & 1
    pc, rc = (cw >> 8) & 3, (cw >> 10) & 3
    if scale & 0x20000:
        scale -= 0x40000
    ca, cb = cls(a), cls(b)
    sa, sb = sgn(a), sgn(b)
    uses_b = op in (OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_PREM, OP_PREM1, OP_CMP, OP_UCMP)
    if not uses_b:
        cb = ZERO
    if op == OP_SUB:
        sb ^= 1
    # DE (the S stage's in_de): a DEN-class operand or a converted m32 / m64 denormal (den), as fpu_arith / fpu3n_dp
    dna = (ca == DEN or (den & 1)) and op not in (OP_ROUND, OP_RNDINT_ND, OP_FIST, OP_CVT)
    dnb = (cb == DEN or (den & 2)) and op in (OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_CMP, OP_UCMP)
    dn = dna or dnb
    de = DE if dn else 0
    path = []

    def done(r):
        r.path = '+'.join(path)
        return r

    # ---------------- CVT: one pass (exact), no class check
    if op == OP_CVT:
        e = (a >> 64) & 0x7FFF
        s_ = sgn(a) if fmt & 1 else (a >> 63) & 1
        p = apath(IV(s_, e, 0), IV(sgn(a) if fmt & 1 else 0, e, (a & M64) << 3), cvt=True, a3='norm')
        path.append('CVT')
        r = r_fast(p, 3, 3, rc, 1, zsign=0)
        tr(tx_r(r), IV(s_, e, 0), IV(sgn(a) if fmt & 1 else 0, e, (a & M64) << 3), cvt=1, fmt=3, az=0, bz=0)
        return done(r)
    if op in (OP_PREM, OP_PREM1):                      # (FPREM's own microcode: classes checked there)
        return done(prem(op, a, b, ca, cb, sa, cw, fmt, scale, de, path))

    ka, kb = kcode(ca), kcode(cb)
    if fast_ok(op, ka, kb, cw, fmt, den):
        path.append('1:' + OPN[op])
        return done(one_pass(op, a, b, sa, sb, cw, fmt, scale, de))
    path.append('TRAP')
    # ---------------- the rare routine: class table first (fpu_arith's S_SPECIAL order), no pass
    t = table(op, a, b, ca, cb, sa, sb, cw, fmt, dn, path)
    if t is not None:
        return done(t)
    # ---------------- prefix passes, then the micro-op re-executed with an override
    if op in (OP_ADD, OP_SUB, OP_MUL):
        va = norm_pass(a) if (op == OP_MUL and ca == DEN) else widen(a)
        vb = norm_pass(b) if (op == OP_MUL and cb == DEN) else widen(b)
        if op == OP_MUL and ca == DEN: path.append('NORMa')
        if op == OP_MUL and cb == DEN: path.append('NORMb')
        t2 = opi_pass(op, va, vb, rc)
        path.append('OPI')
        path.append('FIN')
        r = fin_pass(t2, fmt, pc, rc, um, om)
        r.exc |= de
        return done(r)
    if op in (OP_DIV, OP_SQRT, OP_ROUND, OP_SCALE):
        assert ca == DEN or cb == DEN, (op, ka, kb)
        xa = norm_pass(a) if ca == DEN else None
        xb = norm_pass(b) if (cb == DEN and op == OP_DIV) else None
        if xa: path.append('NORMa')
        if xb: path.append('NORMb')
        path.append('RE:' + OPN[op])
        return done(one_pass(op, a, b, sa, sb, cw, fmt, scale, de, va=xa, vb=xb))
    raise AssertionError('rare routine: nothing for %s %s %s' % (OPN[op], ka, kb))


def one_pass(op, a, b, sa, sb, cw, fmt, scale, de, va=None, vb=None):
    """The micro-op as one pass (or one datapath op: DIV / SQRT with the injected FIN), operands as given or the
    rare routine's temporaries (va / vb, internal). ZERO operands are handled inside the pass."""
    um, om = (cw >> 4) & 1, (cw >> 3) & 1
    pc, rc = (cw >> 8) & 3, (cw >> 10) & 3
    im, zm = cw & 1, (cw >> 2) & 1
    va = va if va is not None else widen(a)
    vb = vb if vb is not None else widen(b)
    if op in (OP_ADD, OP_SUB):
        p = apath(va, vb, sub=op == OP_SUB, a3='norm')
        r = r_fast(p, fmt, pc, rc, om)
        tr(tx_r(r), va, IV(vb.s ^ (1 if op == OP_SUB else 0), vb.e, vb.m), fmt=fmt)
    elif op == OP_MUL:
        p = mpath(va, vb)
        if va.m == 0 or vb.m == 0:                     # (M path: an operand zero flag from P0 -> R's zero arm)
            p.zero = True
        r = r_fast(p, fmt, pc, rc, om, zsign=va.s ^ vb.s)
        tr(tx_r(r), va, vb, mul=1, fmt=fmt)
    elif op in (OP_DIV, OP_SQRT):
        # fpu3n_ex's finisher: zero operands, a negative radicand, then the div unit and the injected FIN
        if op == OP_DIV:
            if va.m == 0 and vb.m == 0:
                r = Res(r=INDEF, wr=im, exc=IE)
                return pk_special(r, fmt, op)
            if vb.m == 0:
                r = Res(r=ext(va.s ^ vb.s, 0x7FFF, J64), wr=zm, exc=ZE)
                return pk_special(r, fmt, op)
            if va.m == 0:
                r = Res(r=ext(va.s ^ vb.s, 0, 0))
                r.exc |= de
                return pk_special(r, fmt, op)
            q, stk = div_q(va.m >> 3, vb.m >> 3)
            if q >> 67:
                m = ((q >> 2) << 1) | (1 if (q & 3) or stk else 0)
                e = va.e - vb.e + 16383
            else:
                m = (((q >> 1) & ((1 << 66) - 1)) << 1) | (1 if (q & 1) or stk else 0)
                e = va.e - vb.e + 16382
            s_ = va.s ^ vb.s
        else:
            if va.m == 0:
                return pk_special(Res(r=a, exc=de), fmt, op)
            if va.s:
                return pk_special(Res(r=INDEF, wr=im, exc=IE), fmt, op)
            q, stk = sqrt_q(va.m >> 3, va.e & 1)
            m = ((q >> 2) << 1) | (1 if (q & 3) or stk else 0)
            e = ((va.e - 16383) >> 1) + 16383
            s_ = 0
        r = fin_pass(IV(s_, e, m & M67), fmt, pc, rc, um, om)
    elif op == OP_ROUND:
        r = fin_pass(va, fmt, pc, rc, um, om)
    elif op == OP_SCALE:
        r = fin_pass(IV(va.s, va.e + scale if va.m else va.e, va.m), 3, 3, rc, um, om)
    elif op in (OP_RNDINT, OP_RNDINT_ND):
        r = fin_pass(va, 0, 3, rc, 1, 1, rndi=True)
    elif op == OP_FIST:
        r1 = fin_pass(va, 0, 3, rc, 1, 1, rndi=True)   # RNDI -> T (rounding PE / C1 held), then INT
        r = int_pass(r1.r, fmt, 1 if r1.exc & PE else 0, r1.c1)
        return r
    elif op in (OP_CMP, OP_UCMP):
        p = apath(va, vb, a3='norm')
        cc = p.cc
        if va.m == 0 and vb.m == 0:                    # (A1: +-0 = +-0)
            cc = 0b100
        r = Res(wr=0, cc=cc, ccw=1)
        tr('2 %x 0 0 0' % cc, va, vb, cmp=1)
    else:
        raise ValueError(op)
    r.exc |= de
    return r


def table(op, a, b, ca, cb, sa, sb, cw, fmt, dn, path):
    """The rare routine's class table (microcode branches on the trapped operands' classes and signs): the
    special results of fpu_arith's S_SPECIAL / fpu3n_dp's sp_k, delivered by an XMOV (a value through fpu3n_ex with
    the routine's flags / wr / CC) - or None: prefix passes follow."""
    im, dm, zm = cw & 1, (cw >> 1) & 1, (cw >> 2) & 1
    res = Res()
    if op in (OP_CMP, OP_UCMP):
        res.wr = 0
        if ca == BAD or cb == BAD or (is_nan(ca) or is_nan(cb) if op == OP_CMP else (ca == SNAN or cb == SNAN)):
            res.exc = IE; res.ccw = 1; res.cc = 0b111
            path.append('T:cmp-ie'); return res
        if is_nan(ca) or is_nan(cb):
            res.ccw = 1; res.cc = 0b111
            path.append('T:cmp-qnan'); return res
        if dn and not dm:
            res.exc = DE
            path.append('T:de'); return res
        raise AssertionError('CMP trapped without a reason')
    if op == OP_FIST:
        if ca in (BAD, QNAN, SNAN, INF):
            res.wr = 0; res.exc = IE
            path.append('T:fist-ie'); return res
        raise AssertionError('FIST trapped without a reason')
    if ca == BAD or cb == BAD:
        res.exc = IE; res.wr = im; res.r = INDEF
        path.append('T:bad'); return pk_special(res, fmt, op)
    if is_nan(ca) or is_nan(cb):
        snan = ca == SNAN or cb == SNAN
        res.exc = IE if snan else 0
        res.wr = 1 if (im or not snan) else 0
        if is_nan(ca) and is_nan(cb):
            # two NaNs: the larger significand, the positive one on a tie - a CMP pass of |a|, |b| into a microcode
            # condition, then MOV QUIET
            p = apath(IV(0, 0x7FFF, (a & M64) << 3), IV(0, 0x7FFF, (b & M64) << 3), a3='norm')
            take_a = p.cc == 0b000 or (p.cc == 0b100 and not sa)
            tr('2 %x 0 0 0' % p.cc, IV(0, 0x7FFF, (a & M64) << 3), IV(0, 0x7FFF, (b & M64) << 3), cmp=1, az=0, bz=0)
            path.append('T:nan2+CMPABS')
            x = a if take_a else b
        else:
            x = a if is_nan(ca) else b
            path.append('T:nan')
        res.r = x | (1 << 62)
        return pk_special(res, fmt, op)
    if ((op in (OP_ADD, OP_SUB) and ca == INF and cb == INF and sa != sb) or
            (op == OP_MUL and ((ca == INF and cb == ZERO) or (ca == ZERO and cb == INF))) or
            (op == OP_DIV and ((ca == INF and cb == INF) or (ca == ZERO and cb == ZERO))) or
            (op == OP_SQRT and sa and ca != ZERO)):
        res.exc = IE; res.wr = im; res.r = INDEF
        path.append('T:inv'); return pk_special(res, fmt, op)
    if op == OP_DIV and cb == ZERO and ca not in (ZERO, INF):
        res.exc = ZE; res.wr = zm; res.r = ext(sa ^ sb, 0x7FFF, J64)
        path.append('T:ze'); return pk_special(res, fmt, op)
    if dn and not dm:
        res.exc = DE; res.wr = 0
        path.append('T:de'); return res
    de = DE if dn else 0

    def sp(r, name):
        r.exc |= de
        path.append('T:' + name)
        return pk_special(r, fmt, op)

    if op in (OP_ADD, OP_SUB):
        if ca == INF:
            return sp(Res(r=ext(sa, 0x7FFF, J64)), 'inf')
        if cb == INF:
            return sp(Res(r=ext(sb, 0x7FFF, J64)), 'inf')
    elif op == OP_MUL:
        if ca == INF or cb == INF:
            return sp(Res(r=ext(sa ^ sb, 0x7FFF, J64)), 'inf')
    elif op == OP_DIV:
        if ca == INF:
            return sp(Res(r=ext(sa ^ sb, 0x7FFF, J64)), 'inf')
        if cb == INF:
            return sp(Res(r=ext(sa ^ sb, 0, 0)), 'zero')
    elif op in (OP_ROUND, OP_SCALE, OP_SQRT, OP_RNDINT, OP_RNDINT_ND):
        if ca == INF:
            return sp(Res(r=a), 'ar')
        if op in (OP_RNDINT, OP_RNDINT_ND):
            raise AssertionError('RNDINT trapped without a reason')
    return None


def pk_special(res, fmt, op):
    """A class-table result for a memory format (ROUND fmt 1 / 2 only: the store shortcut's packing at IS)."""
    if fmt in (1, 2) and res.wr and op not in (OP_CMP, OP_UCMP):
        x = res.r
        res.r = pack(fmt, sgn(x), (x >> 64) & 0x7FFF, (x & M64) << 3)
    return res


def int_pass(t, fmt, held_pe, held_c1):
    r = int_pass0(t, fmt, held_pe, held_c1)
    s = sgn(t)
    tr('3 %016x %x %x 0' % (r.r & M64, r.wr, 1 if r.exc & IE else 0), IV(s if fmt == 3 else 0, 16446, 0),
       IV(s, (t >> 64) & 0x7FFF, (t & M64) << 3), int_=1, raw=1, fmt=fmt, az=1, bz=0)
    return r


def int_pass0(t, fmt, held_pe, held_c1):
    """INT (FIST step 2, as fpu3n_dp's S_INTW): the rounded value t (extended) -> integer; A1's range check."""
    s = sgn(t); e = (t >> 64) & 0x7FFF; m = t & M64
    one = m == J64
    bcdx = m >= 0xDE0B6B3A76400000
    bad = (e == 0x7FFF) or (e != 0 and not m >> 63) or e > 16446 or \
        (fmt == 0 and (e > 16398 or (e == 16398 and not (s and one)))) or \
        (fmt == 1 and (e > 16414 or (e == 16414 and not (s and one)))) or \
        (fmt == 2 and (e == 16446 and not (s and one))) or \
        (fmt == 3 and (e > 16442 or (e == 16442 and bcdx)))
    r = Res()
    if bad:
        r.wr = 0; r.exc = IE; r.c1 = 0
        r.r = (s << 79)
        return r
    p = apath(IV(s if fmt == 3 else 0, 16446, 0), IV(s, e, m << 3), int_=True, a3='raw')
    v = (p.sum >> 3) & M64
    if e == 0:
        v = 0
    r.r = (s << 79) | v
    r.exc = PE if held_pe else 0
    r.c1 = held_c1 if held_pe else 0
    return r


def prem(op, a, b, ca, cb, sa, cw, fmt, scale, de, path):
    """PREM / PREM1 (contract: finite nonzero operands, fmt 3, cw 037F, scale as fpu_arith; FPREM's microcode does
    the class checks). Denormal operands: NORM prefixes. fpu3n_div develops the quotient bits (half mode, scale[8]:
    the significand compare instead); fpu3n_ex then injects one pass PJ:
      r + 0      (x = r, y = 0),
      b - r      PREM1 rounded up (half mode: b - a; x = b, y = r at the same exponent, a one below),
    A3 normalizes, R rounds at fmt 3 (exact). A remainder can be tiny only when an operand is LO or DEN: then the
    microcode asks for the variant (PREM.rnd = 0: PJ returns the internal value) and runs FIN on it."""
    um, om = (cw >> 4) & 1, (cw >> 3) & 1
    pc, rc = (cw >> 8) & 3, (cw >> 10) & 3
    if ca in (INF, ZERO) or cb in (INF, ZERO):
        raise AssertionError('PREM contract')
    va = norm_pass(a) if ca == DEN else widen(a)
    vb = norm_pass(b) if cb == DEN else widen(b)
    if ca == DEN: path.append('NORMa')
    if cb == DEN: path.append('NORMb')
    var = ca in (LO, DEN) or cb in (LO, DEN)
    if scale & 0x100:
        gt = (va.m >> 3) > (vb.m >> 3)
        if not gt:
            res = Res(r=a)
            res.exc = de
            path.append('PREMH:ar')
            return res
        x, y, q, rnd, nm = IV(1 - sa, vb.e, vb.m), IV(sa, va.e, va.m), 0, 1, 'PREMH'
    else:
        n = scale & 0x7F
        q, rem2, rnd = prem_q(va.m >> 3, vb.m >> 3, n, op == OP_PREM1)
        base = va.e - n if scale & 0x80 else vb.e
        r = rem2 >> 1
        if rnd:
            x, y = IV(1 - sa, base, vb.m), IV(sa, base, r << 3)
        else:
            x, y = IV(sa, base, r << 3), IV(sa, base, 0)
        nm = 'PREM'
    p = apath(x, y, bz=not rnd, a3='norm')
    if var:
        path.append(nm + ':var+FIN')
        vv = IV(zero_sign(p, rc, keep=True), p.e, p.m) if not p.zero else IV(x.s, 0, 0)
        tr(tx_iv(vv), x, y, rnd=0, zk=1, fmt=fmt, az=0, bz=0 if rnd else 1)
        rr = fin_pass(vv, fmt, pc, rc, um, om)
    else:
        path.append(nm)
        rr = r_fast(p, fmt, pc, rc, om, zsign=x.s)
        tr(tx_r(rr), x, y, zk=1, fmt=fmt, az=0, bz=0 if rnd else 1)
    rr.q = q & M64
    rr.qrnd = 1 if rnd else 0
    rr.exc |= de
    return rr


# ------------------------------------------------------------------------------------------------ checking
def load(vecf, reff):
    vs = []
    with open(vecf) as f:
        for ln in f:
            t = ln.split()
            if len(t) == 7:
                vs.append(tuple(int(x, 16) for x in t))
    rs = []
    with open(reff) as f:
        for ln in f:
            t = ln.split()
            rs.append([int(t[0])] + [int(x, 16) for x in t[1:]])
    return vs, rs


def case_of(op, a, b, cw, fmt, den, sc, res):
    """The phase 2 table row this request falls in (for the per-case report)."""
    pth = res.path
    nm = OPN[op]
    if op in (OP_ROUND, OP_FIST):
        nm += ' fmt %d' % fmt
    if pth.startswith('1:'):
        ks = [kcode(cls(a))] + ([kcode(cls(b))] if op in (OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_CMP, OP_UCMP) else [])
        sub = ' (zero operand)' if 'ZERO' in ks else (' (denormal operand)' if 'DEN' in ks else '')
        return '%s: one pass%s' % (nm, sub)
    if 'T:' in pth:
        t = pth.split('T:')[1]
        if t.startswith('nan2'):
            return 'trap: two NaNs (CMPABS pass + MOV)'
        if t == 'de':
            return 'trap: DE unmasked (no write)'
        return 'trap: class table (%s)' % t.split('+')[0]
    if pth.startswith('TRAP+'):
        return '%s: trap, %s' % (nm, pth[5:])
    return '%s: %s' % (nm, pth)


def compare(v, ref, res, which):
    """which: 'ex' (fpu3n_ex) or 'ar' (fpu_arith). Returns a list of differing fields."""
    op, a, b, cw, fmt, den, sc = v
    if which == 'ex':
        r, wr, exc, c1, cc, ccw, q, qrnd = ref[0:8]
    else:
        r, wr, exc, c1, q, qrnd = ref[8:14]
        cc = ccw = 0
    d = []
    if op in (OP_CMP, OP_UCMP):
        if exc != res.exc:
            d.append('exc')
        if ccw != res.ccw or (ccw and cc != res.cc):
            d.append('cc')
        return d
    if wr != res.wr:
        d.append('wr')
    if exc != res.exc:
        d.append('exc')
    if wr and c1 != res.c1:
        d.append('c1')
    if wr:
        if op == OP_FIST and fmt != 3:
            if (r & M64) != (res.r & M64):
                d.append('r')
        elif r != res.r:
            d.append('r')
    if op in (OP_PREM, OP_PREM1):
        if q != res.q or qrnd != res.qrnd:
            d.append('q')
    return d


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--vec', nargs='+', default=[])
    ap.add_argument('--ref', nargs='+', default=[])
    ap.add_argument('--dir', default=None, help='p2run.sh output: vd.hex / rd.txt and v<s>.hex / r<s>.txt')
    ap.add_argument('--seeds', type=int, default=0)
    ap.add_argument('--before', action='store_true', help='tininess before rounding (fpu_arith; #57 open)')
    ap.add_argument('--trace', help='write every pass (fpu3n_dp\'s view) to this file, for sim/fpu3n/tb_p2pass.v')
    ap.add_argument('--show', type=int, default=5)
    ap.add_argument('--case', default=None)
    args = ap.parse_args()
    global TINY_AFTER, TRACE
    TINY_AFTER = not args.before
    trf = open(args.trace, "w") if args.trace else None
    if args.dir:
        args.vec = ['%s/vd.hex' % args.dir] + ['%s/v%d.hex' % (args.dir, i) for i in range(1, args.seeds + 1)]
        args.ref = ['%s/rd.txt' % args.dir] + ['%s/r%d.txt' % (args.dir, i) for i in range(1, args.seeds + 1)]
    tot = collections.Counter()
    bad = collections.Counter()
    badar = collections.Counter()
    exar = collections.Counter()
    n57 = collections.Counter()
    shown = collections.Counter()
    for vf, rf in zip(args.vec, args.ref):
        vs, rs = load(vf, rf)
        assert len(vs) == len(rs), (vf, len(vs), len(rs))
        for v, ref in zip(vs, rs):
            op = v[0]
            if trf:
                TRACE = []
            try:
                res = p2_exec(*v)
            except AssertionError as ex:
                res = Res(); res.path = 'ASSERT ' + str(ex); res.wr = -1
            if trf and TRACE:
                trf.write('\n'.join(TRACE) + '\n')
            c = case_of(*v, res) if not res.path.startswith('ASSERT') else '%s: model assertion' % OPN[op]
            tot[c] += 1
            d = compare(v, ref[1:], res, 'ex')
            if op <= OP_PREM1:
                dar = compare(v, ref[1:], res, 'ar')
                # #57 (fixed): fpu_arith raises UE as well where the value rounds up to the smallest normal - the
                # one known difference, counted in the #57 column, not as a mismatch
                k57 = res.t57 and TINY_AFTER and dar == ['exc'] and ref[11] == res.exc | UE
                if dar and res.t57 and TINY_AFTER and not k57:
                    # (UE unmasked: fpu_arith wraps / does not store - it must match this model with tininess
                    #  before rounding exactly)
                    TINY_AFTER, tr_keep, TRACE = False, TRACE, None
                    try:
                        k57 = not compare(v, ref[1:], p2_exec(*v), 'ar')
                    finally:
                        TINY_AFTER, TRACE = True, tr_keep
                if dar and not k57:
                    badar[c] += 1
                # the two references against each other
                dx = compare(v, ref[1:], Res(r=ref[9], wr=ref[10], exc=ref[11], c1=ref[12], q=ref[13], qrnd=ref[14]),
                             'ex')
                if dx and not k57:
                    exar[OPN[op]] += 1
            if res.t57:
                n57[c] += 1
            if d:
                bad[c] += 1
                if shown[c] < args.show and (args.case is None or args.case in c):
                    shown[c] += 1
                    op, a, b, cw, fmt, den, sc = v
                    print('MISMATCH [%s] %s fields %s path %s' % (c, OPN[op], ','.join(d), res.path))
                    print('   a %020x (%s) b %020x (%s) cw %04x fmt %d den %d sc %05x' %
                          (a, CLN[cls(a)], b, CLN[cls(b)], cw, fmt, den, sc))
                    print('   ex: r %020x wr %d exc %02x c1 %d cc %d/%d q %x/%d' % tuple(ref[1:9]))
                    if op <= OP_PREM1: print('   ar: r %020x wr %d exc %02x c1 %d q %x/%d' % tuple(ref[9:15]))
                    print('   p2: r %020x wr %d exc %02x c1 %d cc %d/%d q %x/%d' %
                          (res.r, res.wr, res.exc, res.c1, res.cc, res.ccw, res.q, res.qrnd))
    print()
    print('%-52s %9s %9s %9s %6s' % ('case', 'vectors', 'vs ex', 'vs arith', '#57'))
    for c in sorted(tot):
        print('%-52s %9d %9d %9d %6d' % (c, tot[c], bad[c], badar[c], n57[c]))
    print('%-52s %9d %9d %9d %6d' % ('total', sum(tot.values()), sum(bad.values()), sum(badar.values()),
                                     sum(n57.values())))
    if exar:
        print('reference disagreement fpu3n_ex vs fpu_arith (ops 0-10):', dict(exar))
    return 0 if not bad else 1


if __name__ == '__main__':
    sys.exit(main())
