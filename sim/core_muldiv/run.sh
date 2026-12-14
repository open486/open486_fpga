#!/usr/bin/env bash
# cpu_muldiv unit test against this x86 host (MUL/IMUL/DIV/IDIV, 8/16/32 bit, #DE predicted)
set -eu
cd "$(dirname "$0")"
gcc -m32 -O0 -o gen gen.c && ./gen > vectors.txt
iverilog -g2005 -o tb.vvp tb.v ../../hw/rtl/cpu/core/cpu_muldiv.v && vvp -n tb.vvp | tail -3
