#!/bin/bash
# Build tb_div with Verilator and run it on several seeds in parallel.
#   run.sh OUTDIR [JOBS] [N per seed] [first seed]      (SYNTH=1: the -DSYNTHESIS branch, CARRY4 chains)
set -eu
H=$(cd "$(dirname "$0")" && pwd)
OUT=$(mkdir -p "${1:?usage: run.sh OUTDIR [JOBS] [N] [SEED0]}" && cd "$1" && pwd)
J=${2:-4}; N=${3:-100000}; S0=${4:-1}
verilator --binary --timing -Wno-fatal -Wno-WIDTH -Wno-lint -O3 --x-assign fast --top-module tb_div \
    -Mdir "$OUT/obj" ${SYNTH:+-DSYNTHESIS "$H/prims_sim.v"} "$H/tb_div.v" "$H/../../hw/rtl/fpu3/fpu3n_div.v" > "$OUT/build.log" 2>&1
for ((s = S0; s < S0 + J; s++)); do
    "$OUT/obj/Vtb_div" +n=$N +seed=$s > "$OUT/seed$s.log" 2>&1 &
done
wait
tot=0; fail=0
for ((s = S0; s < S0 + J; s++)); do
    grep -q "RESULT: PASS" "$OUT/seed$s.log" || { fail=$((fail + 1)); echo "seed $s:"; grep -m5 "FAIL\|TIMEOUT" "$OUT/seed$s.log" || tail -3 "$OUT/seed$s.log"; }
    tot=$((tot + $(sed -n 's/^\([0-9]*\) vectors.*/\1/p' "$OUT/seed$s.log")))
done
grep -h "^op " "$OUT"/seed*.log | awk '{n[$2]+=$3; lat[$2]=$NF} END {for (o in n) print "op", o, n[o], "vectors, latency", lat[o]}' | sort
echo "$tot vectors, $fail failing seeds"
