#!/usr/bin/env python3
"""estimate.py LITE.json [--fastx F.json] [--noscan N.json] [--trace TRACE] [--names NAMES] [--blocks 11,13,..]:
markdown tables for the memlat report - where each block's stall cycles go, and what ideas (1)-(4) would save.

Stall rollup (bubble cycles, see memlat_probe.vh), by the phase the waiting access is in:
  L2 hit          an L1 miss that hit the L2: hits x the measured cycles of one (calibrated on the L2-hit chase)
  DDR: controller row hit / closed / conflict / refresh (LiteDRAM's own latency, CPU cycles)
  DDR: crossing   clk -> ui (incl. ddr3_lite_app's buffer) and ui -> clk
  DDR: queued     behind posted writes / the scanout in the bridge's command FIFO or at the controller
  DDR: transport  the rest of a DDR read: engine, bus master, path, L2 lookup, 4 data beats, back
  writes          store queue full; reads waiting for c3_mem's write buffer (RAM / LFB targets)
  video           the VGA window (reads, and reads waiting behind VGA writes); LFB writes (store queue full)
Ideas:
  (1) crossing: measured with MEMLAT_FASTX (no synchronizer: the most a related-clock crossing can give) when given;
      'realistic' = half of it (one register stage less each way)
  (2) critical word first + early restart: 3 cycles per stalled L1 fill (the 4-beat return), +1 engine cycle
  (3) next-line prefetch (stream-detecting, tagged) from the trace - an upper bound
  (4) L2: 2-way / 512 KB / write-allocate of whole lines from the trace; a 1-cycle lookup: 1 cycle per L2 access
"""
import sys, json, subprocess, os, re

HIT_CYC = 14.0                                  # cycles one L1-miss/L2-hit load costs (block 11: 222297 / 15873)


def arg(name, default=None):
    if name in sys.argv:
        return sys.argv[sys.argv.index(name) + 1]
    return default


def load(p):
    return {n.split()[0]: s for n, s in json.load(open(p))} if p else {}


def rollup(s):
    ph = s['phases']
    e = s['ev']
    tot = lambda pred: sum(v for k, v in ph.items() if pred(*(k.split('|') if isinstance(k, str) else k)))
    ctrl = tot(lambda c, r, p: r in ('RAM', 'other') and p.startswith('controller'))
    lfb_ctrl = tot(lambda c, r, p: r == 'LFB' and c != 'store queue full')
    xing = tot(lambda c, r, p: r in ('RAM', 'other') and p.startswith('crossing'))
    queued = tot(lambda c, r, p: r in ('RAM', 'other') and c != 'store queue full' and
                 p in ('DDR: writes ahead / app busy', 'DDR: scanout read granted', 'cmd FIFO full (DDR write backlog)',
                       'bridge busy (writes / WC push)', 'bridge busy (other master)'))
    scan = tot(lambda c, r, p: p == 'DDR: scanout read granted')
    wq = tot(lambda c, r, p: c != 'store queue full' and p == 'queued: c3_mem writes first' and r in ('RAM', 'LFB', 'other'))
    sq = tot(lambda c, r, p: c == 'store queue full' and r != 'VGA' and r != 'LFB')
    vga = tot(lambda c, r, p: r == 'VGA')
    lfbw = tot(lambda c, r, p: r == 'LFB' and c == 'store queue full')
    memall = s['bubble']['store queue full'] + s['bubble']['D slow engine'] + s['bubble']['I fetch fill']
    nhit = e['l2hit_D'] + e['l2hit_I']
    # L2 hits that stalled: all D (the engine blocks); I hits in proportion to I stall cycles
    istall = s['bubble']['I fetch fill']
    nreadI = max(1, e['rd_I'])
    fI = min(1.0, istall / (nreadI * HIT_CYC)) if e['rd_I'] else 0.0
    l2hit = (e['l2hit_D'] + e['l2hit_I'] * fI) * HIT_CYC
    ddr_rest = memall - l2hit - ctrl - xing - queued - wq - sq - vga - lfbw - lfb_ctrl
    return dict(cycles=s['cycles'], mem=memall, l2hit=l2hit, ctrl=ctrl, xing=xing, queued=queued, scan=scan,
                transport=max(0, ddr_rest), writes=wq + sq, video=vga + lfbw + lfb_ctrl, fI=fI,
                nD=e['rd_D'], nI=e['rd_I'], nddr=e['lat_n'], nhit=nhit,
                l2acc=e['l2hit_D'] + e['l2hit_I'] + e['l2miss_D'] + e['l2miss_I'])


def pct(x, c):
    return 100.0 * x / c if c else 0.0


def whatif(trace, names):
    if not trace:
        return {}
    out = subprocess.run([sys.executable, os.path.join(os.path.dirname(__file__), 'trace_whatif.py'), trace] +
                         ([names] if names else []), capture_output=True, text=True).stdout
    res = {}
    cur = None
    for l in out.splitlines():
        m = re.match(r'== block (\w+)', l)
        if m:
            cur = m.group(1); res[cur] = {}
            continue
        m = re.match(r'\s+L2 (.+?)\s+hits\s+\d+ \(measured\s+\d+\)\s+saves\s+(\d+)', l)
        if m and cur:
            res[cur][m.group(1).strip()] = int(m.group(2))
        m = re.match(r'\s+next-line prefetch (\w+)\s+issued\s+(\d+) used\s+(\d+)\s+saves\s+(\d+)', l)
        if m and cur:
            res[cur]['pf_' + m.group(1)] = int(m.group(4))
    return res


def main():
    lite = load(sys.argv[1])
    fastx = load(arg('--fastx'))
    noscan = load(arg('--noscan'))
    names = {}
    if arg('--names'):
        for l in open(arg('--names')):
            if '|' in l:
                k, v = l.strip().split('|', 1); names[k.upper()] = v
    wi = whatif(arg('--trace'), arg('--names'))
    sel = arg('--blocks')
    blocks = [b for b in lite if not sel or b in sel.split(',')]
    print('| block | cycles | memory stall | L2 hit | DDR ctrl | DDR crossing | DDR queued (writes/scanout) | DDR transport | writes | video | scanout total (NOSCAN) |')
    print('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
    rows = {}
    for b in blocks:
        r = rollup(lite[b]); rows[b] = r
        c = r['cycles']
        sc = ''
        if b in noscan:
            d = c - noscan[b]['cycles']
            sc = '%d (%.1f%%)' % (d, pct(d, c))
        print('| %s %s | %d | %d (%.0f%%) | %d | %d | %d | %d | %d | %d | %d | %s |' % (
            b, names.get(b, ''), c, r['mem'], pct(r['mem'], c), r['l2hit'], r['ctrl'], r['xing'], r['queued'],
            r['transport'], r['writes'], r['video'], sc))
    print()
    print('| block | (1) crossing: measured (FASTX) | (2) CWF + early restart | (3) next-line prefetch (stream) | (4a) L2 2-way | (4b) L2 512K | (4c) L2 +WA | (4d) L2 1-cycle lookup |')
    print('|---|---:|---:|---:|---:|---:|---:|---:|')
    for b in blocks:
        r = rows[b]; c = r['cycles']
        f = lambda x: '%d (%.1f%%)' % (x, 100.0 * x / max(1, c - x))
        x1 = (c - fastx[b]['cycles']) if b in fastx else None
        nfill = r['nD'] + r['nI'] * r['fI']
        x2 = 3 * nfill
        w = wi.get(b, {})
        x3 = w.get('pf_stream', 0)
        x4a = w.get('256K 2-way', 0); x4b = w.get('512K DM', 0); x4c = w.get('256K DM +WA', 0)
        x4d = r['l2acc'] if r['fI'] >= 0.99 else r['nD'] + r['nI'] * r['fI']
        print('| %s %s | %s | %s | %s | %s | %s | %s | %s |' % (b, names.get(b, ''), f(x1) if x1 is not None else '-',
              f(x2), f(x3), f(x4a), f(x4b), f(x4c), f(x4d)))


if __name__ == '__main__':
    main()
