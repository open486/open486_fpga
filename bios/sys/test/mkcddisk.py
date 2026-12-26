#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""The CD-ROM drive tests (bios/sys/test/cdtest.S, sim/sysbios TEST=cdtest CARD=<card>): for one card, the card image
(sparse: sector 0 = the program with the card's partition table, sectors 1-16 its stage 2, 17-41 what it expects, and
a FAT32 partition with *.ISO files), the boot_config table (Setup's CD-ROM settings in CMOS) and the card model's
plusargs (printed).

    mkcddisk.py cdtest.bin OUT_DIR CARD [--quick-boot]   -> OUT_DIR/disktest.img, OUT_DIR/cfg.hex

The FAT32 volume is laid out here cluster by cluster (chains out of order, directories over several clusters, long
names), and what the BIOS must give the drive is worked out from the rule (docs/SYS_BIOS.md "CD-ROM drive"), not by
a copy of the BIOS's code: the discs sorted by name (case ignored), the first CD_DISCS of them; each image's runs of
consecutive clusters as extents; the extents given out in name order, a disc whose extents do not fit in what is
left (or that has more than 4095) marked too fragmented; the disc table (name, extents, size, lead-out); the disc
loaded (Setup's name CRC and size); the EBDA's counts.

Expected data (sector 17): 'CDEX', the status port's value and mask, table dwords, extent dwords, the loaded disc's
sectors and tag, then E_CD_STAT, N, CUR, BAD, TOT (word), FL. Sectors 18-25: the disc table (32 x 32 dwords: the
name's 64 bytes, then { flags, extents, first }, size, lead-out); 26-41: the extents (1024 x { image block, card
block }). A card's 'post': the POST line the console must show (sim/sysbios's cdtests check it: OUT_DIR/cd_post.txt). Every 512-byte block of an image starts with 'CDT', the
image's tag, and the block's number in the image (cdtest reads the loaded disc through the drive and checks them).

The CD boot tests (bios/sys/test/boottest.S, sim/sysbios TEST=boottest CARD=<card>) use the same cards with the BOOT_CARDS
below: the CDROMS partition holds a test disc made by mkiso.py (its clusters in two runs, out of order) and a second,
plain disc; sector 17 holds what boottest expects ('CDBT': the boot - FFh the hard disk, else the El Torito media -, the
drive, the emulated geometry, the disc's size, the image's sector, load segment, count, the data file); the bitstream
gets the boot order (--boot-cd-first) and the F11 cards a file of typed keys (+keys, needs DEFINES=UART_KBD).
"""
import argparse, datetime, importlib.util, os, shutil, struct

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..')
spec = importlib.util.spec_from_file_location('mkbootcfg', os.path.join(ROOT, 'tools', 'mkbootcfg.py'))
mkbootcfg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mkbootcfg)
spec = importlib.util.spec_from_file_location('mkiso', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mkiso.py'))
mkiso = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mkiso)
spec = importlib.util.spec_from_file_location('discimg', os.path.join(ROOT, 'tools', 'discimg.py'))
discimg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(discimg)

CD_DISCS = 32                   # the simulation's bitstream (pc_soc's default)
XN = 32 * CD_DISCS              # extents
P = 1500000                     # the FAT32 partition's first sector
BLOCKS = 2097152                # 1 GB card
HD = (4, 16, 63)


def rng(a, n):
    return list(range(a, a + n))


def iso(name, short, size, clusters, nt=0, lfn=True):
    return dict(lfn=name if lfn else None, short=short, size=size, clusters=clusters, nt=nt, attr=0x20)


def cue(name, short, text, clusters, bad=None):
    """A cue sheet (bad: the line the BIOS refuses it at, 0 no line; tools/discimg.py must refuse it too)."""
    data = text.encode('utf-8') if isinstance(text, str) else text
    return dict(lfn=name, short=short, size=len(data), clusters=clusters, nt=0, attr=0x20, data=data, bad=bad)


def binf(name, short, data, clusters):
    """A cue sheet's .bin file."""
    return dict(lfn=name, short=short, size=len(data), clusters=clusters, nt=0, attr=0x20, data=data)


def raw_data(tag, sectors, mode=1, first=0):
    """Raw 2352-byte data sectors whose 2048 data bytes (at 16, MODE2 form 1: 24) are four tagged 512-byte blocks
    (cdtest's 'CDT', tag, block), numbered from sector `first`."""
    out = bytearray()
    for k in range(first, first + sectors):
        d = b''.join((b'CDT' + bytes((tag,)) + struct.pack('<I', 4 * k + j)).ljust(512, bytes((j + 1,))) for j in range(4))
        head = bytes([0] + [0xFF] * 10 + [0, 0, 2, 0, mode]) + (bytes((0, 0, 8, 0)) * 2 if mode == 2 else b'')
        out += (head + d).ljust(2352, b'\xEC')
    return bytes(out)


def audio_data(sectors, seed):
    return bytes((seed * 7 + k * 13) & 0xFF for k in range(2352 * sectors))


def names_card():
    """40 long-named images (more than the drive holds), in a scrambled directory order."""
    files = []
    words = ['Quake', 'doom', 'Myst', 'zork', 'Elite', 'tomb raider', 'X-Wing', 'abc', 'Abc 2', 'Omega']
    order = [(i * 17) % 40 for i in range(40)]
    for k, i in enumerate(order):
        n = '%s %02d - the long title of disc number %d.iso' % (words[i % 10], i, i)
        if i == 7:
            n = 'Omega Ω disc.ISO'        # a character outside Latin-1: '?'
        if i == 9:
            n = 'short.iso'
        files.append(iso(n, 'DISC%04dISO' % i, 2048 * (1 + i % 3), rng(100 + 8 * i, 1 + i % 3)))
    files.append(dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08))   # the volume label
    return files


# names over 32 characters (task #62): 33, 55, 64 and 80 characters (the last cut at 64, flagged), the four sharing
# their first 32 characters (sorted by what follows; the remembered disc's identity - the CRC of the first 32 - is the
# same for all four, so their sizes tell them apart), in a scrambled directory order; Setup chose the 80-character
# one: the POST line shows what fits of it and "..."
LP = 'Microsoft Windows 2000 Professional SP4 '                         # (40 characters)
LONG = {33: LP[:32] + 'Z', 55: LP + 'OEM [X05-07175]', 64: LP + 'Retail Edition, 64 chars', 80: LP + 'Enterprise Edition - the name runs to 80'}
assert all(len(v) == k for k, v in LONG.items()), [len(v) for v in LONG.values()]


def long_card():
    return [dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
            iso(LONG[64] + '.iso', 'MICROS~1ISO', 4 * 2048, rng(300, 2)),
            iso(LONG[33] + '.iso', 'MICROS~2ISO', 3 * 2048, rng(310, 2)),
            iso('Alpha.iso', 'ALPHA   ISO', 2048, rng(320, 1)),
            iso(LONG[80] + '.ISO', 'MICROS~3ISO', 6 * 2048, rng(330, 3)),
            iso(LONG[55] + '.iso', 'MICROS~4ISO', 5 * 2048, rng(340, 3))]


def cue_card():
    """BIN / CUE discs (docs/CDROM_AUDIO.md section 6). Game: Redump style (a .bin per track, a byte order mark, CR LF,
    REM / CATALOG / TITLE, INDEX 00 pregaps in the files, FLAGS DCP PRE), its data track's .bin in two runs, Setup's
    choice (cdtest reads its raw sectors through the drive); Mixed: one .bin (a UTF-8 name, unquoted, in another case:
    "MIXÉ.BIN" for Mixé.bin), PREGAP, POSTGAP, short numbers, its clusters out of order; Audio only: no data track, its
    .bin with an 8.3 name only; three refused: an unknown line, a missing file, a second session."""
    files = [dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
             iso('Alpha.iso', 'ALPHA   ISO', 6 * 2048, rng(100, 3))]
    game = len(files) + 3                       # Game.cue's tag (its index in files)
    files += [binf('Game (Track 1).bin', 'GAME(T~1BIN', raw_data(game, 24), rng(200, 8) + rng(400, 6)),
              binf('Game (Track 2).bin', 'GAME(T~2BIN', audio_data(100, 2), rng(500, 58)),
              binf('Game (Track 3).bin', 'GAME(T~3BIN', audio_data(40, 3), rng(600, 23))]
    files.append(cue('Game.cue', 'GAME    CUE', '\ufeffREM GENRE Game\r\nCATALOG 0000000000000\r\n'
                     'FILE "Game (Track 1).bin" BINARY\r\n  TRACK 01 MODE1/2352\r\n    INDEX 01 00:00:00\r\n'
                     'FILE "Game (Track 2).bin" BINARY\r\n  TRACK 02 AUDIO\r\n    TITLE "Song"\r\n'
                     '    INDEX 00 00:00:00\r\n    INDEX 01 00:00:30\r\n'
                     'FILE "Game (Track 3).bin" BINARY\r\n  TRACK 03 AUDIO\r\n    FLAGS DCP PRE\r\n'
                     '    INDEX 00 00:00:00\r\n    INDEX 01 00:00:10\r\n', rng(700, 1)))
    assert files[game]['short'] == 'GAME    CUE'
    mixed = len(files) + 1
    files.append(binf('Mixé.bin', 'MIXE~1  BIN', raw_data(mixed, 10) + audio_data(50, 4),
                      rng(1000, 10) + rng(900, 15) + rng(1100, 10)))
    files.append(cue('Mixed.cue', 'MIXED   CUE', 'FILE MIXÉ.BIN BINARY\nTRACK 1 MODE1/2352\nINDEX 1 0:0:0\n'
                     'TRACK 2 AUDIO\n\tPREGAP 00:02:00\nINDEX 01 00:00:10\nTRACK 3 AUDIO\nINDEX 00 00:00:40\n'
                     'INDEX 01 00:00:45\nPOSTGAP 00:01:00\n', rng(710, 1)))
    assert files[mixed]['short'] == 'MIXED   CUE'
    files.append(binf(None, 'AUD     BIN', audio_data(30, 5), rng(1200, 18)))
    files.append(cue('Audio only.cue', 'AUDIOO~1CUE', 'FILE "aud.bin" BINARY\nTRACK 01 AUDIO\nINDEX 01 00:00:00\n',
                     rng(720, 1)))
    files.append(cue('Bad line.cue', 'BADLIN~1CUE', 'FILE "aud.bin" BINARY\nTRACK 01 AUDIO\nWHATEVER x\n'
                     'INDEX 01 00:00:00\n', rng(730, 1), bad=3))
    files.append(cue('Missing.cue', 'MISSING CUE', 'REM x\nFILE "nothere.bin" BINARY\nTRACK 01 AUDIO\n'
                     'INDEX 01 00:00:00\n', rng(740, 1), bad=2))
    files.append(cue('Two sessions.cue', 'TWOSES~1CUE', 'REM SESSION 01\nFILE "aud.bin" BINARY\nTRACK 01 AUDIO\n'
                     'INDEX 01 00:00:00\nREM SESSION 02\n', rng(750, 1), bad=5))
    return files


CARDS = {
    # 1 KB clusters, four FAT chunks: one image whose chain jumps between chunks (forward and back) and whose first
    # run ends inside a 2048-byte sector, one run across a chunk boundary; a short name only, a lower-case 8.3 name,
    # files that do not count (not .ISO, a directory, deleted, under 2048 bytes); the root directory in 2 clusters
    'frag': dict(spc=2, fat=256, root=[2, 20000], load='alpha', files=[
        dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
        iso('Zeta Disc.iso', 'ZETADI~1ISO', 4096, rng(12000, 4)),
        iso('alpha.iso', 'ALPHA   ISO', 24 * 1024,
            rng(100, 5) + rng(9000, 3) + [30000] + rng(200, 7) + rng(8190, 8)),
        iso(None, 'README  TXT', 3000, rng(500, 3), lfn=False),
        dict(lfn=None, short='DIR     ISO', size=0, clusters=[600], nt=0, attr=0x10),
        dict(lfn=None, short='\xe5LD     ISO', size=4096, clusters=rng(700, 4), nt=0, attr=0x20),
        iso(None, 'TINY    ISO', 1000, [800], lfn=False),
        iso(None, 'MID     ISO', 5000, rng(400, 5), lfn=False),
        iso(None, 'LOWER   ISO', 2048, rng(450, 2), nt=0x08, lfn=False),
    ]),
    # 4 KB clusters: 40 images with long names; the drive keeps the first 32 by name; the root directory in 3
    # clusters out of order
    'names': dict(spc=8, fat=64, root=[2, 3, 7], load='Myst 02 - the long title of disc', files=names_card()),
    # 512-byte clusters: two images of 600 extents each (interleaved): the second does not fit in what is left
    # (too fragmented; Setup chose it: no disc loaded), a third one still does
    'toofrag': dict(spc=1, fat=64, root=[2], load='b', files=[
        iso(None, 'A       ISO', 600 * 512, list(range(100, 1300, 2)), nt=0x18, lfn=False),
        iso(None, 'B       ISO', 600 * 512, list(range(101, 1301, 2)), nt=0x18, lfn=False),
        iso(None, 'C       ISO', 5 * 512, rng(3000, 5), nt=0x18, lfn=False),
    ]),
    # no CDROMS partition (a FAT32 partition with another label): the drive on, no discs
    'nocd': dict(spc=8, fat=64, root=[2], label='DATA', files=[iso('x.iso', 'X       ISO', 2048, [10])]),
    # a hidden FAT32 partition (type 1Ch: Windows 98 / DOS give it no drive letter), found and walked as 0Ch
    'hidden': dict(spc=64, fat=64, root=[2], ptype=0x1C, load='y', files=[
        iso('x.iso', 'X       ISO', 2048, [10]), iso('y.iso', 'Y       ISO', 40 * 2048, rng(20, 2) + rng(12, 1))]),
    # "NO NAME" in the BPB (Windows' FAT32 format), the label CDROMS only in the root directory's volume label entry
    # (after a long-named file and a deleted entry)
    'rootlabel': dict(spc=64, fat=64, root=[2], label='NO NAME', load='y', files=[
        iso('A long name.iso', 'ALONGN~1ISO', 2048, [10]),
        dict(lfn=None, short='\xe5LD     ISO', size=4096, clusters=[], nt=0, attr=0x20),
        dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
        iso('y.iso', 'Y       ISO', 40 * 2048, rng(20, 3))]),
    # long names (above): Setup chose the 80-character one (its first 32 characters + its size)
    'longnames': dict(spc=8, fat=64, root=[2], load=LONG[80], files=long_card(),
                      post='CD-ROM: 5 discs, ' + LONG[80][:52] + '... loaded'),
    # BIN / CUE discs (above); without CD_AUDIO in the bitstream the .cue discs are grey
    'cue': dict(spc=8, fat=64, root=[2], load='Game', files=cue_card(),
                post=['CD-ROM: 7 discs, Game loaded, 3 bad cue', '  Bad line: bad cue sheet, line 3',
                      '  Missing: bad cue sheet, line 2', '  Two sessions: bad cue sheet, line 5'],
                post_nocda=['CD-ROM: 7 discs, no disc, 6 .cue: no CD audio']),
    # Setup: the drive off
    'cdoff': dict(spc=8, fat=64, root=[2], off=True, files=[iso('x.iso', 'X       ISO', 2048, [10])]),
}


# CD boot: the disc (mkiso.py kind; None: no disc chosen), the boot order, the keys typed at "DEL: Setup   F11: boot
# menu" (F11, then Down / Enter / Esc), and what boots: 'cd' (the disc's own kind) or 'hd'
F11 = ['0 00', '2000000 78', '200000 f0', '0 78']
KEY = {'down': ['6000000 e0', '0 72', '200000 e0', '0 f0', '0 72'], 'enter': ['6000000 5a', '200000 f0', '0 5a'],
       'esc': ['6000000 76', '200000 f0', '0 76']}
BOOT_CARDS = {
    'noemu':   dict(kind='noemu', cd_first=True, boots='cd'),       # no emulation: E0h
    'floppy':  dict(kind='fd144', cd_first=True, boots='cd'),       # 1.44 MB floppy emulation: 00h
    'fd288':   dict(kind='fd288', cd_first=True, boots='cd'),       # 2.88 MB
    'hdemu':   dict(kind='hd', cd_first=True, boots='cd'),          # hard disk emulation: 80h, the real disk 81h
    'nonboot': dict(kind='data', cd_first=True, boots='hd'),        # no boot record: the hard disk next
    'noentry': dict(kind='noentry', cd_first=True, boots='hd'),     # the initial entry not bootable
    'nodisc':  dict(kind='noemu', load=False, cd_first=True, boots='hd'),   # no disc in the drive
    'hdfirst': dict(kind='noemu', cd_first=False, boots='hd'),      # the boot order: the hard disk first
    'f11':     dict(kind='fd144', cd_first=False, keys=['down', 'enter'], boots='cd'),  # F11: the CD once
    'f11hd':   dict(kind='noemu', cd_first=True, keys=['down', 'enter'], boots='hd'),   # F11: the hard disk once
    'f11esc':  dict(kind='noemu', cd_first=False, keys=['down', 'esc'], boots='hd'),    # F11, Esc: the order
    # Setup: DEL, 7 x Down to "Boot order", '=' (CD-ROM first), F10 (saved, a board reset): then the CD boots
    'f11menu': dict(kind='noemu', cd_first=False, loadname='Another disc', boots='cd',
                    rawkeys=F11 + ['6000000 14', '0 11', '0 7e', '200000 f0', '0 7e', '0 f0', '0 11', '0 f0', '0 14'] +
                    KEY['down'] + KEY['enter'] + KEY['down'] + KEY['enter']),
    'setuporder': dict(kind='noemu', cd_first=False, boots='cd', reset=True,
                       rawkeys=['0 00', '2000000 e0', '0 71', '200000 e0', '0 f0', '0 71'] + KEY['down'] * 7 +
                       ['6000000 55', '200000 f0', '0 55', '6000000 09', '200000 f0', '0 09']),
}


# The disc menu (bios/sys/test/menutest.S, TEST=menutest): three discs, Setup chose "Alpha disc" (A); the keys open the
# menu (Ctrl+Alt+Scroll Lock) after menutest's prompt, go down to "Bravo disc" (B) and press Enter; then the program
# restarts the PC (+board_reset) and checks B is back. +nv_out keeps the flash for 'menucold': no settings block in
# CMOS (a power-off), +nv_in = that flash: B must be back too. 'f11menu' (a BOOT_CARDS entry, boottest.S): F11, then
# the menu changes the disc from a plain data disc to the boot test disc, then the boot menu boots the CD: the boot
# menu and INT 19h must follow the change.
HOTKEY = ['2000000 14', '0 11', '0 7e', '200000 f0', '0 7e', '0 f0', '0 11', '0 f0', '0 14']
# 'menuold' (task #62): the long names below, and a flash as a BIOS that kept 32-character names left it (a settings
# record, then a type 3 record for "Bravo ..." - the CRC of its first 32 characters, its size; byte 12 = 0); no CMOS
# settings block: the power-up must load Bravo.
MENU_CARDS = {
    'menu':     dict(mode=1, load='Alpha disc', keys=['0 00', '0 00'] + HOTKEY + KEY['down'] + KEY['enter'],
                     plus=' +board_reset +nv_out=%s'),
    'menucold': dict(mode=2, plus=' +nv_in=%s'),
    'menuold':  dict(mode=2, long=True, oldnv=True, plus=' +nv_in=%s'),
}
MENU_LONG = ['Alpha disc - a name longer than the 32 characters of old', 'Bravo disc - a name longer than the 32 characters of old',
             'Charlie disc - the third disc, its name over 32 characters as well']


# Floppy drive A: (bios/sys/test/fdtest.S, TEST=fdtest; docs/FLOPPY.md). 'load': the image Setup chose, 'boots': what the
# program must come from (0 the floppy, 0x80 the hard disk), 'order': CMOS 43h bits 4-2.
FD_GEO = {160: (40, 1, 8), 180: (40, 1, 9), 320: (40, 2, 8), 360: (40, 2, 9), 720: (80, 2, 9), 1200: (80, 2, 15),
          1440: (80, 2, 18), 1680: (80, 2, 21), 1722: (82, 2, 21), 2880: (80, 2, 36)}
RIGHT = ['6000000 e0', '0 74', '200000 e0', '0 f0', '0 74']
PLUS = ['6000000 55', '200000 f0', '0 55']
FD_CARDS = {
    'fd':       dict(load='Fragmented', cds=True, disks='all'),         # 1.44 MB in 5 pieces out of order; two unusable
    'fd360':    dict(load='Disk 360'), 'fd12': dict(load='Disk 1200'), 'fddmf': dict(load='Disk 1680'),
    'fd2880':   dict(load='Disk 2880'),
    'fdro':     dict(load='Protected'),                                 # a read-only file: write protected
    'fdcdoff':  dict(load='Disk 360', cds=True, off=True),              # the CD-ROM drive off
    'fdempty':  dict(load=None),                                        # images, none chosen: no disk
    'fdnone':   dict(load=None, disks=()),                              # no images: no drive
    'fdnopart': dict(load=None, disks=(), label='DATA'),                # no CDROMS partition
    'fdboot':   dict(load='Bootable', order=2, boots=0),
    'fdnoboot': dict(load='Disk 360', order=2, post='Not booting from the floppy: not a bootable disk'),
    'fdnodisk': dict(load=None, order=3, post='Not booting from the floppy: no disk'),
    'fdlast':   dict(load='Bootable', order=0),                         # the hard disk first
    'fdf11':    dict(load='Bootable', boots=0, keys=F11 + KEY['down'] + KEY['enter']),
    # Setup: DEL, Down to "Floppy A:", '=' (its first image that can be used: Bootable), Down, '=' twice (Floppy first), F10
    'fdsetup':  dict(load=None, boots=0, reset=True, want='Bootable',
                     keys=['0 00', '2000000 e0', '0 71', '200000 e0', '0 f0', '0 71'] + KEY['down'] * 6 + PLUS +
                     KEY['down'] + PLUS + PLUS + ['6000000 09', '200000 f0', '0 09']),
    # the menu after the boot: Right to the floppy list, Down to the next image; then a restart; then a power-off
    'fdmenu':   dict(load='Disk 1200', menu='Disk 1680', keys=['0 00', '0 00'] + HOTKEY + RIGHT + KEY['down'] + KEY['enter'],
                     plus=' +board_reset +nv_out=%s'),
    'fdmenucold': dict(load='Disk 1200', menu='Disk 1680', cold=True, plus=' +nv_in=%s'),
}


def fd_card(prog, m):
    """A CARDS entry for FD_CARDS entry m and the hard disk's sectors 17-25 ('FDEX', fdtest.S), worked out from the rules."""
    files = [dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08)]
    at = [100]

    def disk(name, kb, pieces=None, attr=0x20, boot=False, ext='IMG', size=None):
        size = size if size is not None else kb * 1024
        n = (size + 4095) // 4096
        if pieces is None:
            pieces = [(0, n)]
        cl = []
        for off, k in pieces:                   # (off: from the file's own area)
            cl += rng(at[0] + off, k)
        assert len(cl) == n and len(set(cl)) == n, name
        at[0] += max(o + k for o, k in pieces) + 3
        tag = 0x40 + len(files)
        data = bytearray()
        for j in range((size + 511) // 512):
            data += (b'FDT' + bytes((tag,)) + struct.pack('<I', j)).ljust(508, bytes((j * 7 + tag & 0xFF,))) + \
                struct.pack('<I', (tag << 24 | j) ^ 0x5A5A5A5A)
        if boot:
            data[:17 * 512] = prog.ljust(17 * 512, b'\0')
        files.append(dict(lfn='%s.%s' % (name, ext.lower()), short='FD%06d%s' % (len(files), ext), size=size, clusters=cl,
                          nt=0, attr=attr, data=bytes(data[:size]), fd=tag, boot=boot, fdname=name))
    sel = m.get('disks', 'some')
    if sel:
        disk('Disk 1680', 1680)
        disk('Protected', 720, attr=0x21, ext='IMA')
        disk('Disk 360', 360)
        disk('Bootable', 1440, boot=True, pieces=[(0, 2), (200, 300), (100, 58)])
        disk('Disk 1200', 1200)
    if sel == 'all':
        disk('Fragmented', 1440, pieces=[(300, 60), (0, 1), (100, 159), (3, 90), (400, 50)])
        disk('Eight pieces', 160, pieces=[(6 * i, 5) for i in range(8)])
        disk('Nine pieces', 160, pieces=[(6 * i, 5 if i < 7 else 2 + (i == 7)) for i in range(9)])
        disk('A hard disk', 0, size=10 * 1024 * 1024)
        disk('Odd size', 0, size=368640 + 100)
        for kb in (180, 320, 720, 1722):
            disk('Disk %d' % kb, kb)
        disk('A name longer than the sixty-four characters that the table keeps, for a floppy', 160)
    if m['load'] == 'Disk 2880':
        disk('Disk 2880', 2880)
    c = dict(spc=8, fat=64, root=[2, 3, 4], files=files, off=m.get('off', False), label=m.get('label', 'CDROMS'))
    if m.get('cds'):
        files += [dict(iso('One.iso', 'ONE     ISO', 4096, rng(7000, 1)), cd=1), iso('Two.iso', 'TWO     ISO', 2048, rng(7010, 1))]
        if not c['off']:
            c['load'] = 'Two'
    spc, data0 = 8, P + 32 + 2 * 64

    def ext_of(f):
        r = []
        for k, x in enumerate(f['clusters']):
            if r and r[-1][0] + r[-1][2] == x:
                r[-1][2] += 1
            else:
                r.append([x, k, 1])
        return [(k * spc, data0 + (x - 2) * spc) for x, k, n in r]
    imgs = sorted((f for f in files if 'fd' in f), key=lambda f: disc_name(f).upper()) if c['label'] == 'CDROMS' else []
    table = bytearray(32 * 128)
    bad = 0
    for i, f in enumerate(imgs):
        geo = [g for kb, g in FD_GEO.items() if kb * 1024 == f['size']]
        e = ext_of(f) if geo else []
        why = 0 if geo and len(e) <= 8 else (1 if geo else 4)
        cy, h, s = geo[0] if geo else (0, 0, 0)
        fl = (1 << 24 if why else len(e)) | (1 << 25 if disc_cut(f) else 0) | (1 << 26 if f['attr'] & 1 else 0)
        bad += why != 0
        table[128 * i:128 * i + 64] = disc_name(f)
        struct.pack_into('<IIHBB', table, 128 * i + 64, fl, f['size'] // 512, cy, h, s)
        for k, (ib, cb) in enumerate(e[:8]):
            struct.pack_into('<H', table, 128 * i + 76 + 2 * k, ib)
            struct.pack_into('<I', table, 128 * i + 92 + 4 * k, cb)
        struct.pack_into('<I', table, 128 * i + 124, why)
        f['ok'], f['geo'], f['ext'] = not why, (cy, h, s), e

    def find(name):
        for i, f in enumerate(imgs):
            if f['fdname'] == name:
                return i, f
        return 0xFF, None
    cur, f = find(m.get('want') or m['load'])
    assert f is None or f['ok']
    hdr = bytearray(512)
    hdr[0:4] = b'FDEX'
    fl = (1 if f and f['attr'] & 1 else 0) | (2 if m.get('menu') else 0) | (4 if m.get('cold') else 0) | \
        (8 if m.get('boots', 0x80) == 0 or m.get('order', 0) in (2, 3) else 0)
    struct.pack_into('<BBBBBBH', hdr, 4, m.get('boots', 0x80), 2 if imgs else 1, len(imgs), cur, bad, fl, len(imgs))
    cy, h, s = f['geo'] if f else (80, 2, 18)
    pc, ph, ps = (cy, h, s) if s >= 18 else (80, 2, 18)
    struct.pack_into('<BBBBBB', hdr, 12, f['fd'] if f else 0, 17 if f and f['boot'] else 0, 6 if s == 36 else 4, pc - 1, ps, ph - 1)
    if m.get('menu'):
        i2, f2 = find(m['menu'])
        assert i2 == cur + 1
        struct.pack_into('<BBH', hdr, 18, i2, f2['fd'], mkbootcfg.cd_crc(m['menu']))
    struct.pack_into('<HBBI', hdr, 24, cy, h, s, f['size'] // 512 if f else 0)
    w = []
    if f:
        n = f['size'] // 512
        w = [b - 2 for b, _ in f['ext'][1:]] + [4 * s * h - 3, n - 6]        # over the pieces' ends, a track's end, the disk's
        w = [x for x in w if x > 17]
    struct.pack_into('<%dH' % (len(w) + 1), hdr, 32, *w, 0xFFFF)
    return c, bytes(hdr) + bytes(table)


def nv_old_flash(path, name, size):
    """The settings flash (spi_flash_model +nv_in: 512 KB from F80000h) with a type 1 record (quick boot) and a type 3
    record for disc `name` as an older BIOS wrote it: the CRC of the name's first 32 bytes."""
    def crc(b):
        c = 0xFFFF
        for x in b:
            c ^= x << 8
            for _ in range(8):
                c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
        return c
    nv = bytearray(b'\xff' * 524288)
    r1 = bytearray(b'VS\x01\x02') + struct.pack('<H', 1) + bytes((0x26, 0x20, 0x12, 0x10, 0x12, 0x00, 0, 0))
    r3 = bytearray(b'VS\x03\x01') + struct.pack('<HHI', 2, mkbootcfg.cd_crc(name), size) + bytes(2)
    assert mkbootcfg.cd_crc(name) == crc(name.encode('latin-1')[:32].ljust(32, b'\0'))
    for k, rec in enumerate((r1, r3)):
        rec += struct.pack('<H', crc(rec))
        nv[0x10000 + 16 * k:0x10000 + 16 * k + 16] = rec
    with open(path, 'w') as o:
        o.write('\n'.join('%02x' % x for x in nv) + '\n')


def menu_card(m):
    nm = MENU_LONG if m.get('long') else ['Alpha disc', 'Bravo disc', 'Charlie disc']
    files = [dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
             iso(nm[2] + '.iso', 'CHARLI~1ISO', 6 * 2048, rng(300, 1)),
             iso(nm[1] + '.iso', 'BRAVOD~1ISO', 40 * 2048, rng(200, 2) + rng(100, 1)),
             iso(nm[0] + '.iso', 'ALPHAD~1ISO', 20 * 2048, rng(150, 2))]
    c = dict(spc=64, fat=64, root=[2], files=files)
    if m.get('load'):
        c['load'] = m['load']
    hdr = bytearray(512)
    hdr[0:4] = b'CDMN'
    hdr[4] = m['mode']
    hdr[5], hdr[6] = 0, 1                       # A, B by name
    struct.pack_into('<II', hdr, 8, 20, 40)
    hdr[16], hdr[17] = 3, 2                     # their tags (index in `files`)
    return c, bytes(hdr)


def boot_card(prog, b):
    """A CARDS entry for BOOT_CARDS entry b, and the expected 'CDBT' sector."""
    disc, exp = mkiso.build(prog, b['kind'])
    other, _ = mkiso.build(prog, 'data')
    n = (len(disc) + 32767) // 32768
    h = n // 2
    files = [dict(lfn=None, short='CDROMS     ', size=0, clusters=[], nt=0, attr=0x08),
             dict(iso('Another disc.iso', 'ANOTHE~1ISO', len(other), rng(3000, (len(other) + 32767) // 32768)),
                  data=other),
             dict(iso('Boot test.iso', 'BOOTTE~1ISO', len(disc), rng(1000, n - h) + rng(100, h)), data=disc)]
    c = dict(spc=64, fat=64, root=[2], files=files)
    if b.get('load', True):
        c['load'] = b.get('loadname', 'Boot test')
    hdr = bytearray(512)
    hdr[0:4] = b'CDBT'
    if b['boots'] == 'cd':
        m = exp['media']
        hdr[4] = m
        hdr[5] = {0: 0xE0, 4: 0x80}.get(m, 0)
        geom = (0, 0, 0)
        if m == 4:
            geom = mkiso.HD_GEOM
        elif m:
            geom = (80, 2, mkiso.FD_GEOM[b['kind']][1])
        struct.pack_into('<HBB', hdr, 6, *geom)
        struct.pack_into('<IHH', hdr, 16, exp['img_lba'], 0x07C0, exp['count'])
    else:
        hdr[4] = 0xFF
    struct.pack_into('<I', hdr, 12, exp['sectors'])
    struct.pack_into('<II', hdr, 24, exp['data_lba'], exp['data_n'])
    return c, bytes(hdr)


def chs(lba):
    c, r = divmod(lba, 255 * 63)
    if c > 1023:
        return bytes((254, 63 | 0xC0, 0xFF))
    h, s = divmod(r, 63)
    return bytes((h, (s + 1) | ((c >> 8) << 6), c & 0xFF))


def lfn_sum(short):
    s = 0
    for b in short.encode('latin-1'):
        s = (((s & 1) << 7) | (s >> 1)) + b & 0xFF
    return s


def lfn_entries(name, short):
    u = [ord(ch) for ch in name] + [0]
    while len(u) % 13:
        u.append(0xFFFF)
    parts = [u[i:i + 13] for i in range(0, len(u), 13)]
    ck = lfn_sum(short)
    out = []
    for n in range(len(parts), 0, -1):
        p = parts[n - 1]
        e = bytearray(32)
        e[0] = n | (0x40 if n == len(parts) else 0)
        e[11] = 0x0F
        e[13] = ck
        for k, off in enumerate((1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30)):
            struct.pack_into('<H', e, off, p[k])
        out.append(bytes(e))
    return out


def short_entry(f):
    e = bytearray(32)
    e[0:11] = f['short'].encode('latin-1')
    e[11] = f['attr']
    e[12] = f['nt']
    c = f['clusters'][0] if f['clusters'] else 0
    struct.pack_into('<HHI', e, 20, c >> 16, 0, 0)
    struct.pack_into('<H', e, 26, c & 0xFFFF)
    struct.pack_into('<I', e, 28, f['size'])
    return bytes(e)


def disc_name(f):
    """The name the drive's table must have (64 bytes)."""
    n = None
    if f['lfn']:
        n = ''.join(ch if ord(ch) < 256 else '?' for ch in f['lfn'])
        if n.lower().endswith('.' + f['short'][8:].lower()):
            n = n[:-4]
        n = n[:64]
    if not n:
        base = f['short'][:8]
        if base[0] == '\x05':
            base = '\xe5' + base[1:]
        base = base.rstrip(' ')
        if f['nt'] & 0x08:
            base = ''.join(ch.lower() if 'A' <= ch <= 'Z' else ch for ch in base)
        n = base
    return n.encode('latin-1')[:64].ljust(64, b'\0')


def disc_cut(f):
    """The file's long name (less ".iso") is longer than the 64 characters kept."""
    if not f['lfn']:
        return False
    n = f['lfn'][:-4] if f['lfn'].lower().endswith('.' + f['short'][8:].lower()) else f['lfn']
    return len(n) > 64


def want_size(c, discs):
    """The size Setup chose with c['load']: the file whose whole name (without .iso) is it, else the first disc (by
    name) whose name starts with it; 1 if none."""
    for d in discs:
        if d['f'].get('lfn') and d['f']['lfn'][:-4] == c['load']:
            return d['sec']
    for f in c['files']:
        if f.get('lfn') and f['lfn'][:-4] == c['load'] and f['short'][8:] == 'ISO':
            return f['size'] >> 11
    for d in discs:
        if d['name'].rstrip(b'\0').startswith(c['load'].encode()[:32]):
            return d['sec']
    return 1


def msf(sectors):
    m, r = divmod(sectors + 150, 4500)
    s, f = divmod(r, 75)
    return (min(m, 255) << 16) | (s << 8) | f


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('prog')
    ap.add_argument('out')
    ap.add_argument('card', choices=sorted(CARDS) + sorted(BOOT_CARDS) + sorted(MENU_CARDS) + sorted(FD_CARDS))
    ap.add_argument('--quick-boot', action='store_true')
    ap.add_argument('--cda', action='store_true', help='the bitstream has CD_AUDIO (the drive has tracks)')
    ap.add_argument('--fd', action='store_true', help='the bitstream has FLOPPY (status bit 25)')
    ap.add_argument('--skip-logo', action='store_true',
                    help='UART_KBD: a card without typed keys of its own skips the start screen with the space bar')
    a = ap.parse_args()
    prog = open(a.prog, 'rb').read()
    assert len(prog) <= 17 * 512 and prog[510:512] == b'\x55\xaa' and prog[446:510] == bytes(64)
    b = BOOT_CARDS.get(a.card)
    mc = MENU_CARDS.get(a.card)
    fc = FD_CARDS.get(a.card)
    if fc:
        c, bhdr = fd_card(prog, fc)
        b = dict(cd_first=False, keys=None, rawkeys=fc.get('keys'), reset=fc.get('reset'))
    elif mc:
        c, bhdr = menu_card(mc)
        b = dict(cd_first=False, keys=None, rawkeys=mc.get('keys'))
    elif b:
        c, bhdr = boot_card(prog, b)
    else:
        c = CARDS[a.card]
    spc, fatsz, root = c['spc'], c['fat'], c['root']
    shift = spc.bit_length() - 1
    fat0 = P + 32
    data = fat0 + 2 * fatsz
    nclus = fatsz * 128 - 2
    psize = data - P + nclus * spc
    maxc = nclus + 2
    clb = 512 * spc

    # ---- the volume
    fat = {0: 0x0FFFFFF8, 1: 0x0FFFFFFF}
    used = set()

    def chain(cl):
        for i, x in enumerate(cl):
            assert 2 <= x < maxc and x not in used, x
            used.add(x)
            fat[x] = cl[i + 1] if i + 1 < len(cl) else 0x0FFFFFFF
    chain(root)
    dirents = []
    for f in c['files']:
        if f['lfn']:
            dirents += lfn_entries(f['lfn'], f['short'])
        dirents.append(short_entry(f))
        if f['clusters'] and f['attr'] != 0x08:
            chain(f['clusters'])
    assert len(dirents) < len(root) * clb // 32
    img = os.path.join(a.out, 'disktest.img')
    with open(img, 'wb') as o:
        s0 = bytearray(prog[:512])
        e = bytes((0,)) + chs(P) + bytes((c.get('ptype', 0x0C),)) + chs(P + psize - 1) + struct.pack('<II', P, psize)
        s0[446:462] = e
        o.write(s0)
        o.write(prog[512:].ljust(16 * 512, b'\0'))
        bs = bytearray(512)
        bs[0:3] = b'\xEB\x58\x90'
        bs[3:11] = b'MSWIN4.1'
        struct.pack_into('<HBHBHHBHHHII', bs, 11, 512, spc, 32, 2, 0, 0, 0xF8, 0, 63, 255, P, psize)
        struct.pack_into('<IHHI', bs, 0x24, fatsz, 0, 0, root[0])
        bs[0x42] = 0x29
        bs[0x47:0x52] = c.get('label', 'CDROMS').ljust(11).encode()
        bs[0x52:0x5A] = b'FAT32   '
        bs[510:512] = b'\x55\xAA'
        o.seek(P * 512)
        o.write(bs)
        for k in (0, 1):
            for x, v in fat.items():
                o.seek((fat0 + k * fatsz) * 512 + 4 * x)
                o.write(struct.pack('<I', v))
        raw = b''.join(dirents)
        for i, x in enumerate(root):
            o.seek((data + (x - 2) * spc) * 512)
            o.write(raw[i * clb:(i + 1) * clb].ljust(clb, b'\0'))
        for t, f in enumerate(c['files']):
            if f['attr'] not in (0x20, 0x21) or not f['clusters']:
                continue
            nb = (f['size'] + 511) // 512
            for j in range(nb):
                x = f['clusters'][j // spc]
                o.seek((data + (x - 2) * spc + j % spc) * 512)
                if 'data' in f:
                    o.write(f['data'][512 * j:512 * j + 512])
                else:
                    o.write(b'CDT' + bytes((t,)) + struct.pack('<I', j))
        o.truncate(BLOCKS * 512)

    # ---- what the BIOS must give the drive
    label_ok = c.get('label', 'CDROMS') == 'CDROMS' or \
        any(f['attr'] == 0x08 and f['short'] == 'CDROMS     ' for f in c['files'][:16])   # (the root's first sector)
    cda = a.cda
    discs = []
    bins = []                           # the root's *.BIN files, as the BIOS keeps them (up to 320)
    if label_ok:
        for t, f in enumerate(c['files']):
            sh = f['short']
            if f['attr'] & 0x18 or sh[0] == '\xe5' or not f['clusters']:
                continue
            if sh[8:] == 'BIN':
                if len(bins) < 320:
                    bins.append(f)
                continue
            if sh[8:] not in ('ISO', 'CUE') or (sh[8:] == 'ISO' and f['size'] < 2048):
                continue
            discs.append(dict(name=disc_name(f), f=f, tag=t, kind=sh[8:]))
    tot = len(discs)
    discs.sort(key=lambda d: bytes(b - 32 if 97 <= b <= 122 else b for b in d['name']))     # (stable; 64 bytes)
    discs = discs[:CD_DISCS]

    def runs_of(f, base):
        cl = f['clusters'][:(f['size'] + clb - 1) // clb]
        r = []
        for k, x in enumerate(cl):
            if r and r[-1][0] + r[-1][2] == x:
                r[-1][2] += 1
            else:
                r.append([x, k, 1])
        return [(base + k * spc, data + (x - 2) * spc) for x, k, n in r]

    def cue_model(d):
        """A .cue disc by tools/discimg.py's rules: its files (each: its extents), tracks (the pool's dwords), sizes."""
        f = d['f']
        tmp = os.path.join(a.out, 'cue_model')
        shutil.rmtree(tmp, ignore_errors=True)
        os.makedirs(tmp)
        byname = {}
        for b in bins:
            n = b['lfn'] or (b['short'][:8].rstrip(' ') + '.BIN')
            byname[n] = b
            with open(os.path.join(tmp, n), 'wb') as o:
                o.truncate(b['size'])
        cp = os.path.join(tmp, 'disc.cue')
        open(cp, 'wb').write(f['data'])
        try:
            tracks = discimg.parse_cue(cp)
        except discimg.DiscError as e:
            assert f.get('bad') is not None, '%s: discimg refuses it (%s), the card expects it good' % (f['lfn'], e)
            return None
        assert f.get('bad') is None, '%s: discimg takes it, the card expects line %s refused' % (f['lfn'], f['bad'])
        files, base = [], 0
        for t in tracks:
            if not files or files[-1]['path'] != t.path:
                b = byname[os.path.basename(t.path)]
                files.append(dict(path=t.path, f=b, base=base))
                base += (b['size'] + 511) // 512
            t.base = files[-1]['base']
        modes = {'MODE1/2048': 0, 'MODE1/2352': 1, 'MODE2/2352': 2, 'AUDIO': 3}
        pool = []
        dend = None
        for t in tracks:
            ctl = (0 if t.audio else 4) | (1 if t.pre else 0) | (2 if t.dcp else 0)
            pool.append((ctl << 28 | modes[t.mode] << 26 | t.start, t.count, (t.base * 512 + t.fsector * t.ssize) // 16,
                         msf(t.start)))
            if not t.audio:
                dend = t.start + t.count
        lout = tracks[-1].start + tracks[-1].count + tracks[-1].postgap
        ext = sum((runs_of(x['f'], x['base']) for x in files), [])
        return dict(ext=ext, pool=pool, lout=lout, sec=dend if dend is not None else lout, img=base)

    table = bytearray(CD_DISCS * 128)
    ext = bytearray(XN * 8)
    pool = bytearray(16 * CD_DISCS * 16)
    nx = kn = bad = cuebad = 0
    for i, d in enumerate(discs):
        f = d['f']
        why = 0
        if d['kind'] == 'ISO':
            sec = f['size'] >> 11
            m = dict(ext=runs_of(f, 0), lout=sec, sec=sec, img=sec * 4,
                     pool=[(0x40000000, sec, 0, 0x000200)] if cda and sec < 0x80000 else [])
        elif not cda:
            m, why = None, 0x20000
        else:
            m = cue_model(d)
            if m is None:
                why = 0x10000 | f['bad']
        table[128 * i:128 * i + 64] = d['name']
        if m is None:
            d['ok'], d['sec'] = False, 0
            cuebad += 1
            w8, sec, lout = 0x01000000, 0, 0
        else:
            sec, lout = m['sec'], m['lout']
            d['sec'] = sec
            ok = 0 < len(m['ext']) <= 4095 and len(m['ext']) <= XN - nx and len(m['pool']) <= 16 * CD_DISCS - kn
            d['ok'] = ok
            if ok:
                w8 = (len(m['ext']) << 12) | nx
                for img_b, card_b in m['ext']:
                    struct.pack_into('<II', ext, 8 * nx, img_b, card_b)
                    nx += 1
                p0 = kn
                for k, e in enumerate(m['pool']):
                    struct.pack_into('<IIII', pool, 16 * kn, *e)
                    kn += 1
            else:
                w8 = 0x01000000
                bad += 1
        if disc_cut(f):
            w8 |= 0x02000000
        struct.pack_into('<III', table, 128 * i + 64, w8, sec, msf(lout))
        if d['ok'] and m['pool']:
            struct.pack_into('<III', table, 128 * i + 76, 1 << 19 | len(m['pool']) << 12 | p0, m['img'], m['lout'])
        struct.pack_into('<I', table, 128 * i + 88, why)
    on = not c.get('off')
    cur = 0xFF
    want = c.get('load')
    if on and want:                     # the first disc whose name's first 32 bytes and size are Setup's
        for i, d in enumerate(discs):
            if d['name'][:32] == want.encode()[:32].ljust(32, b'\0') and d['sec'] == want_size(c, discs):
                if d['ok']:
                    cur = i
                break
    stat = 1 if not on else (3 if label_ok else 2)
    # bit 27: the tables complete (step 3: the BIOS sets it after writing them, card or not, when the drive is on)
    status = 0x80000000 | (on << 30) | ((cur != 0xFF) << 29) | ((on or a.fd) << 27) | (a.fd << 25) | (cda << 26) | (cur << 16) | (10 << 8) | \
        CD_DISCS
    mask = 0xEEFFFFFF                    # (not: disc changed, loading)
    lsec = discs[cur]['sec'] if cur != 0xFF else 0
    ltag = discs[cur]['tag'] if cur != 0xFF else 0
    n = len(discs) if on and label_ok else 0
    if not (on and label_ok):
        tot = bad = cuebad = kn = 0
    small = on and label_ok and shift < 5
    hdr = bytearray(512)
    hdr[0:4] = b'CDEX'
    struct.pack_into('<IIIIII', hdr, 4, status, mask, CD_DISCS * 32 if on else 0, 2 * nx if on else 0, lsec, ltag)
    struct.pack_into('<BBBBHB', hdr, 28, stat, n, cur, bad, tot, 1 if small else 0)
    struct.pack_into('<HBB', hdr, 36, 4 * kn, cuebad, 2 if cda else 0)       # the pool's dwords, E_CD_CUE, E_CD_FL bit 1
    with open(img, 'r+b') as o:
        o.seek(17 * 512)
        if b:
            o.write(bhdr)
        else:
            o.write(hdr)
            o.write(table if on else bytes(len(table)))
            o.write(ext)
            o.write(pool)

    # ---- the bitstream: Setup's CD-ROM settings in CMOS
    args = [os.path.join(a.out, 'cfg.hex'), '--hd', '%d,%d,%d' % HD, '--date', '2026-12-10']
    if a.quick_boot and not (mc and mc['mode'] == 2) and not (fc and fc.get('cold')):     # (menucold: no settings block; quick boot from the flash)
        args.append('--quick-boot')
    if c.get('off'):
        args.append('--cd-off')
    if want:
        args += ['--cd-disc', '%s,%d' % (want[:32], want_size(c, discs))]
    if b and b['cd_first']:
        args.append('--boot-cd-first')
    if fc and fc['load'] and not fc.get('cold'):
        args += ['--fd-disk', fc['load']]
    if fc and fc.get('order'):
        args += ['--boot-order', str(fc['order'])]
    mkbootcfg.main(args)
    plus = '+sd_file=%s +sd_blocks=%d' % (img, BLOCKS)
    if b and (b.get('keys') or b.get('rawkeys')):
        kf = os.path.join(a.out, 'boot.keys')
        k = b.get('rawkeys') or F11 + sum((KEY[x] for x in b['keys']), [])
        open(kf, 'w').write('\n'.join(k) + '\n')
        plus += ' +keys=%s' % kf
    elif a.skip_logo:
        kf = os.path.join(a.out, 'boot.keys')
        open(kf, 'w').write('0 00\n100000 29\n200000 f0\n0 29\n')
        plus += ' +keys=%s' % kf
    if b and b.get('reset'):
        plus += ' +board_reset'
    if mc:
        nvf = os.path.join(a.out, 'menu_old_nv.hex' if mc.get('oldnv') else 'menu_nv.hex')
        if mc.get('oldnv'):
            nv_old_flash(nvf, MENU_LONG[1], 40)
        plus += mc['plus'] % nvf
    if fc and 'plus' in fc:
        plus += fc['plus'] % os.path.join(a.out, 'fdmenu_nv.hex')
    if fc and 'post' in fc:
        c['post'] = fc['post']
    post = c.get('post' if cda or 'post_nocda' not in c else 'post_nocda', [])
    with open(os.path.join(a.out, 'cd_post.txt'), 'w') as o:
        o.write(''.join(x + '\n' for x in ([post] if isinstance(post, str) else post)))
    print(plus)


if __name__ == '__main__':
    main()
