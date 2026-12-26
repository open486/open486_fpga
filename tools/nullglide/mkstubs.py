#!/usr/bin/env python3
"""exports.txt (the names a real glide2x.dll exports) -> stubs.h: a stub for each one nullglide.c lacks; glide2x.def"""
import re, sys
src = open('nullglide.c').read()
names = [l.strip() for l in open('exports.txt') if l.strip()]
have = set(re.findall(r'\bAPI (\w+)\(', src))
with open('stubs.h', 'w') as h, open('glide2x.def', 'w') as d:
    d.write('LIBRARY glide2x.dll\nEXPORTS\n')
    for i, n in enumerate(names, 1):
        f, size = re.match(r'_(\w+)@(\d+)$', n).groups()
        if f not in have:
            args = ', '.join(f'int a{k}' for k in range(int(size) // 4)) or 'void'
            h.write(f'int API {f}({args}) {{ return 0; }}\n')
        d.write(f'    "{n}" = {f}@{size} @{i}\n')
