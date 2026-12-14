#!/usr/bin/env python3
"""Build a 16-bit Windows NE DLL (a Windows 9x display driver) from a GNU-as object.

  mkne.py --elf OBJ.elf --code CODE.bin --data DATA.bin --fixups FIX.bin --out FILE.DRV
          --module DISPLAY --desc "DISPLAY : 100, 96, 96 : ..." --entry DriverInit
          [--import KERNEL --import DIBENG ...] [--heap N] [--resources display]

Segments: 1 = data (the automatic data segment, DGROUP), 2 = code. Both are FIXED and
PRELOAD; the code segment is PURE.

Exports: every symbol EXP_<NAME>_<ORDINAL> in the code segment is exported by ordinal
(and listed by name in the non-resident name table). The entry point is --entry.

Fixups: the .fixup section holds 8-byte records written by the assembler macros
(see drivers/win95/src/ne.inc):
    word kind, word location, word a, word b
  kind 1  location (code) <- selector of the data segment          (SEGMENT, internal)
  kind 2  location (code) <- far address of import a, ordinal b    (FAR_ADDR, ordinal)
  kind 3  location (data) <- far address of code:b                 (FAR_ADDR, internal)
  kind 4  location (code) <- far address of code:b                 (FAR_ADDR, internal)
  kind 5  location (code) <- selector of the code segment          (SEGMENT, internal)
  kind 6  location (data) <- far address of import a, ordinal b    (FAR_ADDR, ordinal)
The assembler leaves the location's first word as 0xFFFF: an NE relocation that is not
additive treats it as a chain link, 0xFFFF ending the chain.
"""
import argparse, struct, subprocess

ALIGN = 4                                    # file alignment shift: 16-byte units


def symbols(elf):
    out = {}
    for line in subprocess.run(['nm', elf], capture_output=True, text=True, check=True).stdout.splitlines():
        parts = line.split()
        if len(parts) == 3:
            out[parts[2]] = (int(parts[0], 16), parts[1])
    return out


def pstr(s):
    b = s.encode('ascii')
    return bytes([len(b)]) + b


# ---------------------------------------------------------------- display resources
# Formats from the Windows 3.x DDK (display driver OEMBIN resources); standard values.
def rgb(r, g, b):
    return bytes([r, g, b, 0])


def res_config():
    """OEMBIN 1: machine-dependent sizes and the default system colours (CONFIG_BIN)."""
    sizes = struct.pack('<9h', 17, 17, 2, 2, 1, 1, 0, 1, 1)
    colours = [
        (192, 192, 192), (192, 192, 192), (0, 0, 128), (255, 255, 255),   # scrollbar desktop actcap inactcap
        (255, 255, 255), (255, 255, 255), (0, 0, 0), (0, 0, 0),           # menu window frame menutext
        (0, 0, 0), (255, 255, 255), (192, 192, 192), (192, 192, 192),     # wintext captext actbrd inactbrd
        (255, 255, 255), (0, 0, 128), (255, 255, 255), (192, 192, 192),   # appwksp hilite hilitetext btnface
        (128, 128, 128), (192, 192, 192), (0, 0, 0), (0, 0, 0)]           # btnshadow graytext btntext inactcaptext
    return sizes + b''.join(rgb(*c) for c in colours)


def res_colortab():
    """OEMBIN 2: the colour table for the colour picker (count + RGBQUADs)."""
    cols = [
        (0xFF, 0x80, 0x80), (0xFF, 0xFF, 0xE8), (0x80, 0xFF, 0x80), (0x00, 0xFF, 0x80),
        (0x80, 0xFF, 0xFF), (0x00, 0x80, 0xFF), (0xFF, 0x80, 0xC0), (0xFF, 0x80, 0xFF),
        (0xFF, 0x00, 0x00), (0xFF, 0xFF, 0x80), (0x80, 0xFF, 0x00), (0x00, 0xFF, 0x40),
        (0x00, 0xFF, 0xFF), (0x00, 0x80, 0xC0), (0x80, 0x80, 0xC0), (0xFF, 0x00, 0xFF),
        (0x80, 0x40, 0x40), (0xFF, 0xFF, 0x00), (0x00, 0xFF, 0x00), (0x00, 0x80, 0x80),
        (0x00, 0x40, 0x80), (0x80, 0x80, 0xFF), (0x80, 0x00, 0x40), (0xFF, 0x00, 0x80),
        (0x80, 0x00, 0x00), (0xFF, 0x80, 0x00), (0x00, 0x80, 0x00), (0x00, 0x80, 0x40),
        (0x00, 0x00, 0xFF), (0x00, 0x00, 0xA0), (0x80, 0x00, 0x80), (0x80, 0x00, 0xFF),
        (0x40, 0x00, 0x00), (0x80, 0x40, 0x00), (0x00, 0x40, 0x00), (0x00, 0x40, 0x40),
        (0x00, 0x00, 0x80), (0x00, 0x00, 0x40), (0x40, 0x00, 0x40), (0x40, 0x00, 0x80),
        (0x00, 0x00, 0x00), (0x80, 0x80, 0x00), (0x80, 0x80, 0x40), (0x80, 0x80, 0x80),
        (0x40, 0x80, 0x80), (0xC0, 0xC0, 0xC0), (0x82, 0x82, 0x82), (0xFF, 0xFF, 0xFF)]
    return struct.pack('<H', len(cols)) + b''.join(rgb(*c) for c in cols)


def logfont(height, width, charset, pitch, face):
    """LOGFONT with a variable-length face name (as stored in display driver resources)."""
    return struct.pack('<hhhhhBBBBBBBB', height, width, 0, 0, 0, 0, 0, 0, charset, 0, 2, 2, pitch) + \
        face.encode('ascii') + b'\0'


def res_fonts(oem_h, oem_w):
    """OEMBIN 3 / FONTS / 2003: the OEM fixed, ANSI fixed and ANSI variable fonts."""
    return logfont(oem_h, oem_w, 255, 1, 'Terminal') + logfont(12, 9, 0, 1, 'Courier') + \
        logfont(12, 9, 0, 2, 'Helv')


def display_resources():
    # (type, id, flags, data); a str type/id is a name
    return [('OEMBIN', 1, 0x1070, res_config()),
            ('OEMBIN', 2, 0x1030, res_colortab()),
            ('OEMBIN', 3, 0x1070, res_fonts(12, 8)),
            ('OEMBIN', 'FONTS', 0x1030, res_fonts(12, 8)),
            ('OEMBIN', 2003, 0x1070, res_fonts(10, 20))]


# ---------------------------------------------------------------- NE writer
def build(a):
    sym = symbols(a.elf)
    code = bytearray(open(a.code, 'rb').read())
    data = bytearray(open(a.data, 'rb').read())
    fix = open(a.fixups, 'rb').read()
    if not data:
        data = bytearray(2)                     # DGROUP must exist

    imports = a.imports
    relocs = {1: [], 2: []}                     # segment -> list of 8-byte records
    for i in range(0, len(fix), 8):
        kind, loc, x, y = struct.unpack_from('<HHHH', fix, i)
        if kind == 1:
            seg, rec = 2, struct.pack('<BBHBBH', 2, 0, loc, 1, 0, 0)
        elif kind == 2:
            seg, rec = 2, struct.pack('<BBHHH', 3, 1, loc, x, y)
        elif kind == 3:
            seg, rec = 1, struct.pack('<BBHBBH', 3, 0, loc, 2, 0, y)
        elif kind == 4:
            seg, rec = 2, struct.pack('<BBHBBH', 3, 0, loc, 2, 0, y)
        elif kind == 5:
            seg, rec = 2, struct.pack('<BBHBBH', 2, 0, loc, 2, 0, 0)
        elif kind == 6:
            seg, rec = 1, struct.pack('<BBHHH', 3, 1, loc, x, y)
        else:
            raise SystemExit('bad fixup kind %d' % kind)
        buf = data if seg == 1 else code
        if struct.unpack_from('<H', buf, loc)[0] != 0xFFFF:
            raise SystemExit('fixup at %d:%04x: placeholder is not 0xFFFF' % (seg, loc))
        relocs[seg].append(rec)

    # exports
    exports = []
    for name, (val, typ) in sym.items():
        if name.startswith('EXP_'):
            ename, _, ordn = name[4:].rpartition('_')
            exports.append((int(ordn), ename.upper(), val))
    exports.sort()
    entry_ip = sym[a.entry][0]

    # ---- tables (offsets relative to the NE header unless noted)
    segtab_len = 8 * 2
    restab = pstr(a.module) + struct.pack('<H', 0) + b'\0'
    imp_names = bytearray(b'\0')
    modref = b''
    for m in imports:
        modref += struct.pack('<H', len(imp_names)); imp_names += pstr(m)

    # entry table: one fixed bundle per run of consecutive ordinals in segment 2
    ent = bytearray(); ordn = 1; i = 0
    while i < len(exports):
        o = exports[i][0]
        while ordn < o:                         # gap
            n = min(255, o - ordn); ent += bytes([n, 0]); ordn += n
        run = [exports[i]]
        while i + len(run) < len(exports) and exports[i + len(run)][0] == o + len(run) and len(run) < 255:
            run.append(exports[i + len(run)])
        ent += bytes([len(run), 2])
        for _, _, off in run:
            ent += struct.pack('<BH', 0x03, off)  # exported, uses the shared data segment
        ordn = o + len(run); i += len(run)
    ent += b'\0'

    nonres = pstr(a.desc) + struct.pack('<H', 0)
    for o, n, _ in exports:
        nonres += pstr(n) + struct.pack('<H', o)
    nonres += b'\0'

    # resources
    res = display_resources() if a.resources == 'display' else []
    rsrc = bytearray(struct.pack('<H', ALIGN))
    names = bytearray()
    types = []
    for t, rid, fl, blob in res:
        if t not in types:
            types.append(t)
    # name strings are placed after the type blocks; compute their offsets later
    type_blocks_len = 2 + sum(8 + 12 * sum(1 for r in res if r[0] == t) for t in types) + 2
    name_off = {}
    def name_ref(s):
        if s not in name_off:
            name_off[s] = type_blocks_len + len(names)
            names.extend(pstr(s))
        return name_off[s]
    res_fix = []                                # (position in rsrc of the offset word, blob)
    for t in types:
        items = [r for r in res if r[0] == t]
        tid = name_ref(t) if isinstance(t, str) else 0x8000 | t
        rsrc += struct.pack('<HHI', tid, len(items), 0)
        for _, rid, fl, blob in items:
            iid = name_ref(rid) if isinstance(rid, str) else 0x8000 | rid
            res_fix.append((len(rsrc), blob))
            rsrc += struct.pack('<HHHHI', 0, (len(blob) + (1 << ALIGN) - 1) >> ALIGN, fl, iid, 0)
    rsrc += struct.pack('<H', 0)
    rsrc += names + b'\0'

    # ---- layout
    NE = 0x80
    off = NE + 0x40
    segtab_off = off;            off += segtab_len
    rsrc_off = off;              off += len(rsrc)
    restab_off = off;            off += len(restab)
    modref_off = off;            off += len(modref)
    imp_off = off;               off += len(imp_names)
    ent_off = off;               off += len(ent)
    nonres_off = off;            off += len(nonres)

    def align(o):
        return (o + (1 << ALIGN) - 1) & ~((1 << ALIGN) - 1)

    body = bytearray()
    pos = align(off)
    seg_entries = []
    for segno, buf, flags in ((1, data, 0x0C61), (2, code, 0x0D60)):
        start = pos
        chunk = bytes(buf)
        if relocs[segno]:
            chunk += struct.pack('<H', len(relocs[segno])) + b''.join(relocs[segno])
            flags |= 0x0100
        else:
            flags &= ~0x0100
        seg_entries.append(struct.pack('<HHHH', start >> ALIGN, len(buf) & 0xFFFF, flags, len(buf) & 0xFFFF))
        body += b'\0' * (start - (off + len(body))) + chunk
        pos = align(off + len(body))
    for p, blob in res_fix:
        body += b'\0' * (pos - (off + len(body)))
        struct.pack_into('<H', rsrc, p, pos >> ALIGN)
        body += blob
        pos = align(off + len(body))

    hdr = bytearray(0x40)
    hdr[0:2] = b'NE'
    hdr[2], hdr[3] = 5, 10                      # linker version
    struct.pack_into('<HH', hdr, 0x04, ent_off - NE, len(ent))
    struct.pack_into('<H', hdr, 0x0C, 0x8201)   # library, single data, Windows app type 2
    struct.pack_into('<HHH', hdr, 0x0E, 1, a.heap, 0)
    struct.pack_into('<I', hdr, 0x14, (2 << 16) | entry_ip)
    struct.pack_into('<I', hdr, 0x18, 0)
    struct.pack_into('<HHH', hdr, 0x1C, 2, len(imports), len(nonres))
    struct.pack_into('<HHHHH', hdr, 0x22, segtab_off - NE, rsrc_off - NE, restab_off - NE,
                     modref_off - NE, imp_off - NE)
    struct.pack_into('<I', hdr, 0x2C, nonres_off)
    struct.pack_into('<HH', hdr, 0x30, 0, ALIGN)
    hdr[0x36] = 2                               # Windows
    struct.pack_into('<H', hdr, 0x3E, a.winver)  # expected Windows version (3.10, or 4.0)

    mz = bytearray(NE)
    struct.pack_into('<2sHHHHHHHHHHHHH', mz, 0, b'MZ', NE % 512, 1, 0, 4, 0, 0xFFFF, 0, 0xB8, 0, 0, 0, 0x40, 0)
    stub = bytes([0x0E, 0x1F, 0xBA, 0x0E, 0x00, 0xB4, 0x09, 0xCD, 0x21, 0xB8, 0x01, 0x4C, 0xCD, 0x21]) + \
        b'This is a Windows driver.\r\n$'
    mz[0x40:0x40 + len(stub)] = stub
    struct.pack_into('<I', mz, 0x3C, NE)

    out = mz + hdr + b''.join(seg_entries) + rsrc + restab + modref + imp_names + ent + nonres
    assert len(out) == off, (len(out), off)
    out += body
    open(a.out, 'wb').write(out)
    print('%s: %d bytes, code %d, data %d, %d relocations, %d exports, %d resources' % (
        a.out, len(out), len(code), len(data), len(relocs[1]) + len(relocs[2]), len(exports), len(res)))


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--elf', required=True)
    p.add_argument('--code', required=True)
    p.add_argument('--data', required=True)
    p.add_argument('--fixups', required=True)
    p.add_argument('--out', required=True)
    p.add_argument('--module', default='DISPLAY')
    p.add_argument('--desc', required=True)
    p.add_argument('--entry', required=True)
    p.add_argument('--import', dest='imports', action='append', default=[])
    p.add_argument('--heap', type=int, default=1024)
    p.add_argument('--resources', default='')
    p.add_argument('--winver', type=lambda v: int(v, 0), default=0x030A)
    build(p.parse_args())
