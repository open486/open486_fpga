#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Finish an option ROM image (docs/VGA_BIOS_IMPL.md 1.3).

    mkrom.py RAW.bin -o ROM.bin [--size 32768]
    mkrom.py RAW.bin -o ROM.bin --size 65536 --system     (system BIOS: no option ROM header;
                                                           the raw image is the full size)

Checks the 55 AA signature and the size byte (offset 2, in 512-byte blocks, must equal
--size / 512), pads with zeros to --size, and sets the last byte so that all bytes sum to
0 mod 256. Fails if the raw image does not leave room for the checksum byte. Prints the
space used.
"""
import argparse, sys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('raw')
    ap.add_argument('-o', required=True)
    ap.add_argument('--size', type=int, default=32768)
    ap.add_argument('--system', action='store_true')
    a = ap.parse_args()
    data = bytearray(open(a.raw, 'rb').read())
    if a.system:
        if len(data) != a.size:
            sys.exit('%s: %d bytes, expected %d' % (a.raw, len(data), a.size))
        data[-1] = 0
        data[-1] = (-sum(data)) & 0xFF
        open(a.o, 'wb').write(data)
        code = len(data[:0xE000].rstrip(b'\0'))
        print('%s: %d bytes; code + tables %d of %d (%d free below E000h)' % (a.o, len(data), code, 0xE000, 0xE000 - code))
        return
    if data[:2] != b'\x55\xAA':
        sys.exit('%s: no 55 AA signature' % a.raw)
    if data[2] * 512 != a.size:
        sys.exit('%s: size byte %02Xh does not match %d bytes' % (a.raw, data[2], a.size))
    if len(data) > a.size - 1:
        sys.exit('%s: %d bytes, more than %d (the last byte is the checksum)' % (a.raw, len(data), a.size - 1))
    used = len(data)
    data += bytes(a.size - len(data))
    data[-1] = (-sum(data[:-1])) & 0xFF
    assert sum(data) & 0xFF == 0
    open(a.o, 'wb').write(data)
    print('%s: %d of %d bytes used (%d free)' % (a.o, used, a.size, a.size - 1 - used))


if __name__ == '__main__':
    main()
