#!/usr/bin/env python3
"""Build a Windows 95 VxD (a 32-bit LE "linear executable") from a GNU ld ELF file.

  mkle.py --elf FILE.elf --out FILE.VXD --module NAME --ddb NAME_DDB
          --desc "NAME Device (Version 4.0)"

The ELF must be linked at address 0 with relocations kept (ld -q / --emit-relocs), its
code and data in one section, .text (drivers/win95/src/vxd.ld). The VxD gets one object,
locked (never paged out or discarded) and preloaded, like a VxD's LCODE object. The DDB
(the VxD's Device Descriptor Block) is exported as ordinal 1 under the name --ddb, which
is how VMM / VXDLDR find it.

Fixups: every R_386_32 relocation in .text (an absolute address of one of our own labels)
becomes an LE internal fixup "32-bit offset, object 1". PC-relative relocations
(R_386_PC32) need none: the object is moved as a whole. Calls to VMM and other VxDs go
through INT 20h dynamic links (VMMCALL / VXDCALL in vxd.inc), which VMM patches itself,
so there are no imports.

Layout follows what Microsoft's LINK /VXD writes (checked against Windows 95's
CIRRUS.VXD): MZ stub, LE header at 0x80, object table, object page table, resident
names, entry table, fixup page table, fixup records, data pages at a 512-byte boundary,
then the non-resident name table (the description).
"""
import argparse, struct, subprocess

PAGE = 0x1000
OBJ_FLAGS = 0x2045        # readable | executable | preload | 32-bit (as CIRRUS.VXD's LCODE)
MODULE_FLAGS = 0x00038000  # virtual device driver (as LINK /VXD writes it)


def section(elf, name):
    """(ELF bytes, file offset, size, address, type) of an ELF32 section."""
    d = open(elf, 'rb').read()
    shoff, = struct.unpack_from('<I', d, 0x20)
    shentsize, shnum, shstrndx = struct.unpack_from('<HHH', d, 0x2E)
    sh = [struct.unpack_from('<10I', d, shoff + i * shentsize) for i in range(shnum)]
    strtab = sh[shstrndx]
    for s in sh:
        n = d[strtab[4] + s[0]:].split(b'\0', 1)[0].decode()
        if n == name:
            return d, s[4], s[5], s[3], s[1]
    return d, None, 0, 0, 0


def relocations(elf):
    """Offsets in .text of R_386_32 relocations (readelf, so no ELF parser is needed)."""
    out = subprocess.run(['readelf', '-rW', elf], capture_output=True, text=True, check=True).stdout
    offs, cur = [], None
    for line in out.splitlines():
        if line.startswith('Relocation section'):
            cur = line.split("'")[1]
            continue
        f = line.split()
        if len(f) >= 3 and cur and all(c in '0123456789abcdef' for c in f[0]):
            if cur != '.rel.text':
                raise SystemExit('unexpected relocation section %s' % cur)
            if f[2] == 'R_386_32':
                offs.append(int(f[0], 16))
            elif f[2] not in ('R_386_PC32', 'R_386_PLT32'):
                raise SystemExit('unsupported relocation %s at %s' % (f[2], f[0]))
    return sorted(offs)


def symbol(elf, name):
    out = subprocess.run(['nm', elf], capture_output=True, text=True, check=True).stdout
    for line in out.splitlines():
        p = line.split()
        if len(p) == 3 and p[2] == name:
            return int(p[0], 16)
    raise SystemExit('symbol %s not found' % name)


def pstr(s):
    b = s.encode('ascii')
    return bytes([len(b)]) + b


def build(a):
    d, off, size, addr, _ = section(a.elf, '.text')
    if off is None or addr != 0:
        raise SystemExit('.text must exist and be linked at 0')
    image = bytearray(d[off:off + size])
    ddb = symbol(a.elf, a.ddb_symbol)
    relocs = relocations(a.elf)

    npages = max(1, (len(image) + PAGE - 1) // PAGE)
    last = len(image) - (npages - 1) * PAGE if image else 0

    # fixup records per page: source type 7 (32-bit offset), target internal object 1.
    # A fixup whose dword crosses into the next page is listed for that page too, with a
    # negative source offset (as the LE format requires).
    recs = [bytearray() for _ in range(npages)]
    for r in relocs:
        target, = struct.unpack_from('<I', image, r)
        if target >= max(len(image), 1) + PAGE:
            raise SystemExit('relocation at %x points outside the object (%x)' % (r, target))
        for p in sorted({r // PAGE, (r + 3) // PAGE}):
            if p >= npages:
                continue
            src = r - p * PAGE
            if target > 0xFFFF:
                recs[p] += struct.pack('<BBhBI', 0x07, 0x10, src, 1, target)
            else:
                recs[p] += struct.pack('<BBhBH', 0x07, 0x00, src, 1, target)
        struct.pack_into('<I', image, r, target)   # the loader adds the object base

    # ---- tables, offsets relative to the LE header
    HDR = 0xC4
    objtab = struct.pack('<5I', max(size, 1), 0, OBJ_FLAGS, 1, npages) + b'LCOD'   # reserved: class name
    pagetab = b''.join(struct.pack('>I', (p + 1) << 8) for p in range(npages))
    resnames = pstr(a.module) + struct.pack('<H', 0) + b'\0'     # the DDB is in the non-resident table
    entry = struct.pack('<BBHBI', 1, 3, 1, 3, ddb) + b'\0'
    fixpage = bytearray()
    pos = 0
    for p in range(npages):
        fixpage += struct.pack('<I', pos)
        pos += len(recs[p])
    fixpage += struct.pack('<I', pos)
    fixrec = b''.join(recs)

    o = HDR
    objtab_off = o;   o += len(objtab)
    pagetab_off = o;  o += len(pagetab)
    resnames_off = o; o += len(resnames)
    entry_off = o;    o += len(entry)
    loader_end = o
    fixpage_off = o;  o += len(fixpage)
    fixrec_off = o;   o += len(fixrec)
    imp_off = o

    LE = 0x80
    data_off = (LE + o + 0x1FF) & ~0x1FF
    nonres = pstr(a.desc) + struct.pack('<H', 0) + pstr(a.ddb_symbol) + struct.pack('<H', 1) + b'\0'
    nonres_off = data_off + (npages - 1) * PAGE + last

    h = bytearray(HDR)
    h[0:2] = b'LE'
    struct.pack_into('<HH', h, 0x08, 2, 4)                  # 80386, Windows 386 (VxD)
    struct.pack_into('<I', h, 0x0C, a.version)
    struct.pack_into('<I', h, 0x10, MODULE_FLAGS)
    struct.pack_into('<I', h, 0x14, npages)
    struct.pack_into('<II', h, 0x28, PAGE, last)
    struct.pack_into('<II', h, 0x30, len(fixpage) + len(fixrec), 0)
    struct.pack_into('<II', h, 0x38, loader_end - HDR, 0)
    struct.pack_into('<IIII', h, 0x40, objtab_off, 1, pagetab_off, 0)
    struct.pack_into('<II', h, 0x50, 0, 0)                  # no resources
    struct.pack_into('<II', h, 0x58, resnames_off, entry_off)
    struct.pack_into('<II', h, 0x60, 0, 0)
    struct.pack_into('<II', h, 0x68, fixpage_off, fixrec_off)
    struct.pack_into('<II', h, 0x70, imp_off, 0)
    struct.pack_into('<II', h, 0x78, imp_off, 0)
    struct.pack_into('<II', h, 0x80, data_off, npages)      # data pages (file offset), preload
    struct.pack_into('<II', h, 0x88, nonres_off, len(nonres))
    struct.pack_into('<HH', h, 0xC0, a.device_id, 0x0400)   # VxD device ID, DDK version 4.0

    mz = bytearray(LE)
    struct.pack_into('<2sHHHHHHHHHHHHH', mz, 0, b'MZ', LE % 512, 1, 0, 4, 0, 0xFFFF, 0, 0xB8,
                     0, 0, 0, 0x40, 0)
    struct.pack_into('<I', mz, 0x3C, LE)

    out = bytearray(mz + h + objtab + pagetab + resnames + entry + fixpage + fixrec)
    assert len(out) == LE + imp_off
    out += bytes(data_off - len(out))
    out += image
    assert len(out) == nonres_off
    out += nonres
    open(a.out, 'wb').write(out)
    print('%s: %d bytes, %d page(s), %d fixups, DDB at %#x' % (a.out, len(out), npages, len(relocs), ddb))


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--elf', required=True)
    p.add_argument('--out', required=True)
    p.add_argument('--module', required=True, help='module name, e.g. ARTYVDD')
    p.add_argument('--ddb', dest='ddb_symbol', required=True, help='DDB symbol, e.g. ARTYVDD_DDB')
    p.add_argument('--desc', required=True)
    p.add_argument('--version', type=lambda s: int(s, 0), default=0x400)
    p.add_argument('--device-id', type=lambda s: int(s, 0), default=0)
    build(p.parse_args())
