#!/usr/bin/env bash
# cpu_alu unit test against this x86 host: every operation / size with random operands and
# incoming flags run natively (gcc -m32), compared on result and the defined flags.
set -eu
cd "$(dirname "$0")"
python3 mkgen.py > /dev/null && gcc -m32 -O0 -o gen gen.c && ./gen > raw.txt && python3 mkvec.py
iverilog -g2005 -o tb.vvp tb.v ../../hw/rtl/cpu/core/cpu_alu.v && vvp -n tb.vvp | tail -3
