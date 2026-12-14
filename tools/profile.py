#!/usr/bin/env python3
# Sampling profile from a PROFILE build's UART log (debug_monitor: "%aaaaaaaa" = the linear address of the
# instruction running, every 2 ms). Histogram by region and by address.
#   tools/profile.py uart.raw [--from N] [--to N] [--gran 4096] [--top 40] [--map name=lo-hi ...]
# --from / --to: sample numbers (the log is cut by heartbeat lines too: --hb-from / --hb-to pick heartbeats, ~1 s each).
# --map: name linear ranges (hex), e.g. --map vmm=c0001000-c00fffff dibeng=8172a000-8173afff.
# Linear address classes when nothing is mapped: < 110000h real / V86 (DOS, BIOS); 80000000h-BFFFFFFFh shared
# Win16 / Win32 system arena (GDI, USER, DIBENG, display driver code); C0000000h+ VxDs (VMM, VJOYD, ...);
# 00400000h-7FFFFFFFh Win32 applications.
import argparse, re, collections

ap = argparse.ArgumentParser()
ap.add_argument('log')
ap.add_argument('--from', dest='frm', type=int, default=0)
ap.add_argument('--to', type=int, default=None)
ap.add_argument('--hb-from', type=int, default=None)
ap.add_argument('--hb-to', type=int, default=None)
ap.add_argument('--gran', type=lambda x: int(x, 0), default=0x1000)
ap.add_argument('--top', type=int, default=40)
ap.add_argument('--map', nargs='*', default=[])
ap.add_argument('--mapfile', default=None, help='a MODMAP driver log ("MM <module> <seg> <flags> <base> <limit>" lines, e.g. QEMU debugcon.txt)')
a = ap.parse_args()

data = open(a.log, 'rb').read().decode('latin1')
# walk the log in order: heartbeats ("@" lines) count seconds, "%" samples
samples = []
hb = 0
for m in re.finditer(r'%([0-9a-f]{8})|\n@[0-9a-f]{8} ', data):
    if m.group(1) is None: hb += 1
    else: samples.append((hb, int(m.group(1), 16)))
if a.hb_from is not None: samples = [s for s in samples if s[0] >= a.hb_from]
if a.hb_to is not None: samples = [s for s in samples if s[0] < a.hb_to]
samples = samples[a.frm:a.to]
n = len(samples)
if n == 0:
    print('no samples'); raise SystemExit(1)

maps = []
for spec in a.map:
    name, rng = spec.split('=')
    lo, hi = rng.split('-')
    maps.append((name, int(lo, 16), int(hi, 16)))

if a.mapfile:
    for l in open(a.mapfile, 'rb').read().decode('latin1').split('\n'):
        f = l.split()
        if len(f) == 6 and f[0] == 'MM' and f[1] != 'SELF':
            base, lim = int(f[4], 16), int(f[5], 16)
            if base and base != 0x01000000:
                maps.append(('%s seg %d' % (f[1], int(f[2], 16)), base, base + lim))
        elif len(f) >= 10 and f[:3] == ['MM', 'SELF', 'CS']:
            maps.append(('ARTYSVGA code', int(f[4], 16), int(f[4], 16) + int(f[5], 16)))
    maps.append(('KERNEL32 (Win32)', 0xBFF70000, 0xBFFCFFFF))
    maps.sort(key=lambda m: m[2] - m[1])         # the smallest range first

def cls(x):
    for name, lo, hi in maps:
        if lo <= x <= hi: return name
    if x < 0x110000: return 'real/V86 (DOS, BIOS)'
    if x >= 0xC0000000: return 'VxD (C0000000+)'
    if x >= 0x80000000: return 'shared arena (Win16 / system DLLs, 80000000+)'
    if x >= 0x00400000: return 'Win32 app (00400000+)'
    return 'low (< 4 MB, PM)'

print('%d samples (~%.1f s), heartbeats %d-%d' % (n, n * 0.002, samples[0][0], samples[-1][0]))
c = collections.Counter(cls(x) for _, x in samples)
print('\nby class:')
for k, v in c.most_common(): print('  %6.1f %%  %6d  %s' % (100.0 * v / n, v, k))
if maps:
    print('\nby segment (top %d):' % a.top)
    for k, v in collections.Counter(cls(x) for _, x in samples).most_common(a.top): print('  %6.1f %%  %6d  %s' % (100.0 * v / n, v, k))
r = collections.Counter(x // a.gran * a.gran for _, x in samples)
print('\nby %X-byte region (top %d):' % (a.gran, a.top))
for k, v in r.most_common(a.top): print('  %6.1f %%  %6d  %08x  %s' % (100.0 * v / n, v, k, cls(k)))
e = collections.Counter(x for _, x in samples)
print('\nhottest addresses:')
def where(x):
    for name, lo, hi in maps:
        if lo <= x <= hi: return '%s +%04x' % (name, x - lo)
    return cls(x)
for k, v in e.most_common(25): print('  %6.1f %%  %6d  %08x  %s' % (100.0 * v / n, v, k, where(k)))
