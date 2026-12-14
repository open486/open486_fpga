#!/usr/bin/env python3
"""Build the disk image for the boot-sector test as a $readmemh file for sd_card_model.

    mkdisk.py boot.bin out.hex

Sector 0 = boot.bin (512 bytes), sector 1 = bytes i ^ 0x5A (what boot.S checks),
sector 2 = zeros (boot.S writes it). The model reads everything else as zero.
"""
import sys

boot = open(sys.argv[1], "rb").read()
if len(boot) != 512 or boot[510:] != b"\x55\xaa":
    sys.exit("boot sector must be 512 bytes ending in 55 AA")
img = boot + bytes((i ^ 0x5A) & 0xFF for i in range(512)) + bytes(512)
with open(sys.argv[2], "w") as f:
    f.write("\n".join("%02x" % b for b in img) + "\n")
