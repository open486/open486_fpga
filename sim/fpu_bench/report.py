#!/usr/bin/env python3
"""report.py LOG NAMES: cycles per instruction from a loop_bench simulation log"""
import sys, re
N = 40
names = [l.split('|') for l in open(sys.argv[2]).read().split('\n') if l]
pts = [(int(m.group(1), 16), int(m.group(2))) for m in re.finditer(r'\[post\] (\w+) at cycle (\d+)', open(sys.argv[1], errors='replace').read())]
t = {c: t2 - t1 for (c, t1), (c2, t2) in zip(pts, pts[1:]) if 1 <= c <= len(names)}
base = t[1]
for i, (n, k) in enumerate(names, 1):
    k = int(k)
    if k: print('%-16s %5.1f cycles/instr' % (n, (t[i] - base) / (16 * N * k)))
    else: print('%-16s %5.1f cycles/iteration' % (n, base / N))
