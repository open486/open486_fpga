#!/usr/bin/env python3
"""report.py LOG NAMES: cycles per instruction from a cpu_bench simulation log"""
import sys, re
N = 20
names = [l.split('|') for l in open(sys.argv[2]).read().split('\n') if l]
pts = [(int(m.group(1), 16), int(m.group(2))) for m in re.finditer(r'\[post\] (\w+) at cycle (\d+)', open(sys.argv[1], errors='replace').read())]
t = {c: t2 - t1 for (c, t1), (c2, t2) in zip(pts, pts[1:]) if 1 <= c <= len(names)}
base = t[1]
print('%-22s %8s   %s' % ('instruction', 'measured', 'Intel 486'))
for i, (n, k, ref) in enumerate(names, 1):
    k = int(k)
    if k: print('%-22s %8.1f   %s' % (n, (t[i] - base) / (16 * N * k), ref))
    else: print('%-22s %8.1f   (cycles per loop iteration)' % (n, base / N))
