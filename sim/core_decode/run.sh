#!/usr/bin/env bash
# cpu_decode unit test: instruction lengths against objdump - every opcode (opsweep.py) plus,
# if given, the instructions of generated lockstep programs (mkvec.sh PROGRAM-PREFIX...).
set -eu
cd "$(dirname "$0")"
python3 opsweep.py vectors.txt
[ $# -gt 0 ] && { ./mkvec.sh "$@"; }
iverilog -g2005 -o tb.vvp tb.v ../../hw/rtl/cpu/core/cpu_decode.v && vvp -n tb.vvp | tail -3
