#!/bin/sh
# BIOSTEST.COM (DOS .COM, loads at 100h)
set -e
cd "$(dirname "$0")/../.."
mkdir -p build/biostest
as --32 -o build/biostest/biostest.o tools/biostest/biostest.S
ld -m elf_i386 -Ttext=0 --oformat binary -o build/biostest/full.bin build/biostest/biostest.o
tail -c +257 build/biostest/full.bin > build/biostest/BIOSTEST.COM      # (drop the 256 bytes below 100h)
ls -l build/biostest/BIOSTEST.COM
