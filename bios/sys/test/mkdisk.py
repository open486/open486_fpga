#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Raw test disk for bios/sys/test/disktest.S: sectors 0-16 = the program, sector L >= 32 =
dword L then (L * 7 + i) & FFh for byte i.

    mkdisk.py disktest.bin out.img [--sectors N]   (default 4 * 16 * 63 = 4032: geometry 4/16/63)
"""
import argparse, struct
ap = argparse.ArgumentParser()
ap.add_argument('prog')
ap.add_argument('out')
ap.add_argument('--sectors', type=int, default=4 * 16 * 63)
a = ap.parse_args()
prog = open(a.prog, 'rb').read()
assert len(prog) <= 17 * 512 and prog[510:512] == b'\x55\xaa', 'program: max 17 sectors, 55 AA at 510'
with open(a.out, 'wb') as f:
    f.write(prog.ljust(32 * 512, b'\0'))
    for L in range(32, a.sectors):
        f.write(struct.pack('<I', L) + bytes((L * 7 + i) & 0xFF for i in range(4, 512)))
