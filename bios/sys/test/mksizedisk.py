#!/usr/bin/env python3
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
"""The hard disk size tests (bios/sys/test/sizetest.S, sim/sysbios TEST=sizetest CARD=<card>): for one card, the
card image (sparse: sector 0 = the program with the card's partition table, sectors 1-16 its stage 2, 17-18 what it
expects, the partitions' boot sectors), the boot_config table (the bitstream's geometry, Setup's setting) and the
card model's plusargs (printed).

    mksizedisk.py sizetest.bin OUT_DIR CARD [--quick-boot]   -> OUT_DIR/disktest.img, OUT_DIR/cfg.hex (+ keys)

The expected sizes are worked out by hand from the rule (docs/SYS_BIOS.md "Hard disk size"), not by a second copy
of the BIOS's code: total sectors, INT 13h 08h cylinders / heads / sectors and the size port's top bits; IDENTIFY
and the CMOS bytes are what tools/mkbootcfg.py builds for that many cylinders (16 heads, 63 sectors).
"""
import argparse, datetime, importlib.util, os, struct

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..')
spec = importlib.util.spec_from_file_location('mkbootcfg', os.path.join(ROOT, 'tools', 'mkbootcfg.py'))
mkbootcfg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mkbootcfg)

T = 4 * 16 * 63         # the harness's bitstream disk (HD_test 4/16/63)
# name: bitstream geometry, card blocks, card options, partitions (type, start, sectors, FAT32 label or None),
#       Setup "Bitstream", expected (total, INT 13h 08h cylinders, heads), size port bits 31-29 (CSD read, v2, locked)
CARDS = {
    # 600 MB blank card (no partitions): the whole card in cylinders (1219 x 1008); 609/32/63 by the ladder
    'blank':     dict(hd=(4, 16, 63), blocks=1228800, opt='', parts=[], expect=(1228752, 609, 32), port=7),
    # an existing install (255-head end CHS, FAT32 "WIN98") on a card a little under 4 GB: the disk ends at the
    # partition's end up to a cylinder (7666 x 1008); the BIOS keeps 255 heads (the ladder would give 128)
    'win98':     dict(hd=(4, 16, 63), blocks=7744512, opt='', parts=[(0x0C, 63, 481 * 16065 - 63, 'WIN98')],
                      expect=(7727328, 481, 255), port=7),
    # the Win98 card on the board: 8322/16/63 in the bitstream, 522/255/63 by the BIOS, on an 8 GB card: the disk
    # ends at the partition's end (8320 x 1008), the BIOS geometry stays 522/255/63
    'osr25':     dict(hd=(8322, 16, 63), blocks=16777216, opt='',
                      parts=[(0x0C, 63, 522 * 16065 - 63, 'NO NAME')], expect=(8386560, 522, 255), port=7),
    # 1 GB card: FAT16 + CDROMS (FAT32) from sector 1,500,000: the disk ends where CDROMS starts (1488 x 1008)
    'cdroms':    dict(hd=(4, 16, 63), blocks=2097152, opt='',
                      parts=[(0x06, 63, 19 * 16065 - 63, None), (0x0C, 1500000, 2097152 - 1500000, 'CDROMS')],
                      expect=(1499904, 93, 255), port=7),
    # the card does not answer CMD9: the bitstream's size
    'nocsd':     dict(hd=(4, 16, 63), blocks=1228800, opt='+sd_nocsd', parts=[], expect=(T, 4, 16), port=3),
    # 200 GB blank card: the 32 GiB cap in cylinders (66576 x 1008); 1024/255/63
    'large':     dict(hd=(4, 16, 63), blocks=409600000, opt='', parts=[], expect=(67108608, 1024, 255), port=7),
    # 2 GB SDSC card (CSD version 1, READ_BL_LEN 10), blank: 4161 x 1008; 520/128/63
    'sdsc':      dict(hd=(4, 16, 63), blocks=4194304, opt='+sd_sdsc +sd_rbl=10', parts=[], expect=(4194288, 520, 128),
                      port=5),
    # Setup "Hard disk size: Bitstream" (CMOS 43h bit 0, set in the bitstream's CMOS): the bitstream's size
    'bitstream': dict(hd=(4, 16, 63), blocks=1228800, opt='', parts=[], bits=True, expect=(T, 4, 16), port=7),
    # the same set in Setup (typed keys: DEL, 4 x Down, '=', F10; the restart is a board reset); needs DEFINES=UART_KBD
    'setup':     dict(hd=(4, 16, 63), blocks=1228800, opt='', parts=[], keys=True, expect=(T, 4, 16), port=7),
    # Setup's date row (TEST=datetest, not sizetest): type the year 2030, Left back to it, + PgUp PgUp PgDn -, F10
    'setupdate': dict(hd=(4, 16, 63), blocks=1228800, opt='', parts=[], keys='date', expect=(T, 4, 16), port=7),
}


def chs(lba):
    """CHS bytes (head, sector | cyl high, cyl low) of an LBA at 255 heads / 63 sectors, 1023/254/63 above."""
    c, r = divmod(lba, 255 * 63)
    if c > 1023:
        return bytes((254, 63 | 0xC0, 0xFF))
    h, s = divmod(r, 63)
    return bytes((h, (s + 1) | ((c >> 8) << 6), c & 0xFF))


def fat32_bs(label):
    b = bytearray(512)
    b[0:3] = b'\xEB\x58\x90'
    b[3:11] = b'MSWIN4.1'
    struct.pack_into('<HBH', b, 11, 512, 8, 32)
    b[0x42] = 0x29
    b[0x47:0x52] = label.ljust(11).encode()
    b[0x52:0x5A] = b'FAT32   '
    b[510:512] = b'\x55\xAA'
    return bytes(b)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('prog')
    ap.add_argument('out')
    ap.add_argument('card', choices=sorted(CARDS))
    ap.add_argument('--quick-boot', action='store_true')
    a = ap.parse_args()
    c = CARDS[a.card]
    prog = open(a.prog, 'rb').read()
    assert len(prog) <= 5 * 512 and prog[510:512] == b'\x55\xaa' and prog[446:510] == bytes(64)
    img = os.path.join(a.out, 'disktest.img')
    total, lcyl, lheads = c['expect']
    cyl = total // 1008
    assert cyl * 1008 == total
    with open(img, 'wb') as f:
        s0 = bytearray(prog[:512])
        for i, (t, start, n, label) in enumerate(c['parts']):
            e = bytes((0,)) + chs(start) + bytes((t,)) + chs(start + n - 1) + struct.pack('<II', start, n)
            s0[446 + 16 * i:462 + 16 * i] = e
        f.write(s0)
        f.write(prog[512:].ljust(16 * 512, b'\0'))
        exp = bytearray(512)
        exp[0:4] = b'SZEX'
        struct.pack_into('<IHHHB', exp, 4, total, lcyl, lheads, 63, c['port'])
        cm = mkbootcfg.cmos_image(datetime.date(2026, 12, 10), hd=(min(cyl, 65535), 16, 63))
        exp[16:48] = bytes(cm[0x10:0x30])
        exp[48] = cm[0x39]
        f.write(exp)
        f.write(b''.join(struct.pack('<H', w) for w in mkbootcfg.identify_words(cyl, 16, 63)))
        for t, start, n, label in c['parts']:
            if label:
                f.seek(start * 512)
                f.write(fat32_bs(label))
    # the bitstream: its geometry, Setup's setting in CMOS
    args = [os.path.join(a.out, 'cfg.hex'), '--hd', '%d,%d,%d' % c['hd']]
    if a.quick_boot:
        args.append('--quick-boot')
    if c.get('bits'):
        args.append('--hd-size-bitstream')
    mkbootcfg.main(args)
    plus = '+sd_file=%s +sd_blocks=%d %s' % (img, c['blocks'], c['opt'])
    if c.get('keys'):
        kf = os.path.join(a.out, 'setup.keys')
        k = ['0 00', '2000000 e0', '0 71', '200000 e0', '0 f0', '0 71']          # DEL at "DEL: Setup   F11: boot menu"
        if c['keys'] == 'date':
            for b in ('1e', '45', '26', '45'):                                 # 2 0 3 0: the year (on to the month)
                k += ['6000000 ' + b, '200000 f0', '0 ' + b]
            k += ['6000000 e0', '0 6b', '200000 e0', '0 f0', '0 6b']          # Left: the year again
            k += ['6000000 55', '200000 f0', '0 55']                           # '=' (+): 2031
            for _ in range(2):                                                 # PgUp x 2: 2033
                k += ['6000000 e0', '0 7d', '200000 e0', '0 f0', '0 7d']
            k += ['6000000 e0', '0 7a', '200000 e0', '0 f0', '0 7a']          # PgDn: 2032
            k += ['6000000 4e', '200000 f0', '0 4e']                           # '-': 2031
        else:
            for _ in range(4):                                                 # Down x 4: Hard disk size
                k += ['6000000 e0', '0 72', '200000 e0', '0 f0', '0 72']
            k += ['6000000 55', '200000 f0', '0 55']                           # '=': change it
        k += ['6000000 09', '200000 f0', '0 09']                               # F10: save, restart
        open(kf, 'w').write('\n'.join(k) + '\n')
        plus += ' +keys=%s +board_reset' % kf
    print(plus)


if __name__ == '__main__':
    main()
