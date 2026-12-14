#!/bin/sh
# STACKTST.COM (DOS .COM, loads at 100h)
set -e
cd "$(dirname "$0")/../.."
mkdir -p build/stacktst
as --32 -o build/stacktst/stacktst.o tools/stacktst/stacktst.S
ld -m elf_i386 -Ttext=0 --oformat binary -o build/stacktst/full.bin build/stacktst/stacktst.o
tail -c +257 build/stacktst/full.bin > build/stacktst/STACKTST.COM      # (drop the 256 bytes below 100h)
ls -l build/stacktst/STACKTST.COM
