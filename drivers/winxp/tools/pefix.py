#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# pefix.py: final touches on a PE image built by GNU ld for Windows 2000 / XP kernel mode.
#   pefix.py FILE [--driver]     --driver: clear IMAGE_FILE_DLL (a .sys is not a DLL)
#   pefix.py FILE --check        only check: the checksum is right, subsystem native, prints the imports' DLLs
# Always writes the PE checksum (the algorithm of imagehlp's CheckSumMappedFile: 16-bit one's-complement sum of the
# file with the checksum field taken as 0, plus the file length).
import struct, sys


def pe_offsets(b):
    if b[:2] != b'MZ':
        sys.exit('not an MZ image')
    pe = struct.unpack_from('<I', b, 0x3C)[0]
    if b[pe:pe + 4] != b'PE\0\0':
        sys.exit('no PE header')
    coff = pe + 4
    opt = coff + 20
    if struct.unpack_from('<H', b, opt)[0] != 0x10B:
        sys.exit('not PE32')
    return coff, opt


def checksum(b, csum_off):
    s = 0
    n = len(b)
    data = b + (b'\0' if n & 1 else b'')
    for i in range(0, len(data), 2):
        if i == csum_off or i == csum_off + 2:
            continue
        s += data[i] | (data[i + 1] << 8)
        s = (s & 0xFFFF) + (s >> 16)
    s = (s & 0xFFFF) + (s >> 16)
    return (s + n) & 0xFFFFFFFF


def main():
    path = sys.argv[1]
    args = sys.argv[2:]
    b = bytearray(open(path, 'rb').read())
    coff, opt = pe_offsets(b)
    csum_off = opt + 64
    if '--check' in args:
        want = checksum(bytes(b), csum_off)
        have = struct.unpack_from('<I', b, csum_off)[0]
        sub = struct.unpack_from('<H', b, opt + 68)[0]
        ch = struct.unpack_from('<H', b, coff + 18)[0]
        print('%s: checksum %08X (%s), subsystem %d, characteristics %04X' %
              (path, have, 'OK' if have == want else 'WRONG, want %08X' % want, sub, ch))
        sys.exit(0 if have == want and sub == 1 else 1)
    if '--driver' in args:
        ch = struct.unpack_from('<H', b, coff + 18)[0]
        struct.pack_into('<H', b, coff + 18, ch & ~0x2000)
    struct.pack_into('<I', b, csum_off, 0)
    struct.pack_into('<I', b, csum_off, checksum(bytes(b), csum_off))
    open(path, 'wb').write(b)


if __name__ == '__main__':
    main()
