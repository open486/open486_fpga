#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Mark every section of a PE DLL but .reloc as shared (IMAGE_SCN_MEM_SHARED). Windows 95 loads a DLL whose sections
are all shared into the shared arena (2-3 GB), visible at the same address in every process - DirectDraw checks a HAL
DLL's callbacks with IsBadCodePtr in the application's process, but the DLL was loaded by DDHELP. GNU ld has no
switch for this. Usage: peshare.py file.dll"""
import struct, sys
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
pe = struct.unpack_from('<I', d, 0x3C)[0]
assert d[pe:pe + 4] == b'PE\0\0'
n = struct.unpack_from('<H', d, pe + 6)[0]
so = pe + 24 + struct.unpack_from('<H', d, pe + 20)[0]
for i in range(n):
    s = so + 40 * i
    if d[s:s + 8].rstrip(b'\0') != b'.reloc':
        struct.pack_into('<I', d, s + 36, struct.unpack_from('<I', d, s + 36)[0] | 0x10000000)
struct.pack_into('<I', d, pe + 24 + 64, 0)          # CheckSum: stale now (not checked for DLLs)
open(p, 'wb').write(d)
