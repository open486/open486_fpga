#!/bin/sh
# MEMBENCH.COM (DOS .COM, loads at 100h): tools/membench/gen.py -> build/membench/MEMBENCH.COM
set -e
cd "$(dirname "$0")/../.."
mkdir -p build/membench
python3 tools/membench/gen.py build/membench/membench.S
as --32 -o build/membench/membench.o build/membench/membench.S
ld -m elf_i386 -Ttext=0 --oformat binary -o build/membench/full.bin build/membench/membench.o
tail -c +257 build/membench/full.bin > build/membench/MEMBENCH.COM      # (drop the 256 bytes below 100h)
ls -l build/membench/MEMBENCH.COM
