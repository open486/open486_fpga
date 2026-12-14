#!/usr/bin/env python3
"""report_memlat.py LOG [NAMES] [--json OUT]: per-block memory-wait accounting from a tb_pc_soc run with MEMLAT.

A block is the interval between two POST codes (port 80h); its counters are the differences of the probe's
cumulative "[ml] post" lines. NAMES: lines "XX|name" (hex POST code that opens the block)."""
import sys, re, json

NC, NR, NP = 5, 4, 20
CAUSES = ['store queue full', 'D slow engine', 'I fetch fill', 'I/O', 'other']
REGIONS = ['RAM', 'LFB', 'VGA', 'other']
PHASES = ['engine/fetch overhead', 'queued: c3_mem writes first', 'queued: the other read first',
          'path to the bridge', 'bridge busy (writes / WC push)', 'bridge busy (other master)', 'L2 lookup / hit data',
          'cmd FIFO full (DDR write backlog)', 'DDR: writes ahead / app busy', 'crossing in (clk -> ui) + app',
          'DDR: scanout read granted', 'controller: row hit', 'controller: bank closed', 'controller: row conflict',
          'controller: refresh', 'crossing out (ui -> clk)', 'bridge data beats', 'back to c3_mem', 'VGA window',
          'bus write accepted']
M0 = 7
EV = M0 + 3 * NR * NP
EVN = ['rd_D', 'rd_I', 'rd_O', 'l2hit_D', 'l2hit_I', 'l2miss_D', 'l2miss_I', 'bypass', 'wr', 'ddr_wr', 'scanout_rd',
       'cls_hit', 'cls_closed', 'cls_conflict', 'refresh_hit', 'lat_sum', 'lat_n', 'ctrl_ui_sum', 'ddr_rd', 'wc_merge',
       'vga_rd', 'vga_wr', 'lfb_wr', 'lfb_rd', 'l2miss_O', 'l2hit_O', 'fill_D', 'fill_I', 'sq_iq']


def parse(path):
    pts = []
    for l in open(path, errors='replace'):
        m = re.search(r'\[ml\] post (\w+) cyc (\d+) (.*)', l)
        if m:
            pts.append((int(m.group(1), 16), [int(x) for x in m.group(3).split()]))
    return pts


def blocks(pts):
    out = []
    for (c, a), (c2, b) in zip(pts, pts[1:]):
        out.append((c, [y - x for x, y in zip(a, b)]))
    return out


def summarize(d):
    s = {'cycles': d[0], 'commits': d[1], 'bubble': {CAUSES[i]: d[2 + i] for i in range(NC)}}
    ph = {}
    for c in range(3):
        for r in range(NR):
            for p in range(NP):
                v = d[M0 + (c * NR + r) * NP + p]
                if v:
                    ph[(CAUSES[c], REGIONS[r], PHASES[p])] = v
    s['phases'] = ph
    s['ev'] = {EVN[i]: d[EV + i] for i in range(len(EVN))}
    return s


def show(name, s):
    cyc = s['cycles'] or 1
    print('== %s: %d cycles, %d micro-ops committed' % (name, s['cycles'], s['commits']))
    for k, v in s['bubble'].items():
        if v:
            print('   bubble %-18s %10d  %5.1f%%' % (k, v, 100.0 * v / cyc))
    for (c, r, p), v in sorted(s['phases'].items(), key=lambda kv: -kv[1]):
        if v * 1000 >= cyc:
            print('      %-16s %-5s %-36s %10d  %5.1f%%' % (c, r, p, v, 100.0 * v / cyc))
    e = s['ev']
    lat = e['lat_sum'] / e['lat_n'] if e['lat_n'] else 0
    ctrl = e['ctrl_ui_sum'] / e['lat_n'] if e['lat_n'] else 0
    print('   reads D %d I %d; L2 hit D %d I %d, miss D %d I %d (other masters: hit %d miss %d); bypass %d'
          % (e['rd_D'], e['rd_I'], e['l2hit_D'], e['l2hit_I'], e['l2miss_D'], e['l2miss_I'], e['l2hit_O'], e['l2miss_O'], e['bypass']))
    print('   CPU reads from DDR3: %d, mean %.1f cycles bridge-accept -> done (controller %.1f ui cycles); classes hit/closed/conflict %d/%d/%d, refresh in window %d'
          % (e['lat_n'], lat, ctrl, e['cls_hit'], e['cls_closed'], e['cls_conflict'], e['refresh_hit']))
    print('   bridge writes %d (WC merges %d), DDR3 write commands %d, DDR3 system reads %d, scanout reads %d; VGA rd/wr %d/%d, LFB rd/wr %d/%d'
          % (e['wr'], e['wc_merge'], e['ddr_wr'], e['ddr_rd'], e['scanout_rd'], e['vga_rd'], e['vga_wr'], e['lfb_rd'], e['lfb_wr']))


def main():
    argv = sys.argv[1:]
    jout = None
    if '--json' in argv:
        i = argv.index('--json'); jout = argv[i + 1]; del argv[i:i + 2]
    args = argv
    names = {}
    if len(args) > 1:
        for l in open(args[1]):
            if '|' in l:
                k, v = l.strip().split('|', 1)
                names[int(k, 16)] = v
    res = []
    for c, d in blocks(parse(args[0])):
        s = summarize(d)
        nm = '%02X %s' % (c, names.get(c, ''))
        show(nm, s)
        res.append((nm, s))
    if jout:
        out = jout
        json.dump([(n, {k: (v if k != 'phases' else {'|'.join(kk): vv for kk, vv in v.items()}) for k, v in s.items()})
                   for n, s in res], open(out, 'w'), indent=1)


if __name__ == '__main__':
    main()
