#!/usr/bin/env python3
# Bit-level model of fpu3n_div's radix-4 SRT recurrence (the hardware's registers and widths) against the exact
# results of fpu3n_dp's radix-2 loop:
#   DIV / PREM: q = floor(na 2^n / nb), rem = 2 (na 2^n - nb q), n = nq - 1;  SQRT: q = isqrt(na << 71 or 72).
#   python3 model.py TABLE N [seed]
import sys, random

W = 72                                          # residual: 3 integer + 69 fraction bits, two's complement
FR = 69
MASK = (1 << W) - 1
NI, T = 4, 4

def sgn(v):
    v &= MASK
    return v - (1 << W) if v >> (W - 1) else v

def load_tab(fn):
    rows = [list(map(int, l.split())) for l in open(fn)]
    return rows

def run(tab, op, na, nb, xa0, nq):
    """op 0 DIV 1 SQRT 2 PREM 3 PREM1 -> (q, stk, rem, rnd, iterations)"""
    sq = op == 1
    if sq:
        # S0 = 3/4, w_s0 = (x - 9/16) / 2; x = na 2^-65 (xa0 = 1) or na 2^-64
        ws = (na << (FR - 66)) if xa0 else (na << (FR - 65))
        wc = (-(9 << (FR - 5))) & MASK
        S = 3 << (FR - 2)                       # S in units of 2^-69 (exact value; the hardware keeps S, SM)
        P, N = 0, 0                             # the digits; S0 contributes 3 2^66 to the 68-bit root
        m = 34
    else:
        n = nq - 1
        if n & 1: ws = na << (FR - 67); m = (n + 3) // 2      # w0 = x / 8
        else:     ws = na << (FR - 66); m = (n + 2) // 2      # w0 = x / 4
        wc = 0
        D = nb << (FR - 64)
        P, N = 0, 0
    ws &= MASK
    for j in range(m):
        yh = (((ws << 2) & MASK) >> (W - 3 - T)) + (((wc << 2) & MASK) >> (W - 3 - T))
        yh &= (1 << (3 + T)) - 1
        if yh >> (2 + T): yh -= 1 << (3 + T)
        if sq:
            if S >> FR: idx = 15
            elif not (S >> (FR - 1)) & 1: idx = 0
            else: idx = (S >> (FR - 1 - NI)) & 15
        else:
            idx = (nb >> (63 - NI)) & 15
        k = tab[idx][yh + (4 << T)]
        if sq:
            F = k * S + k * k * (1 << (FR - 3 - 2 * j))       # k (S + k 4^-(j+1) / 2)
        else:
            F = k * D
        g = (-F) & MASK
        # carry-save: (4 ws) + (4 wc) + g, exactly as the hardware (g = ~F + 1 for k > 0 through the carry-in)
        a, b = (ws << 2) & MASK, (wc << 2) & MASK
        if k > 0:   gg, cin = (~F) & MASK, 1
        elif k < 0: gg, cin = (-F) & MASK, 0
        else:       gg, cin = 0, 0
        s = a ^ b ^ gg
        c = (((a & b) | (a & gg) | (b & gg)) << 1 | cin) & MASK
        assert (s + c - (a + b - F)) & MASK == 0
        ws, wc = s, c
        if sq: S += k << (FR - 2 - 2 * j)       # S[j+1] = S[j] + k 4^-(j+1)
        P = 4 * P + max(k, 0); N = 4 * N + max(-k, 0)
    w = sgn(ws + wc)
    neg = w < 0
    if sq:
        Q = (3 << 66) + P - N - neg
        return Q, int(w != 0), None, 0, m
    Q = P - N - neg
    r = w + (D if neg else 0)
    assert r % (1 << (FR - 64)) == 0
    r >>= FR - 64
    rem = 2 * r
    rnd = int(op == 3 and rem >= nb and (rem != nb or (Q & 1)))
    return Q, int(r != 0), rem, rnd, m

def isqrt(v):
    x = int(v ** 0.5) if v < 1 << 100 else 1 << ((v.bit_length() + 1) // 2)
    while True:
        y = (x + v // x) // 2
        if y >= x: break
        x = y
    while x * x > v: x -= 1
    while (x + 1) * (x + 1) <= v: x += 1
    return x

def ref(op, na, nb, xa0, nq):
    if op == 1:
        R = na << (71 if xa0 else 72)
        q = isqrt(R)
        return q, int(R != q * q), None, 0
    n = nq - 1
    q = (na << n) // nb
    r = (na << n) - nb * q
    rem = 2 * r
    rnd = int(op == 3 and rem >= nb and (rem != nb or (q & 1)))
    return q, int(r != 0), rem, rnd

def rsig(rng):
    k = rng.randrange(10)
    m = rng.getrandbits(64) | (1 << 63)
    if k == 0: m = (1 << 63) | (rng.getrandbits(8) << rng.randrange(56))
    elif k == 1: m = ((1 << 64) - 1) ^ (rng.getrandbits(8) << rng.randrange(56))
    elif k == 2: m = (1 << 63) | ((1 << rng.randrange(64)) - 1)
    elif k == 3: m = (1 << 64) - 1
    elif k == 4: m = 1 << 63
    elif k == 5: m = (rng.randrange(8, 16) << 60) | rng.getrandbits(60)   # bucket edges
    return m

if __name__ == "__main__":
    tab = load_tab(sys.argv[1])
    n = int(sys.argv[2]); rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
    bad = 0
    for i in range(n):
        op = rng.randrange(4)
        na, nb = rsig(rng), rsig(rng)
        if rng.randrange(8) == 0: nb = na
        if rng.randrange(16) == 0 and op != 1:
            # exact quotients: na = nb * small (when it fits)
            nb = rsig(rng); f = rng.randrange(1, 4)
            if nb * f < (1 << 64) and (nb * f) >> 63: na = nb * f
        xa0 = rng.randrange(2)
        nq = 68 if op < 2 else rng.randrange(1, 65)
        if op == 1 and rng.randrange(4) == 0:
            # roots next to a bucket edge of S (1/2 + b/32), within a few units of 2^-e
            from fractions import Fraction as Fq
            e = rng.randrange(4, 70)
            sr = Fq(16 + rng.randrange(17), 32) + Fq(rng.randrange(-3, 4), 1 << e)
            if Fq(1, 2) <= sr < 1:
                xx = sr * sr
                xa0 = int(xx < Fq(1, 2))
                v = xx * (1 << (65 if xa0 else 64))
                na = min(max(int(v) + rng.randrange(-1, 2), 1 << 63), (1 << 64) - 1)
        elif op == 1 and rng.randrange(8) == 0:
            # perfect squares: na = r^2 aligned
            r = rng.getrandbits(32) | (1 << 31)
            na = r * r
            while not na >> 63: na <<= 1
            if na >> 64: na >>= 1
        got = run(tab, op, na, nb, xa0, nq)
        want = ref(op, na, nb, xa0, nq)
        if got[:4] != want:
            bad += 1
            if bad < 10: print("FAIL op %d na %x nb %x xa0 %d nq %d got %s want %s" % (op, na, nb, xa0, nq, got, want))
    print("%d vectors, %d failures" % (n, bad))
