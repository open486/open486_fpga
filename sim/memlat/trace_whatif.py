#!/usr/bin/env python3
"""trace_whatif.py TRACE [NAMES]: what-if estimates from the memlat probe's bridge trace (+ml_trace=FILE).

Records: "R t line src kind lat cls" (a CPU read the bridge took at CPU cycle t; line = DDR3 address >> 4; src I / D;
kind 1 = L2 hit, 0 = from DDR3, 2 = bypass; lat = cycles from the bridge taking it to c3_mem having all of it),
"W t line" (a write the bridge took), "P t code" (a POST code: block boundary).

Per block:
  - L2 variants (direct mapped 256 KB = today's, checked against the measured hits; 512 KB / 1 MB direct mapped;
    256 / 512 KB 2-way LRU): write-through, no write allocate, PC RAM only (DDR3 line bit 23 clear). Reads that would
    hit save (their measured latency - the block's mean L2-hit latency).
  - next-line prefetch into the L2: on a demand miss of line L, L+1 is read from DDR3 right after the demand's data
    (one DDR3 read, PF cycles); a later demand read of L+1 hits (or waits for the prefetch still in flight).
    'always': every miss prefetches; 'stream': only when L-1 missed too (among the last 8 misses).
    Demand misses are not delayed by prefetches in flight (LiteDRAM pipelines reads; the bridge would need a second
    outstanding read) - an upper bound; useless prefetches are counted (DDR3 bandwidth).
"""
import sys
from collections import OrderedDict

LINE_FB = 1 << 23


def load(path):
    blocks = OrderedDict()
    cur = 'start'
    blocks[cur] = []
    for l in open(path):
        f = l.split()
        if not f:
            continue
        if f[0] == 'P':
            cur = f[2].upper()
            blocks.setdefault(cur, [])
        elif f[0] == 'R':
            blocks[cur].append(('R', int(f[1]), int(f[2], 16), f[3], int(f[4]), int(f[5]), int(f[6])))
        elif f[0] == 'W':
            blocks[cur].append(('W', int(f[1]), int(f[2], 16), int(f[3], 16) if len(f) > 3 else 0xFFFF))
    return blocks


class L2:
    def __init__(self, kb, ways, wa=False):
        self.wa = wa
        self.sets = kb * 1024 // 16 // ways
        self.ways = ways
        self.tags = [[] for _ in range(self.sets)]     # per set: LRU list of line numbers (most recent last)

    def lookup(self, line, fill):
        s = self.tags[line % self.sets]
        if line in s:
            s.remove(line); s.append(line)
            return True
        if fill:
            s.append(line)
            if len(s) > self.ways:
                s.pop(0)
        return False

    def write(self, line, mask=0xFFFF):
        s = self.tags[line % self.sets]
        if line in s:
            s.remove(line); s.append(line)
        elif self.wa and mask == 0:             # write allocate: a whole line written (write combining)
            s.append(line)
            if len(s) > self.ways:
                s.pop(0)


VARIANTS = [('256K DM (today)', 256, 1, False), ('512K DM', 512, 1, False), ('1M DM', 1024, 1, False),
            ('256K 2-way', 256, 2, False), ('512K 2-way', 512, 2, False), ('256K DM +WA', 256, 1, True),
            ('256K 2-way +WA', 256, 2, True)]


def l2_variants(blocks, hitlat, misslat):
    """one pass over the whole trace per variant (the cache state carries across blocks); per block: hits, saved"""
    out = {b: [] for b in blocks}
    for name, kb, ways, wa in VARIANTS:
        c = L2(kb, ways, wa)
        for b, recs in blocks.items():
            hits = saved = meas = 0
            for r in recs:
                if r[0] == 'W':
                    if not r[2] & LINE_FB:
                        c.write(r[2], r[3])
                    continue
                _, t, line, src, kind, lat, cls = r
                if kind == 1:
                    meas += 1
                if kind == 2 or line & LINE_FB:
                    continue
                if c.lookup(line, True):
                    hits += 1
                    if kind == 0:
                        saved += max(0, lat - hitlat[b])
                elif kind == 1:                 # a hit today that this variant loses: a DDR3 read instead
                    saved -= max(0, misslat[b] - lat)
            out[b].append((name, hits, meas, saved))
    return out


def prefetch(blocks, hitlat, pf_cyc, mode):
    """tagged next-line prefetch over today's L2 (256K DM): a demand miss of line L, or the first use of a prefetched
    line L, reads L+1 into the L2 (after the demand's data; pf_cyc cycles). Times are shifted by the cycles saved so
    far (the program runs ahead). Per block: (prefetches, used, saved)"""
    c = L2(256, 1)
    pend = {}                                   # line -> cycle (shifted) its prefetch is in the L2
    recent = []
    shift = 0
    out = {}
    for b, recs in blocks.items():
        iss = used = saved = 0
        for r in recs:
            if r[0] == 'W':
                if not r[2] & LINE_FB:
                    c.write(r[2])
                continue
            _, t, line, src, kind, lat, cls = r
            if kind == 2 or line & LINE_FB:
                continue
            t -= shift
            hit = c.lookup(line, True)
            trig = False
            done = t + lat
            if line in pend:
                ready = pend.pop(line)
                used += 1
                trig = True
                if kind == 0:                   # a real miss that the prefetch covers
                    newlat = hitlat[b] + max(0, ready - t)
                    if newlat < lat:
                        saved += lat - newlat; shift += lat - newlat
                    done = t + min(lat, newlat)
            elif not hit and kind == 0:
                trig = mode == 'always' or (line - 1) in recent
                recent = (recent + [line])[-8:]
            nxt = line + 1
            if trig and not (nxt & LINE_FB) and nxt not in c.tags[nxt % c.sets]:
                iss += 1
                pend[nxt] = done + pf_cyc
                c.lookup(nxt, True)             # the fill (it may evict)
        out[b] = (iss, used, saved)
    return out


def main():
    blocks = load(sys.argv[1])
    names = {}
    if len(sys.argv) > 2:
        for l in open(sys.argv[2]):
            if '|' in l:
                k, v = l.strip().split('|', 1)
                names[k.upper()] = v
    hitlat = {}
    for b, recs in blocks.items():
        hits = [r for r in recs if r[0] == 'R' and r[4] == 1]
        hitlat[b] = sum(r[5] for r in hits) / len(hits) if hits else 8.0
    misslat = {}
    for b, recs in blocks.items():
        ms = [r for r in recs if r[0] == 'R' and r[4] == 0]
        misslat[b] = sum(r[5] for r in ms) / len(ms) if ms else 30.0
    l2v = l2_variants(blocks, hitlat, misslat)
    pf_cyc = int(sys.argv[3]) if len(sys.argv) > 3 else 20
    pfa = prefetch(blocks, hitlat, pf_cyc, 'always')
    pfs = prefetch(blocks, hitlat, pf_cyc, 'stream')
    for b, recs in blocks.items():
        reads = [r for r in recs if r[0] == 'R']
        if not reads:
            continue
        hits = [r for r in reads if r[4] == 1]
        miss = [r for r in reads if r[4] == 0]
        misslat = sum(r[5] for r in miss) / len(miss) if miss else 0
        seq = sum(1 for a, b2 in zip(miss, miss[1:]) if b2[2] == a[2] + 1)
        print('== block %s %s: %d reads (%d I), L2 hits %d (mean %.1f cyc), DDR3 %d (mean %.1f cyc), sequential misses %d'
              % (b, names.get(b, ''), len(reads), sum(1 for r in reads if r[3] == 'I'), len(hits), hitlat[b], len(miss), misslat, seq))
        for name, h, meas, saved in l2v[b]:
            print('   L2 %-16s hits %7d (measured %7d)  saves %9d cycles' % (name, h, meas, saved))
        for mode, res in (('always', pfa), ('stream', pfs)):
            iss, used, saved = res[b]
            print('   next-line prefetch %-7s issued %7d used %7d  saves %9d cycles' % (mode, iss, used, saved))


if __name__ == '__main__':
    main()
