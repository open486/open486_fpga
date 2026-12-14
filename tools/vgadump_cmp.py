#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Compare two vgadump runs (bios/vga/test/vgadump.S).

    vgadump_cmp.py REF_DIR NEW_DIR [--allow FILE] [--frames] [--quiet]
    vgadump_cmp.py --png IMAGE.ppm OUT.png         convert a P3 / P6 image

A run directory holds dump.txt (the console log) and shot_<nn>.ppm (simulation:
cap_<nn>.ppm is accepted too). Cases are matched by name; within a case every line
(RET, RD, MISC, SEQ, CRTC, GC, ATTR, PEL, DAC, ASVGA, BDA, BDA2, VEC, PLANE, BUF, FPTR) is
compared as a whole and, for register groups, register by register.

Allowlist file: one rule per line, '<case glob> <key>[.<index>] <reason>' - e.g.
    mode03*   PLANE.2   font differs (plane 2)
    *         VEC       font pointers point into each BIOS
A difference matching a rule is reported as 'allowed' and does not fail the comparison.
Exit status 0 when every difference is allowed (and, with --frames, all frames match).
"""
import argparse, fnmatch, os, re, struct, sys, zlib

GROUPS = {'SEQ', 'CRTC', 'GC', 'ATTR', 'ASVGA', 'RET', 'RD', 'PLANE'}
HEXSTR = {'DAC', 'BDA', 'BDA2', 'VEC', 'BUF'}
KEYS = GROUPS | HEXSTR | {'MISC', 'PEL', 'FPTR', 'SHOT'}


def parse(path):
    cases, cur, order = {}, None, []
    for raw in open(path, 'rb').read().decode('latin-1').split('\n'):
        line = ''.join(c for c in raw if 32 <= ord(c) < 127).strip()
        m = re.search(r'CASE ([0-9A-F]{2}) (\S+)', line)
        if m:
            name = m.group(2)
            if name in cases:
                name = name + '#' + m.group(1)
            cur = cases.setdefault(name, {'_no': m.group(1)})
            order.append(name)
            continue
        if cur is None or ' ' not in line:
            continue
        k, v = line.split(' ', 1)
        if k not in KEYS:                               # (e.g. the board's UART heartbeat lines)
            continue
        if k == 'SHOT':
            cur['_shot'] = v.strip()
            continue
        cur[k] = v.strip()
    return cases, order


def items(key, val):
    """-> list of (subkey, value) for per-register comparison"""
    if key in GROUPS:
        return [('%s.%d' % (key, i), x) for i, x in enumerate(val.split())]
    if key in HEXSTR:
        step = 6 if key == 'DAC' else 2
        return [('%s.%d' % (key, i), val[j:j + step]) for i, j in enumerate(range(0, len(val), step))]
    return [(key, val)]


def load_rules(path):
    rules = []
    if path:
        for line in open(path):
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            p = line.split(None, 2)
            rules.append((p[0], p[1], p[2] if len(p) > 2 else ''))
    return rules


def allowed(rules, case, sub):
    for cg, kg, why in rules:
        if fnmatch.fnmatch(case, cg) and (fnmatch.fnmatch(sub, kg) or fnmatch.fnmatch(sub.split('.')[0], kg)):
            return why
    return None


# ---------------------------------------------------------------- images
def read_ppm(path):
    data = open(path, 'rb').read()
    if data[:2] == b'P6':
        tok, pos = [], 2
        while len(tok) < 3:
            m = re.compile(rb'\s*(#[^\n]*\n\s*)*(\d+)').match(data, pos)
            tok.append(int(m.group(2)))
            pos = m.end()
        w, h, _ = tok
        px = data[pos + 1:pos + 1 + w * h * 3]
        return w, h, px
    tok = data.split()
    w, h = int(tok[1]), int(tok[2])
    return w, h, bytes(int(t) for t in tok[4:4 + w * h * 3])


def write_png(path, w, h, px):
    raw = b''.join(b'\0' + px[y * w * 3:(y + 1) * w * 3] for y in range(h))
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xFFFFFFFF)
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                           + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))


def frame_file(d, no):
    for n in ('shot_%s.ppm' % no, 'cap_%s.ppm' % no.lower(), 'cap_%s.ppm' % no):
        if os.path.exists(os.path.join(d, n)):
            return os.path.join(d, n)
    return None


def cmp_frames(ref, new, case, rno, nno):
    a, b = frame_file(ref, rno), frame_file(new, nno)
    if not a or not b:
        return 'missing frame (%s / %s)' % (a and 'ok' or 'none', b and 'ok' or 'none')
    wa, ha, pa = read_ppm(a)
    wb, hb, pb = read_ppm(b)
    if (wa, ha) != (wb, hb):
        return 'size %dx%d vs %dx%d' % (wa, ha, wb, hb)
    n = sum(1 for i in range(0, len(pa), 3) if pa[i:i + 3] != pb[i:i + 3])
    return None if n == 0 else '%d pixels differ' % n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('ref', nargs='?')
    ap.add_argument('new', nargs='?')
    ap.add_argument('--allow')
    ap.add_argument('--frames', action='store_true')
    ap.add_argument('--quiet', action='store_true')
    ap.add_argument('--png', nargs=2)
    a = ap.parse_args()
    if a.png:
        write_png(a.png[1], *read_ppm(a.png[0]))
        return
    rules = load_rules(a.allow)
    rc, rorder = parse(os.path.join(a.ref, 'dump.txt'))
    nc, _ = parse(os.path.join(a.new, 'dump.txt'))
    bad = allow_n = 0
    for case in rorder:
        r = rc[case]
        n = nc.get(case)
        if n is None:
            print('%-16s MISSING in new' % case)
            bad += 1
            continue
        for key in sorted(set(r) | set(n)):
            if key.startswith('_'):
                continue
            rv, nv = r.get(key, ''), n.get(key, '')
            if rv == nv:
                continue
            ri, ni = dict(items(key, rv)), dict(items(key, nv))
            diffs = [s for s in sorted(set(ri) | set(ni), key=lambda s: (len(s), s)) if ri.get(s) != ni.get(s)]
            for s in diffs:
                why = allowed(rules, case, s)
                if why:
                    allow_n += 1
                    if not a.quiet:
                        print('%-16s %-10s %s -> %s   (allowed: %s)' % (case, s, ri.get(s), ni.get(s), why))
                else:
                    bad += 1
                    print('%-16s %-10s %s -> %s' % (case, s, ri.get(s), ni.get(s)))
        if a.frames and '_shot' in r:
            res = cmp_frames(a.ref, a.new, case, r['_shot'], n.get('_shot', r['_shot']))
            if res:
                why = allowed(rules, case, 'FRAME')
                if why:
                    allow_n += 1
                    if not a.quiet:
                        print('%-16s FRAME      %s   (allowed: %s)' % (case, res, why))
                else:
                    bad += 1
                    print('%-16s FRAME      %s' % (case, res))
    print('---- %d cases, %d differences, %d allowed' % (len(rorder), bad, allow_n))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
