#!/bin/bash
# c3fpu_sweep.sh OUTDIR FIRST COUNT [JOBS] [N] [EXTRA]: tb_c3fpu (sim/fpu3n/tb_c3fpu.v) - per program seed P a reference
# run (+noflt) and four fault / timing runs (fseed, tseed, jseed from P; +quake on odd P; +burst in runs 3 and 4; EXTRA e.g. +gp), compared with
# c3fpu_cmp.py (FPU_V=FILE: another c3_fpu.v, e.g. a mutant). One line per run in OUTDIR/sweep.txt; a summary at the end.
set -u
O=$1; F=$2; C=$3; J=${4:-3}; N=${5:-3000}; X=${6:-}
R=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$O"
iverilog -g2012 -s tb_c3fpu -I $R/hw/rtl/cpu/core3 -I $R/hw/rtl/fpu3 -DFPU3N -DC3_JITTER -o $O/tbj $R/sim/fpu3n/tb_c3fpu.v \
    ${FPU_V:-$R/hw/rtl/cpu/core3/c3_fpu.v} $R/hw/rtl/fpu3/fpu3n*.v $R/hw/rtl/fpu/fpu_decode.v || exit 2
one() {
    p=$1; q=""; [ $((p % 2)) = 1 ] && q=+quake
    timeout 1200 vvp -n $O/tbj +pseed=$p +tseed=$p +noflt +n=$N $q +log=$O/r$p.log > $O/r$p.out 2>&1
    if ! grep -q PASS $O/r$p.out; then echo "p $p ref: $(grep -m1 ERROR $O/r$p.out)"; return; fi
    for v in 1 2 3 4; do
        t=$((p * 7 + v)); f=$((p * 11 + v)); js=$(( v == 1 ? 0 : p * 3 + v ))
        b=""; [ $v -ge 3 ] && b=+burst
        timeout 1200 vvp -n $O/tbj +pseed=$p +tseed=$t +fseed=$f +jseed=$js +n=$N $q $b $X +log=$O/f$p.$v.log > $O/f$p.$v.out 2>&1
        if ! grep -q PASS $O/f$p.$v.out; then echo "p $p v $v (t $t f $f j $js): $(grep -m1 ERROR $O/f$p.$v.out)"; continue; fi
        echo "p $p v $v: $(python3 $R/tools/core3/c3fpu_cmp.py $O/r$p.log $O/f$p.$v.log) | $(grep -o 'faults.*' $O/f$p.$v.out | cut -c1-90)"
        rm -f $O/f$p.$v.log
    done
    rm -f $O/r$p.log
}
export -f one; export O N X R
seq $F $((F + C - 1)) | xargs -P $J -I{} bash -c 'one {}' > $O/sweep.txt
echo "$(grep -c SAME $O/sweep.txt) SAME of $(grep -c '^p ' $O/sweep.txt) runs; not SAME:"; grep -v SAME $O/sweep.txt | head -20
