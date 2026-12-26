#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Where core 3's cycles go: a table from a PROFILE_WHY build's profiler (docs/CPI_PROFILE.md).

  tools/whyprof.py LOG [--range LO-HI ...] [--from N] [--to N] [--top 20]     samples "%aaaaaaaacc" from the UART log
  tools/whyprof.py --sim LOG [--names FILE]                                   a simulation's exact "[why]" lines (+whyhist)

--range: only samples whose address is in one of the ranges (hex). --from / --to: sample numbers."""
import argparse, collections, re, sys

# code: (group, text); the same codes as hw/rtl/cpu/core3/c3_why.v and c3_commit.v's wwy
WHY = {
    0: ('work', 'micro-op inside an instruction'), 1: ('work', 'instruction finished'), 2: ('work', 'x87 instruction finished'),
    3: ('store', 'store queue full'), 4: ('fpu', 'store queue full, waiting for an x87 result'),
    5: ('i/o', 'port I/O'), 6: ('memory', 'page walk'), 7: ('other', 'fault'),
    8: ('fpu', 'FNSTSW waits for the FPU'), 9: ('fpu', 'FWAIT / x87 error check'), 10: ('fpu', 'FPU queue full'),
    11: ('memory', 'load: data cache miss'), 12: ('memory', 'load: uncached read'), 13: ('load', 'load: cache hit latency'),
    14: ('mul/div', 'integer multiply / divide'), 15: ('hazard', 'operand forwarding'),
    16: ('fpu', 'load waits for an x87 store'), 17: ('hazard', 'load waits for an older store'),
    18: ('memory', 'load behind a cache miss'), 19: ('load', 'load: cache port busy'),
    20: ('memory', 'address stage behind a cache miss'), 21: ('load', 'address stage: cache port busy'),
    22: ('hazard', 'address register not ready'), 23: ('hazard', '16-bit address'),
    24: ('branch', 'mispredicted jump'), 25: ('other', 'other restart (serializing, event)'),
    26: ('code', 'instruction cache miss'), 27: ('code', 'fetch: no bytes'), 28: ('decode', 'decoder / microcode / serializing'),
    29: ('idle', 'HLT'), 30: ('branch', 'jump found in the decoder'),
}


def table(c, out=sys.stdout):
    n = sum(c.values())
    ins = c[1] + c[2]
    print('%d cycles sampled; %d instructions finished; %s cycles an instruction' % (n, ins, '%.2f' % (n / ins) if ins else '-'), file=out)
    g = collections.Counter()
    for k, v in c.items(): g[WHY.get(k, ('?', '?'))[0]] += v
    for name, v in g.most_common():
        print('%6.1f %%  %s' % (100.0 * v / n, name), file=out)
        for k in sorted((k for k in c if WHY.get(k, ('?', '?'))[0] == name), key=lambda k: -c[k]):
            print('            %5.1f %%  %s' % (100.0 * c[k] / n, WHY.get(k, ('?', 'code %d' % k))[1]), file=out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('log'); ap.add_argument('--sim', action='store_true'); ap.add_argument('--names')
    ap.add_argument('--range', nargs='*', default=[]); ap.add_argument('--from', dest='frm', type=int, default=0)
    ap.add_argument('--to', type=int); ap.add_argument('--top', type=int, default=20)
    a = ap.parse_args()
    t = open(a.log, 'rb').read().decode('latin1')
    if a.sim:
        names = [l.split('|')[0] for l in open(a.names).read().split('\n') if l] if a.names else []
        for i, m in enumerate(re.finditer(r'\[why\] cycles (\d+)((?: \d+:\d+)*)', t)):
            c = collections.Counter({int(k): int(v) for k, v in (x.split(':') for x in m.group(2).split())})
            top = '  '.join('%s %.0f%%' % (WHY[k][1], 100.0 * v / int(m.group(1))) for k, v in c.most_common(4))
            print('%-26s %7s  %s' % (names[i - 1] if 0 < i <= len(names) else '-', m.group(1), top))
        return 0
    s = [(int(x, 16), int(y, 16)) for x, y in re.findall(r'%([0-9a-f]{8})([0-9a-f]{2})\n', t)][a.frm:a.to]
    rs = [tuple(int(v, 16) for v in r.split('-')) for r in a.range]
    if rs: s = [x for x in s if any(lo <= x[0] <= hi for lo, hi in rs)]
    if not s: print('no samples (is it a PROFILE_WHY build?)'); return 1
    table(collections.Counter(w for _, w in s))
    print('\nby 4 KB page: share of the samples, then its biggest reasons')
    pg = collections.defaultdict(collections.Counter)
    for ip, w in s: pg[ip >> 12][w] += 1
    for p, c in sorted(pg.items(), key=lambda x: -sum(x[1].values()))[:a.top]:
        k = sum(c.values())
        print('  %08x %5.1f %%  %s' % (p << 12, 100.0 * k / len(s), ', '.join('%s %.0f%%' % (WHY.get(w, ('', '?'))[1], 100.0 * v / k) for w, v in c.most_common(4))))
    return 0


if __name__ == '__main__': sys.exit(main())
