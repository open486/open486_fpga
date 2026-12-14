#!/usr/bin/env python3
"""Compare two sample files ("left right" per line): count of differing samples, max error."""
import sys

a = open(sys.argv[1]).read().split('\n')
b = open(sys.argv[2]).read().split('\n')
if len(a) != len(b):
    print('%s: length differs (%d vs %d lines)' % (sys.argv[1], len(a), len(b)))
    sys.exit(1)
diff = maxe = peak = 0
first = None
for i, (x, y) in enumerate(zip(a, b)):
    if not x:
        continue
    xl, xr = map(int, x.split())
    yl, yr = map(int, y.split())
    peak = max(peak, abs(yl), abs(yr))
    e = max(abs(xl - yl), abs(xr - yr))
    if e:
        diff += 1
        maxe = max(maxe, e)
        if first is None:
            first = i
n = len([x for x in a if x])
print('%-28s %7d samples, peak %5d: %s' % (sys.argv[1].split('/')[-1], n, peak,
      'exact' if diff == 0 else '%d differ (max error %d, first at %d)' % (diff, maxe, first)))
sys.exit(1 if diff else 0)
