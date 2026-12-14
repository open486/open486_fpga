#!/bin/bash
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# Phase 2 model check (docs/CORE3_FPU.md, "Phase 2"): build the reference testbench (fpu3n_ex + fpu_arith), make
# vectors, run the reference, compare the model.
#   tools/fpu3n/p2run.sh OUTDIR [SEEDS] [N] [JOBS]      e.g. p2run.sh ../core3-work/runs/fp2 60 20000 8
# The Verilator build runs under the shared lock with a memory cap (this PC: one Verilator compile at a time).
set -e
cd "$(dirname "$0")/../.."
OUT=${1:?outdir}; SEEDS=${2:-10}; N=${3:-20000}; JOBS=${4:-8}
mkdir -p "$OUT"
LOCK=${VLOCK:-$HOME/Projects/VaynerSystems/open486-hw/core3-work/runs/verilator.lock}
if [ ! -x "$OUT/obj/Vp2ref_tb" ]; then
    flock "$LOCK" systemd-run --user --scope -p MemoryMax=24G -p MemorySwapMax=0 \
        verilator --binary -j 4 -O3 --top-module p2ref_tb -Wno-fatal -Wno-lint -Wno-style --Mdir "$OUT/obj" \
        tools/fpu3n/p2ref_tb.v hw/rtl/fpu/fpu_arith.v hw/rtl/fpu3/fpu3n_div.v hw/rtl/fpu3/fpu3n_dp.v \
        hw/rtl/fpu3/fpu3n_ex.v > "$OUT/build.log" 2>&1
fi
python3 tools/fpu3n/p2gen.py --directed > "$OUT/vd.hex"
"$OUT/obj/Vp2ref_tb" +vec="$OUT/vd.hex" +out="$OUT/rd.txt" > /dev/null
seq 1 "$SEEDS" | xargs -P "$JOBS" -I{} sh -c \
    "python3 tools/fpu3n/p2gen.py --seed {} --n $N > $OUT/v{}.hex && $OUT/obj/Vp2ref_tb +vec=$OUT/v{}.hex +out=$OUT/r{}.txt > /dev/null"
python3 tools/fpu3n/p2model.py --dir "$OUT" --seeds "$SEEDS" --show 3 | tee "$OUT/p2model.txt"
