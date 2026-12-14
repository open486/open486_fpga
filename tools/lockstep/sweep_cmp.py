#!/usr/bin/env python3
"""Compare an opcode-sweep run item by item (gen_rand.py --mode sweep).

  sweep_cmp.py PROGRAM.S RTL.txt REF.txt

Every sweep item ends at a recovery label (5NNN:). For each item, the register state when the
trace first reaches its end label is compared between the RTL and the reference (QEMU); an
item that never reaches its label in one trace (the run ended early) is reported too. Unlike
compare.py this does not stop at the first difference: every item starts from fresh
registers, so one wrong opcode does not hide the others. EFLAGS is compared on the defined
arithmetic flags only when both sides reached the label (undefined flags differ freely).
"""
import re, subprocess, sys, tempfile, os

F = ['eip', 'cs', 'eflags', 'eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi', 'ds', 'es', 'ss', 'fs', 'gs']

def labels(src):
    """end-label address -> the item's raw bytes line"""
    lst = tempfile.mktemp(suffix='.lst')
    subprocess.run(['as', '--32', '-a=' + lst, '-o', os.devnull, src], check=True)
    out = {}; last_bytes = None
    for l in open(lst, errors='replace'):
        m = re.match(r'\s*\d+\s+([0-9a-f]{4})\s+[0-9A-F]+\s+\.byte\s+(.*)', l)
        if m: last_bytes = m.group(2).strip()
        m = re.match(r'\s*\d+\s+(?:([0-9a-f]{4})\s+)?.*?\b(5\d{3}):', l)
        if m and last_bytes:
            # the label's address is the next instruction's: take it from the following line
            out[m.group(2)] = [None, last_bytes]
    # second pass: addresses of labels (gas lists them with the next line's address)
    addr = {}
    lines = open(lst, errors='replace').read().split('\n')
    for i, l in enumerate(lines):
        m = re.search(r'\b(5\d{3}):\s*$', l)
        if m and m.group(1) in out:
            for j in range(i + 1, min(i + 4, len(lines))):
                n = re.match(r'\s*\d+\s+([0-9a-f]{4})\s', lines[j])
                if n: addr[0xF0000 + int(n.group(1), 16)] = out[m.group(1)][1]; break
    os.unlink(lst)
    return addr

def states(trace, want):
    got = {}
    for l in open(trace):
        v = l.split()
        if len(v) < 16: continue
        e = int(v[0], 16)
        if e in want and e not in got: got[e] = dict(zip(F, [int(x, 16) for x in v]))
    return got

def main():
    src, rtl, ref = sys.argv[1:4]
    items = labels(src)
    a = states(rtl, items); b = states(ref, items)
    bad = 0
    for addr in sorted(items):
        ra, rb = a.get(addr), b.get(addr)
        if ra is None and rb is None: continue
        if ra is None or rb is None:
            print('%05x %-30s reached by %s only' % (addr, items[addr], 'rtl' if ra else 'ref')); bad += 1; continue
        d = [k for k in ('eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi', 'ds', 'es', 'fs', 'gs') if ra[k] != rb[k]]
        if (ra['eflags'] ^ rb['eflags']) & 0x0700: d.append('eflags(DF/IF/TF)')
        if d:
            bad += 1
            print('%05x %-30s %s' % (addr, items[addr], ' '.join('%s rtl=%x ref=%x' % (k, ra.get(k.split('(')[0], 0), rb.get(k.split('(')[0], 0)) for k in d)))
    print('%d items compared, %d differ' % (len(items), bad))

if __name__ == '__main__':
    main()
