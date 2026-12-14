#!/usr/bin/env python3
"""windows.py LOG [FROM TO]: one line per probe window of a long run (+ml_every=N), and the sum of the windows whose
start cycle is in [FROM, TO) as a block (same rollup as estimate.py)."""
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
import report_memlat as rm
import estimate as es

pts = []
for l in open(sys.argv[1], errors='replace'):
    i = l.find('[ml] post ')
    if i >= 0:
        f = l[i:].split()
        pts.append([int(x) for x in f[5:]])
print('%10s %6s %6s %6s %6s %6s %6s %7s %7s %7s %7s %7s %7s %7s' % ('start', 'IPC', 'mem%', 'D%', 'I%', 'SQ%', 'L2h', 'DDRrd',
      'DDRwr', 'scan', 'VGAwr', 'LFBwr', 'ctrl%', 'xing%'))
lo = int(sys.argv[2]) if len(sys.argv) > 2 else None
hi = int(sys.argv[3]) if len(sys.argv) > 3 else None
acc = None
for a, b in zip(pts, pts[1:]):
    d = [y - x for x, y in zip(a, b)]
    s = rm.summarize(d)
    r = es.rollup(s)
    c = s['cycles'] or 1
    e = s['ev']
    bb = s['bubble']
    print('%10d %6.3f %6.1f %6.1f %6.1f %6.1f %6d %7d %7d %7d %7d %7d %7.1f %7.1f' % (
        a[0], s['commits'] / c, 100.0 * r['mem'] / c, 100.0 * bb['D slow engine'] / c, 100.0 * bb['I fetch fill'] / c,
        100.0 * bb['store queue full'] / c, e['l2hit_D'] + e['l2hit_I'], e['ddr_rd'], e['ddr_wr'], e['scanout_rd'],
        e['vga_wr'], e['lfb_wr'], 100.0 * r['ctrl'] / c, 100.0 * r['xing'] / c))
    if lo is not None and lo <= a[0] < hi:
        acc = d if acc is None else [x + y for x, y in zip(acc, d)]
if acc:
    print()
    s = rm.summarize(acc)
    rm.show('windows %d-%d' % (lo, hi), s)
    r = es.rollup(s)
    print('   rollup:', {k: (round(v) if isinstance(v, float) else v) for k, v in r.items()})
