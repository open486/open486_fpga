#!/usr/bin/env python3
"""c3fpu_cmp.py REF.log RUN.log: tb_c3fpu logs - every (instruction, piece) filled must carry the reference's data (a
faulted try's earlier pieces are filled - written - before its retry fills them again: the same value), no piece may
be missing or extra, and the FNSTSW AX values must match. Exit 1 on a difference."""
import sys
def load(p):
    fills, ax, bad = {}, [], []
    for ln in open(p):
        f = ln.split()
        if not f: continue
        if f[0] == 'fill':
            v = ' '.join(f[2:])
            if f[1] in fills and fills[f[1]] != v: bad.append('%s: %s then %s' % (f[1], fills[f[1]], v))
            fills[f[1]] = v
        elif f[0] == 'ax': ax.append(ln.strip())
    return fills, ax, bad
r, ra, rb = load(sys.argv[1]); t, ta, tb = load(sys.argv[2])
err = ['ref repeat ' + x for x in rb] + ['repeat ' + x for x in tb]
for k in r:
    if k not in t: err.append('missing %s (%s)' % (k, r[k]))
    elif t[k] != r[k]: err.append('%s: %s, ref %s' % (k, t[k], r[k]))
for k in t:
    if k not in r: err.append('extra %s (%s)' % (k, t[k]))
if ra != ta: err.append('FNSTSW AX values differ (%d / %d)' % (len(ra), len(ta)))
if err:
    print('DIFF %d: %s' % (len(err), '; '.join(err[:5]))); sys.exit(1)
print('SAME %d pieces, %d AX' % (len(r), len(ra)))
