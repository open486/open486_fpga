#!/usr/bin/env python3
# nocmov.py <exe/dll/sys>...: fail if a binary can execute an instruction our CPU lacks (CMOVcc, FCMOVcc, FCOMI,
# FUCOMI: P6 and later; the board's CPU is a 486 / CPU586 Pentium without them - an illegal-instruction crash).
# MinGW's static C library is built for i686: its printf (__mingw_pformat, gdtoa) uses CMOV, so the user programs
# build with -D__USE_MINGW_ANSI_STDIO=0 (msvcrt's printf). Two CRT start-up helpers keep a CMOV, but run only for
# runtime pseudo-relocations: allowed only while the image's pseudo-relocation list is empty.
import re, subprocess, sys
BAD = re.compile(r'\s(cmov\w+|fcmov\w+|fcomip?|fucomip?)\s')
ALLOW = {'_mark_section_writable', '__GetPEImageBase'}
rc = 0
for f in sys.argv[1:]:
    dis = subprocess.run(['i686-w64-mingw32-objdump', '-d', f], capture_output=True, text=True, check=True).stdout
    nm = subprocess.run(['i686-w64-mingw32-nm', f], capture_output=True, text=True).stdout
    lst = {l.split()[2]: l.split()[0] for l in nm.splitlines() if 'RUNTIME_PSEUDO_RELOC_LIST' in l and len(l.split()) == 3}
    empty = lst.get('__RUNTIME_PSEUDO_RELOC_LIST__') == lst.get('__RUNTIME_PSEUDO_RELOC_LIST_END__')
    fn, hits = '?', {}
    for l in dis.splitlines():
        m = re.match(r'^[0-9a-f]+ <(.*)>:$', l)
        if m: fn = m.group(1); continue
        if BAD.search(l): hits[fn] = hits.get(fn, 0) + 1
    bad = {k: v for k, v in hits.items() if not (k in ALLOW and empty)}
    if bad:
        rc = 1
        print(f'{f}: FAIL, P6 instructions in ' + ', '.join(f'{k} ({v})' for k, v in sorted(bad.items())))
    else:
        print(f'{f}: no P6 instructions on any path that runs' + (f' (start-up helpers {sorted(hits)} unused: no pseudo-relocations)' if hits else ''))
sys.exit(rc)
