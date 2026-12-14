#!/usr/bin/env python3
"""Decoder test vectors from objdump: every instruction of the given binaries' code.
  mkvec.py OUT bin:start:end:mode ...   (mode i386 or i8086)"""
import subprocess, sys, re
out = open(sys.argv[1], 'w'); n = 0
for spec in sys.argv[2:]:
    path, start, end, mode = spec.split(':')
    data = open(path, 'rb').read()
    dis = subprocess.run(['objdump', '-D', '-b', 'binary', '-m', mode, '--start-address=' + start, '--stop-address=' + end, path],
                         capture_output=True, text=True).stdout.split('\n')
    addrs = []
    for ln in dis:
        m = re.match(r'\s*([0-9a-f]+):\t([0-9a-f ]+)\t(.*)', ln)
        if m: addrs.append((int(m.group(1), 16), len(m.group(2).split()), m.group(3)))
    # objdump continues long instructions on a second line without a mnemonic: merge
    ins = []
    for a, l, t in addrs:
        if t.strip() == '' and ins: ins[-1][1] += l
        else: ins.append([a, l, t])
    for a, l, t in ins:
        if '(bad)' in t or l > 15: continue
        bs = data[a:a + 16].ljust(16, b'\0')
        out.write('%d %d %s\n' % (1 if mode == 'i386' else 0, l, ' '.join('%02x' % x for x in bs))); n += 1
print(n, 'vectors')
