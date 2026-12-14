#!/usr/bin/env python3
# Radix-4 SRT digit selection for fpu3n_div (docs/CORE3_FPU.md, "fpu3n_div (as built)"): finds one table, indexed
# by the residual estimate y^ (4w truncated: 3 integer + 4 fraction bits, carry-save: y - y^ in [0, 2/16)) and the
# divisor / partial-root bucket, that is valid for division (d in [1/2, 1)) and for square root at every iteration j
# (scaled residual w_s = 4^j (x - S^2) / 2, recurrence w_s' = 4 w_s - k (S + k 4^-(j+1) / 2), S[0] = S0), prints
# the allowed threshold ranges per bucket and writes the table (argv[1], default qsel_tab.txt), then checks the
# thresholds fpu3n_div.v uses (qsel_hw.txt, the table model.py reads).
#   Env: NI (index bits below the leading 1; built: 4), T, MERGE, S0 (built: 0.75); S >= 1 / S < 1/2 saturate.
# Validity (rho = 2/3): with E = 4 e, e = 4^j (s - S) in [-rho, rho] the residual is 4 w_s = g(E) = E S + E^2 d/2
# (d = 4^-(j+1); division: d = 0, S = divisor); digit k is valid for a cell when every feasible E in it lies in
# [k - rho, k + rho]. S is sampled densely (and exactly at the endpoints) within each bucket; for j <= 5 the exact
# values S can take (multiples of 4^-j) are used instead.
import numpy as np, sys

RHO = 2.0 / 3.0

EPS = -1e-12                                    # (equality allowed: y < y^ + U strictly, buckets half-open)
import os
NI = int(os.environ.get('NI', '3'))           # divisor / root index bits below the leading 1
T = int(os.environ.get('T', '4'))             # estimate fraction bits
NR = 1 << NI
MERGE = int(os.environ.get('MERGE', '0'))
NB = NR if MERGE else NR + 2
S0 = float(os.environ.get("S0", "0.5"))           # the initial partial root
U = 2.0 / (1 << T)                              # estimate error bound (two truncated components)
YS = np.arange(-4 << T, 4 << T) / float(1 << T)  # estimate values (3 integer + T fraction bits)

def bucket_range(b, lo, hi):
    if b < NR:
        a, c = 0.5 + b / (2.0 * NR), 0.5 + (b + 1) / (2.0 * NR)
        if MERGE and b == 0: a = 0.0                  # (merged: S < 1/2 saturates to bucket 0, S >= 1 to the last)
        if MERGE and b == NR - 1: c = 2.0
    elif b == NR: a, c = 1.0, 2.0
    else: a, c = 0.0, 0.5
    return max(a, lo), min(c, hi), c

def valid_mask(S, j, sq):
    """valid[k+2][y] over all S in the array (True when valid for every S)"""
    out = np.ones((5, len(YS)), dtype=bool)
    if len(S) == 0: return out
    if sq:
        dl = 4.0 ** -(j + 1)
        fl = np.maximum(-4 * RHO, 4.0 ** (j + 1) * (0.5 - S))
        fh = np.minimum(4 * RHO, 4.0 ** (j + 1) * (1.0 - S))
    else:
        dl = 0.0
        fl = np.full_like(S, -4 * RHO); fh = np.full_like(S, 4 * RHO)
    g = lambda E: E * S[:, None] + E * E * dl / 2.0
    y = YS[None, :]
    empty = (fl[:, None] > fh[:, None]) | (g(fh[:, None]) < y) | (g(fl[:, None]) >= y + U)
    for k in range(-2, 3):
        lo = (y >= g(np.full_like(S, k - RHO)[:, None]) + EPS) | (fl[:, None] >= k - RHO - 0)
        hi = (y + U <= g(np.full_like(S, k + RHO)[:, None]) - EPS) | (fh[:, None] <= k + RHO)
        ok = empty | (lo & hi)
        out[k + 2] &= ok.all(axis=0)
    return out

def feasible_any(S, j, sq):
    if len(S) == 0: return np.zeros(len(YS), dtype=bool)
    if sq:
        dl = 4.0 ** -(j + 1)
        fl = np.maximum(-4 * RHO, 4.0 ** (j + 1) * (0.5 - S))
        fh = np.minimum(4 * RHO, 4.0 ** (j + 1) * (1.0 - S))
    else:
        dl = 0.0; fl = np.full_like(S, -4 * RHO); fh = np.full_like(S, 4 * RHO)
    g = lambda E: E * S[:, None] + E * E * dl / 2.0
    y = YS[None, :]
    empty = (fl[:, None] > fh[:, None]) | (g(fh[:, None]) < y) | (g(fl[:, None]) >= y + U)
    return (~empty).any(axis=0)

val = np.ones((NB, 5, len(YS)), dtype=bool)
feas = np.zeros((NB, len(YS)), dtype=bool)
NS = 4097
# division
for b in range(NR):
    a, c, _ = bucket_range(b, 0.5, 1.0)
    S = np.linspace(a, c, NS)
    val[b] &= valid_mask(S, 0, False); feas[b] |= feasible_any(S, 0, False)
# square root, j = 0 .. 33
for j in range(34):
    slo, shi = 0.5 - RHO * 4.0 ** -j, 1.0 + RHO * 4.0 ** -j
    for b in range(NB):
        a, c, cend = bucket_range(b, slo, shi)
        if a > c: continue
        if j <= 5:
            q = 4 ** j
            S = np.arange(np.ceil(a * q), np.floor(c * q) + 1) / q
            S = S[(S >= a) & (S <= c) & ((S < cend) | (b == NR))]
            if j == 0: S = np.array([S0]) if a <= S0 < cend else np.array([])
        else:
            S = np.linspace(a, c, NS)
        val[b] &= valid_mask(S, j, True); feas[b] |= feasible_any(S, j, True)

# choose: the valid digit nearest y / S_mid; don't-care cells continue the neighbour
tab = np.zeros((NB, len(YS)), dtype=int)
bad = 0
for b in range(NB):
    smid = 0.5 + (b + 0.5) / (2.0 * NR) if b < NR else (1.0 if b == NR else 0.48)
    for i, y in enumerate(YS):
        ks = [k for k in range(-2, 3) if val[b, k + 2, i]]
        if feas[b, i] and not ks:
            bad += 1; print("no digit: bucket %d y %.4f" % (b, y)); continue
        if not ks: ks = list(range(-2, 3))
        want = (y + U / 2) / smid
        tab[b, i] = min(ks, key=lambda k: (abs(k - want), abs(k)))
if bad: sys.exit("FAIL: %d cells" % bad)
# thresholds per bucket (monotone check)
for b in range(NB):
    t = tab[b]
    if any(t[i] > t[i + 1] for i in range(len(t) - 1)):
        print("bucket %d not monotone" % b)
    th = [YS[np.argmax(t >= k)] * (1 << T) if (t >= k).any() else None for k in (2, 1, 0, -1)]
    print("bucket %d: m2 %s m1 %s m0 %s m-1 %s" % (b, th[0], th[1], th[2], th[3]))
with open(sys.argv[1] if len(sys.argv) > 1 else "qsel_tab.txt", "w") as f:
    for b in range(NB):
        f.write(" ".join(str(x) for x in tab[b]) + "\n")
print("OK")

# allowed threshold ranges: m_k = the first y^ (units 2^-T) with digit >= k
rng = {}
for b in range(NB):
    for k in (2, 1, 0, -1):
        lo_m, hi_m = -(4 << T), (4 << T)
        for i, y in enumerate(YS):
            if not feas[b, i]: continue
            ks = [kk for kk in range(-2, 3) if val[b, kk + 2, i]]
            yi = int(round(y * (1 << T)))
            if max(ks) < k: lo_m = max(lo_m, yi + 1)     # digit must stay below k here
            if min(ks) >= k: hi_m = min(hi_m, yi)         # digit must be >= k here
        rng[b, k] = (lo_m, hi_m)
    print("bucket %2d: " % b + "  ".join("m%d [%d,%d]" % (k, *rng[b, k]) for k in (2, 1, 0, -1)))

# the thresholds used in hw/rtl/fpu3/fpu3n_div.v (chosen within the ranges above for fewer distinct values);
# checked cell by cell against the validity sets, then written as the full table
if NI == 4 and T == 4 and MERGE and S0 == 0.75:
    M2 = [12, 13, 14, 14, 15, 16, 16, 18, 18, 18, 20, 20, 20, 22, 22, 22]
    MM1 = [-13, -13, -14, -15, -15, -16, -17, -18, -18, -20, -20, -20, -22, -22, -22, -24]
    hw = np.zeros((NB, len(YS)), dtype=int)
    bad = 0
    for b in range(NB):
        m1 = 6 if b >= 7 else 4
        m0 = -7 if b >= 8 else -5
        for i, y in enumerate(YS):
            yi = int(round(y * (1 << T)))
            k = (yi >= M2[b]) + (yi >= m1) + (yi >= m0) + (yi >= MM1[b]) - 2
            hw[b, i] = k
            if feas[b, i] and not val[b, k + 2, i]:
                bad += 1; print("hw table: bucket %d y %d digit %d invalid" % (b, yi, k))
    with open("qsel_hw.txt", "w") as f:
        for b in range(NB): f.write(" ".join(str(x) for x in hw[b]) + "\n")
    print("hw table: %s" % ("OK" if not bad else "FAIL %d" % bad))
