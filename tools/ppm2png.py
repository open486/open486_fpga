#!/usr/bin/env python3
"""Convert a P3 (ASCII) PPM, as written by the testbench, to PNG."""
import sys
from PIL import Image


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: ppm2png.py in.ppm out.png")
    tok = open(sys.argv[1]).read().split()
    assert tok[0] == "P3", "not an ASCII PPM"
    w, h, maxv = int(tok[1]), int(tok[2]), int(tok[3])
    vals = list(map(int, tok[4:4 + w * h * 3]))
    img = Image.frombytes("RGB", (w, h), bytes(v * 255 // maxv for v in vals))
    img.save(sys.argv[2])
    print("wrote %s (%dx%d)" % (sys.argv[2], w, h))


if __name__ == "__main__":
    main()
