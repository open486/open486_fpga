#!/usr/bin/env python3
"""Let Windows 95's built-in Sound Blaster 16 driver play 48 kHz PCM.

The driver (SB16SND.DRV) asks CSPMAN.DLL (Creative's sound-processor manager, ordinal 30) whether a wave
format is supported. For PCM it accepts 5000..45000 Hz, the range of a real SB16's DSP 4.xx:

    cmp dword es:[si+4], 0000AFC8h      ; nSamplesPerSec > 45000: not supported (waveOutOpen error 32)
    ja  reject

A 48 kHz MP3 then goes through the wave mapper and MSACM32's PCM converter (resampling and 16 -> 8 bit,
one function call per sample: ~6% of the CPU on the board with Winamp). Our SB16 (hw/rtl/port/sb16.v)
takes any 16-bit rate through DSP commands 41h / 42h, so this raises the limit to 48000 Hz.

  patch_cspman48k.py CSPMAN.DLL [OUT]     patch a copy (default: CSPMAN.DLL in place, after checking it)

It checks the file is the Windows 95 OSR2 CSPMAN.DLL (18,576 bytes) with the expected instruction before
changing four bytes. Our own build of Windows' files is never distributed; this script is.
"""
import sys

OFF = 0x2974                                     # the cmp instruction
OLD = bytes.fromhex('662681 7c04 c8af0000'.replace(' ', ''))
NEW = bytes.fromhex('662681 7c04 80bb0000'.replace(' ', ''))   # 48000

src = sys.argv[1]
dst = sys.argv[2] if len(sys.argv) > 2 else src
d = bytearray(open(src, 'rb').read())
if d[OFF:OFF + len(NEW)] == NEW:
    print('already patched (48000 Hz)')
    sys.exit(0)
if len(d) != 18576 or d[OFF:OFF + len(OLD)] != OLD:
    sys.exit('not the expected CSPMAN.DLL (size %d, bytes %s)' % (len(d), d[OFF:OFF + len(OLD)].hex()))
d[OFF:OFF + len(NEW)] = NEW
open(dst, 'wb').write(d)
print('patched: PCM up to 48000 Hz ->', dst)
