#!/usr/bin/env python3
"""Convert a flat binary to a $readmemh file of little-endian 32-bit words.

    bin2hex32.py input.bin output.hex                       # just the image
    bin2hex32.py input.bin output.hex --base 0x30000 --total 0x40000
        # full memory image of --total bytes with the binary placed at byte
        # offset --base and zeros elsewhere (for BRAM init without start/end
        # arguments to $readmemh, which not every tool honours)
    bin2hex32.py input.bin out --base 0x30000 --total 0x40000 --lanes
        # same, split into byte lanes: out_b0.hex .. out_b3.hex, one byte per line
"""
import argparse


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("output")
    ap.add_argument("--base", type=lambda s: int(s, 0), default=0)
    ap.add_argument("--total", type=lambda s: int(s, 0), default=None)
    ap.add_argument("--lanes", action="store_true", help="write 4 byte-lane files <output>_b{0..3}.hex")
    a = ap.parse_args()

    data = open(a.input, "rb").read()
    total = a.total if a.total is not None else a.base + len(data)
    if a.base % 4 or total % 4:
        ap.error("--base and --total must be multiples of 4")
    if a.base + len(data) > total:
        ap.error("image does not fit: base 0x%x + 0x%x bytes > total 0x%x" % (a.base, len(data), total))

    image = bytearray(total)
    image[a.base:a.base + len(data)] = data
    if a.total is None:
        image = image[a.base:]

    if a.lanes:
        for lane in range(4):
            with open("%s_b%d.hex" % (a.output, lane), "w") as f:
                for i in range(lane, len(image), 4):
                    f.write("%02x\n" % image[i])
        return

    with open(a.output, "w") as f:
        for i in range(0, len(image), 4):
            f.write("%08x\n" % int.from_bytes(image[i:i + 4], "little"))


if __name__ == "__main__":
    main()
