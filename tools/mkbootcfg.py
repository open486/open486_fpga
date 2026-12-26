#!/usr/bin/env python3
"""Build the boot_config table (hw/rtl/port/boot_config.v): the device setup written before the CPU starts -
the CMOS image (rtc146818.v) and the hard disk's IDENTIFY data and geometry (ide_sd.v).

    mkbootcfg.py out.hex [--date 2026-11-13] [--hd CYL,HEADS,SPT [--hd-base SECTOR]] [--quick-boot]
                         [--hd-size-bitstream] [--cd-off] [--cd-disc NAME,SECTORS] [--boot-cd-first]
                         [--fd-disk NAME] [--boot-order 0-5]

Each line is one 64-bit entry {dev[7:0], 00, addr[15:0], data[31:0]}; dev FF ends it.
Devices: 2 = the RTC's CMOS (addresses 00h-7Fh), 3 = the hard disk.
--hd describes the disk image on the SD card (starting at SD sector --hd-base); without it the PC has no hard
disk. No floppy. (The PIT and RTC time bases come from the system clock in the RTL: no rate entries.)
The BIOS sets the disk's size from the SD card at POST (docs/SYS_BIOS.md "Hard disk size"); --hd gives the IDENTIFY
template (heads, sectors) and the size it keeps when the card's size is unknown or Setup says "Bitstream"
(--hd-size-bitstream: that setting in the CMOS settings block, for simulations). --cd-off / --cd-disc: Setup's CD-ROM
row in the settings block (the drive off; the disc to load: its name as the drive's disc table has it and its size in
2048-byte sectors, bios/sys/cd.S), for simulations. --boot-cd-first: Setup's boot order "CD-ROM, Hard disk" (CMOS 43h
bit 2, bios/sys/boot.S), for simulations. --fd-disk: the disk image Setup chose for floppy drive A: (its name in the
drive's table, bios/sys/floppy.S); --boot-order: CMOS 43h bits 4-2 (boot.S boot_orders).
"""
import argparse
import datetime

DEV_RTC = 2
DEV_HDD = 3


def bcd(v):
    return ((v // 10) << 4) | (v % 10)


def cd_crc(name):
    """CRC-16 (CCITT, FFFFh, MSB first) of a disc's 32-byte name (zero padded), as the BIOS keeps it in CMOS 47h."""
    b = name.encode('latin-1')[:32].ljust(32, b'\0')
    c = 0xFFFF
    for x in b:
        c ^= x << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return c


def cmos_image(date, fdd_type=0, hd=None, boot_floppy=False, quick=False, hd_bits=False, cd_off=False, cd_disc=None,
               cd_first=False, fd_disk=None, order=0):
    """128 bytes. hd = (cylinders, heads, spt) or None; cd_disc = (name, sectors) or None."""
    c = [0] * 128
    c[0x00] = 0x00                      # seconds
    c[0x02] = 0x00                      # minutes
    c[0x04] = 0x12                      # hours (24h BCD)
    c[0x06] = date.isoweekday() % 7 + 1  # day of week, Sunday = 1
    c[0x07] = bcd(date.day)
    c[0x08] = bcd(date.month)
    c[0x09] = bcd(date.year % 100)
    c[0x0A] = 0x26                      # reg A: 32.768 kHz, 1024 Hz periodic rate
    c[0x0B] = 0x02                      # reg B: 24 h, BCD
    c[0x0D] = 0x80                      # reg D: battery ok
    c[0x10] = fdd_type << 4             # floppy A type (0 none, 4 = 1.44M)
    c[0x12] = 0xF0 if hd else 0x00      # hard disk 0 type: F = extended (0x19)
    c[0x14] = 0x0F if fdd_type else 0x0E  # equipment: VGA, x87 coprocessor, (floppy present)
    c[0x15], c[0x16] = 0x80, 0x02       # base memory 640 KB
    c[0x17], c[0x18] = 0x00, 0xFC       # memory above 1 MB in KB (capped at 63 MB)
    if hd:
        cyl, heads, spt = hd
        c[0x19] = 0x2F                  # extended type 47 (user defined)
        c[0x1B], c[0x1C] = cyl & 0xFF, (cyl >> 8) & 0xFF
        c[0x1D] = heads
        c[0x1E], c[0x1F] = 0xFF, 0xFF   # write precompensation: none
        c[0x20] = 0xC8                  # control byte (heads > 8)
        c[0x21], c[0x22] = cyl & 0xFF, (cyl >> 8) & 0xFF
        c[0x23] = spt
    c[0x2D] = 0x20 if boot_floppy else 0x00
    s = sum(c[0x10:0x2E]) & 0xFFFF
    c[0x2E], c[0x2F] = s >> 8, s & 0xFF
    c[0x30], c[0x31] = 0x00, 0xFC       # memory above 1 MB (copy)
    c[0x32] = bcd(date.year // 100)     # century
    c[0x34], c[0x35] = 0x00, 0x07       # memory above 16 MB in 64 KB: 112 MB -> 128 MB total
    c[0x37] = bcd(date.year // 100)     # PS/2 century
    if hd:
        cyl, heads, spt = hd
        none = cyl <= 1024 and heads <= 16 and spt <= 63
        large = not none and cyl * heads <= 131072
        c[0x39] = 0 if none else (1 if large else 2)  # ATA translation
    if quick or hd_bits or cd_off or cd_disc or cd_first or fd_disk or order:   # BIOS settings block (bios/sys/settings.S): quick boot
        c[0x40], c[0x41] = 0x56, 0x01   # (0.5 s logo), hard disk size: Bitstream, the CD-ROM drive off, its disc,
        c[0x42] = 0x02 if quick else 0x00                       # the boot order
        c[0x43] = (0x01 if hd_bits else 0x00) | (0x02 if cd_off else 0x00) | (0x04 if cd_first else 0x00) | order << 2
        if fd_disk:
            crc = cd_crc(fd_disk)
            c[0x44], c[0x45], c[0x4D] = crc & 0xFF, crc >> 8, 0x01
        if cd_disc:
            crc = cd_crc(cd_disc[0])
            c[0x46] = 0x01
            c[0x47], c[0x48] = crc & 0xFF, crc >> 8
            for i in range(4):
                c[0x49 + i] = (cd_disc[1] >> (8 * i)) & 0xFF
        t = sum(c[0x40:0x4E]) & 0xFFFF
        c[0x4E], c[0x4F] = t >> 8, t & 0xFF
    return c


def identify_words(cyl, heads, spt):
    """The 256-word ATA IDENTIFY DEVICE block the hdd returns (from main.cpp)."""
    total = cyl * heads * spt
    c16 = min(cyl, 16383)

    def text(sz, n):                    # ATA strings: two chars per word, first char high
        sz = sz.ljust(2 * n)
        return [(ord(sz[2 * i]) << 8) | ord(sz[2 * i + 1]) for i in range(n)]

    w = [0] * 256
    w[0] = 0x0040
    w[1], w[3], w[4], w[5], w[6] = c16, heads, (512 * spt) & 0xFFFF, 512, spt
    w[10:20] = text("AOHD00000", 10)    # serial number
    w[20], w[21], w[22] = 3, 512, 4
    w[27:47] = text("AO Harddrive", 20)  # model
    w[47], w[48], w[49] = 16, 1, 1 << 9  # max multiple, dword I/O, LBA
    w[51], w[52], w[53] = 0x0200, 0x0200, 0x0007
    w[54], w[55], w[56] = c16, heads, spt
    w[57], w[58] = total & 0xFFFF, total >> 16
    w[60], w[61] = total & 0xFFFF, total >> 16
    w[65:69] = [120] * 4
    w[80] = 0x007E
    w[82], w[83], w[84] = 1 << 14, (1 << 14) | (1 << 13) | (1 << 12) | (1 << 10), 1 << 14
    w[85], w[86], w[87] = 1 << 14, (1 << 14) | (1 << 13) | (1 << 12) | (1 << 10), 1 << 14
    w[93] = 1 | (1 << 14) | 0x2000
    w[100], w[101] = total & 0xFFFF, total >> 16
    return w


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("output")
    ap.add_argument("--date", type=datetime.date.fromisoformat, default=datetime.date.today())
    ap.add_argument("--hd", help="hard disk geometry CYL,HEADS,SPT (heads <= 16, spt <= 255)")
    ap.add_argument("--hd-base", type=int, default=0, help="first SD sector of the disk image")
    ap.add_argument("--quick-boot", action="store_true", help="BIOS quick boot set in CMOS (simulations: skips the 5 s logo)")
    ap.add_argument("--hd-size-bitstream", action="store_true",
                    help="BIOS Setup 'Hard disk size: Bitstream' set in CMOS (simulations)")
    ap.add_argument("--cd-off", action="store_true", help="BIOS Setup 'CD-ROM: Off' set in CMOS (simulations)")
    ap.add_argument("--cd-disc", help="BIOS Setup's CD-ROM disc NAME,SECTORS set in CMOS (simulations)")
    ap.add_argument("--boot-cd-first", action="store_true",
                    help="BIOS Setup's boot order 'CD-ROM, Hard disk' set in CMOS (simulations)")
    ap.add_argument("--fd-disk", help="BIOS Setup's floppy disk NAME set in CMOS (simulations)")
    ap.add_argument("--boot-order", type=int, default=0, choices=range(6), help="BIOS Setup's boot order (simulations)")
    a = ap.parse_args(argv)
    cd_disc = None
    if a.cd_disc:
        n, z = a.cd_disc.rsplit(",", 1)
        cd_disc = (n, int(z))

    hd = None
    if a.hd:
        hd = tuple(int(v) for v in a.hd.split(","))
        cyl, heads, spt = hd
        if not (1 <= heads <= 16 and 1 <= spt <= 255 and 1 <= cyl <= 65535):
            ap.error("--hd out of range")

    entries = []
    for i, v in enumerate(cmos_image(a.date, hd=hd, quick=a.quick_boot, hd_bits=a.hd_size_bitstream,
                                         cd_off=a.cd_off, cd_disc=cd_disc, cd_first=a.boot_cd_first,
                                         fd_disk=a.fd_disk, order=a.boot_order)):
        entries.append((DEV_RTC, i, v))
    if hd:
        cyl, heads, spt = hd
        w = identify_words(cyl, heads, spt)
        for i in range(128):                        # identify FIFO, two words per write
            entries.append((DEV_HDD, 0, (w[2 * i + 1] << 16) | w[2 * i]))
        entries += [
            (DEV_HDD, 1, cyl),
            (DEV_HDD, 2, heads),
            (DEV_HDD, 3, spt),
            (DEV_HDD, 4, spt * heads),
            (DEV_HDD, 5, cyl * heads * spt),
            (DEV_HDD, 6, a.hd_base),
        ]

    with open(a.output, "w") as f:
        for dev, addr, data in entries:
            f.write("%02x00%04x%08x\n" % (dev, addr, data & 0xFFFFFFFF))
        f.write("ff" + "0" * 14 + "\n")


if __name__ == "__main__":
    main()
