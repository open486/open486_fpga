#!/usr/bin/env python3
"""Generate the OPL3 log-sine and exponent tables into hw/rtl/port/opl3.v (module opl3_rom,
between the BEGIN GENERATED / END GENERATED lines).

  0..255   log-sine: round(-log2(sin((i + 0.5) / 256 * pi / 2)) * 256)
           (a quarter sine wave as attenuation in 1/256 octave steps)
  256..511 exponent: round(2 ^ ((255 - i) / 256) * 1024)
           (attenuation fraction back to a linear 11-bit mantissa)

These are the formulas of the tables in the OPL2 / OPL3 die ROMs.
Usage: tools/opl3_tables.py [path to opl3.v]
"""
import math
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, '..', 'hw', 'rtl', 'port', 'opl3.v')

logsin = [round(-math.log2(math.sin((i + 0.5) * math.pi / 512)) * 256) for i in range(256)]
expt = [round(2 ** ((255 - i) / 256) * 1024) for i in range(256)]
vals = logsin + expt
assert max(vals) < 4096

lines = []
for r in range(0, 512, 8):
    lines.append('    ' + ' '.join('t[%d] = 12\'h%03x;' % (r + k, vals[r + k]) for k in range(8)))

src = open(path).read()
b = src.index('// BEGIN GENERATED')
b = src.index('\n', b) + 1
e = src.index('// END GENERATED')
src = src[:b] + '\n'.join(lines) + '\n' + src[e:]
open(path, 'w').write(src)
print('wrote %d table entries into %s' % (len(vals), path))
