#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""Small test discs for the CD boot tests (bios/sys/test/boottest.S, mkcddisk.py): an ISO 9660 image (primary volume
descriptor, path tables, a root directory with the files) and, for a bootable kind, El Torito 1.0 structures - the
boot record volume descriptor at sector 17, the boot catalog (validation entry + initial / default entry) and the boot
image. Written from the published specifications (ECMA-119, El Torito 1.0), nothing else.

    mkiso.py PROG KIND OUT.iso       KIND: noemu, fd12, fd144, fd288, hd, data, noentry

Kinds:
  noemu    no emulation: PROG itself is the boot image (load segment 0 = 07C0h, 17 virtual sectors: 4.25 disc sectors)
  fd12 / fd144 / fd288   floppy emulation: a floppy image whose sectors 0-16 are PROG, the rest tagged 'FLPS' + sector
  hd       hard disk emulation: a 2 MB disk image (32 cylinders, 4 heads, 32 sectors; one partition from cylinder 0
           head 1 to the end, its end CHS giving the geometry) whose sectors 0-16 are PROG (the partition table at 446),
           the rest tagged 'HDIS' + sector
  data     not bootable: no boot record
  noentry  a boot record and a catalog whose initial entry is not bootable (80h, not 88h)
Every disc has DATA.BIN: 16 sectors, each 512-byte block 'ISOD', its disc sector, its block in that sector (0-3).
"""
import argparse, struct

S = 2048
HD_GEOM = (32, 4, 32)           # cylinders, heads, sectors per track
FD_GEOM = {'fd12': (1, 15), 'fd144': (2, 18), 'fd288': (3, 36)}  # media type, sectors per track
DATA_SECTORS = 16


def both16(v):
    return struct.pack('<H', v) + struct.pack('>H', v)


def both32(v):
    return struct.pack('<I', v) + struct.pack('>I', v)


def dirrec(name, lba, size, flags=0):
    n = len(name)
    r = bytearray(33 + n + (1 - n % 2))
    r[0] = len(r)
    r[2:10] = both32(lba)
    r[10:18] = both32(size)
    r[18:25] = bytes((126, 12, 10, 12, 0, 0, 0))    # 2026-12-10 12:00:00 GMT
    r[25] = flags
    r[28:32] = both16(1)
    r[32] = n
    r[33:33 + n] = name
    return bytes(r)


def tagged(tag, n, first=0):
    """n 512-byte blocks, each starting with tag + its number."""
    return b''.join((tag + struct.pack('<I', first + i)).ljust(512, b'\0') for i in range(n))


def chs(lba, heads, spt):
    c, r = divmod(lba, heads * spt)
    h, s = divmod(r, spt)
    return bytes((h, (s + 1) | ((c >> 8) << 6), c & 0xFF))


def boot_image(prog, kind):
    """(media type, system type, the image's bytes, the catalog's sector count)."""
    assert len(prog) <= 17 * 512 and prog[510:512] == b'\x55\xaa'
    p = prog.ljust(17 * 512, b'\0')
    if kind == 'noemu':
        return 0, 0, p, 17
    if kind in FD_GEOM:
        media, spt = FD_GEOM[kind]
        n = 80 * 2 * spt
        return media, 0, p + tagged(b'FLPS', n - 17, 17), 1
    if kind == 'hd':
        cyl, heads, spt = HD_GEOM
        n = cyl * heads * spt
        img = bytearray(p + tagged(b'HDIS', n - 17, 17))
        start = spt                                 # cylinder 0, head 1
        e = bytes((0x80,)) + chs(start, heads, spt) + bytes((0x06,)) + chs(n - 1, heads, spt) + \
            struct.pack('<II', start, n - start)
        img[446:462] = e
        return 4, 0x06, bytes(img), 1
    raise ValueError(kind)


def build(prog, kind):
    """The disc's bytes and what the tests expect: dict(media, image LBA, count, data LBA, sectors)."""
    boot = kind not in ('data',)
    files = []                                       # (name, lba, bytes)
    lba = 23
    if boot:
        cat_lba = 22
        if kind == 'noentry':
            media, systype, img, count = 0, 0, prog.ljust(17 * 512, b'\0'), 17
        else:
            media, systype, img, count = boot_image(prog, kind)
        img_lba = lba
        lba += (len(img) + S - 1) // S
        files.append((b'BOOT.IMG;1', img_lba, img))
    data_lba = lba
    data = b''.join(b''.join((b'ISOD' + struct.pack('<II', data_lba + k, j)).ljust(512, b'\0') for j in range(4))
                    for k in range(DATA_SECTORS))
    files.append((b'DATA.BIN;1', data_lba, data))
    lba += DATA_SECTORS
    total = lba
    if boot:
        files.insert(0, (b'BOOT.CAT;1', cat_lba, None))
    iso = bytearray(total * S)

    # root directory (sector 21)
    root = dirrec(b'\0', 21, S, 2) + dirrec(b'\1', 21, S, 2)
    for name, l, b in files:
        root += dirrec(name, l, S if b is None else len(b))
    assert len(root) <= S
    iso[21 * S:21 * S + len(root)] = root
    # path tables: L (19), M (20)
    iso[19 * S:19 * S + 10] = bytes((1, 0)) + struct.pack('<IH', 21, 1) + b'\0\0'
    iso[20 * S:20 * S + 10] = bytes((1, 0)) + struct.pack('>IH', 21, 1) + b'\0\0'
    # primary volume descriptor (16)
    pvd = bytearray(S)
    pvd[0] = 1
    pvd[1:6] = b'CD001'
    pvd[6] = 1
    pvd[8:40] = b'OPEN486'.ljust(32)
    pvd[40:72] = ('BOOTTEST_' + kind.upper()).encode().ljust(32)
    pvd[80:88] = both32(total)
    pvd[120:124] = both16(1)
    pvd[124:128] = both16(1)
    pvd[128:132] = both16(S)
    pvd[132:140] = both32(10)
    pvd[140:144] = struct.pack('<I', 19)
    pvd[148:152] = struct.pack('>I', 20)
    pvd[156:190] = dirrec(b'\0', 21, S, 2)
    pvd[190:813] = b' ' * (813 - 190)
    for o in (813, 830, 847, 864):
        pvd[o:o + 17] = b'2026121012000000\0' if o in (813, 830) else b'0000000000000000\0'
    pvd[881] = 1
    iso[16 * S:17 * S] = pvd
    nxt = 17
    if boot:
        brvd = bytearray(S)
        brvd[0] = 0
        brvd[1:6] = b'CD001'
        brvd[6] = 1
        brvd[7:39] = b'EL TORITO SPECIFICATION'.ljust(32, b'\0')
        struct.pack_into('<I', brvd, 0x47, cat_lba)
        iso[17 * S:18 * S] = brvd
        nxt = 18
        # the catalog: validation entry, initial / default entry
        v = bytearray(32)
        v[0] = 1
        v[1] = 0                                     # 80x86
        v[4:28] = b'OPEN486 TEST'.ljust(24, b'\0')
        v[30:32] = b'\x55\xAA'
        ck = -sum(struct.unpack('<16H', bytes(v))) & 0xFFFF
        struct.pack_into('<H', v, 28, ck)
        assert sum(struct.unpack('<16H', bytes(v))) & 0xFFFF == 0
        d = bytearray(32)
        d[0] = 0x80 if kind == 'noentry' else 0x88
        d[1] = media
        struct.pack_into('<HBBHI', d, 2, 0, systype, 0, count, img_lba)
        iso[cat_lba * S:cat_lba * S + 64] = v + d
    term = bytearray(S)
    term[0] = 255
    term[1:6] = b'CD001'
    term[6] = 1
    iso[nxt * S:(nxt + 1) * S] = term
    for name, l, b in files:
        if b is not None:
            iso[l * S:l * S + len(b)] = b
    exp = dict(sectors=total, data_lba=data_lba, data_n=DATA_SECTORS)
    if boot and kind != 'noentry':
        exp.update(media=media, img_lba=img_lba, count=count)
    return bytes(iso), exp


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('prog')
    ap.add_argument('kind', choices=['noemu', 'fd12', 'fd144', 'fd288', 'hd', 'data', 'noentry'])
    ap.add_argument('out')
    a = ap.parse_args()
    iso, exp = build(open(a.prog, 'rb').read(), a.kind)
    open(a.out, 'wb').write(iso)
    print(exp)


if __name__ == '__main__':
    main()
