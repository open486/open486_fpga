#!/bin/bash
# opl3.v against its previous version (newcore 3caf372, git show), sample for sample, on every gen_tests.py script:
# for equivalent rewrites (no Nuked-OPL3 checkout needed). Then mutants of the new RTL that must FAIL.
#   sim/opl3/run_eq.sh [out dir]
cd "$(dirname "$0")" || exit 1
O=$(mkdir -p "${1:-build_eq}" && cd "${1:-build_eq}" && pwd); R=../../hw/rtl/port/opl3.v
TESTS="waves env fb lfo rhythm all9 all18 4op stereo fuzz1 fuzz2 fuzz3"
python3 gen_tests.py $O > /dev/null || exit 1
git show 3caf372:hw/rtl/port/opl3.v > $O/opl3_old.v
model() {  # name, rtl file
    verilator --binary --timing -j 4 -Wno-fatal -Wno-lint -Wno-style -Mdir $O/$1 --top-module tb_opl3 tb_opl3.v $2 \
        > $O/$1.build.log 2>&1 || { echo "$1: BUILD FAILED"; tail -5 $O/$1.build.log; exit 1; }
}
runall() {  # name -> one line: tests that differ from old
    local bad=""
    for t in $TESTS; do
        $O/$1/Vtb_opl3 +cmd=$O/$t.txt +out=$O/$t.$1 > /dev/null
        cmp -s $O/$t.$1 $O/$t.old || bad="$bad $t"
    done
    if [ -z "$bad" ]; then echo "$1: PASS (all $(echo $TESTS | wc -w) scripts sample-identical)"; else echo "$1: FAIL (differ:$bad)"; fi
}
model old $O/opl3_old.v
for t in $TESTS; do $O/old/Vtb_opl3 +cmd=$O/$t.txt +out=$O/$t.old > /dev/null; done
echo "samples per run: $(cat $O/*.old | wc -l)"
model new $R; runall new
perl -0pe 's/4.d12: begin lsh_r <= lvc\[12:8\]; phase_n <= pbase_r \+ pinc_r; end/4\x27d12: lsh_r <= lvc[12:8];\n    4\x27d13: phase_n <= pbase_r + pinc_r;/' $R > $O/m_late.v
perl -0pe 's/pbase_r <= egrst \? 19.d0 : phase;/pbase_r <= phase;/' $R > $O/m_noegrst.v
for m in m_late m_noegrst; do cmp -s $O/$m.v $R && { echo "$m: NOT APPLIED"; continue; }; model $m $O/$m.v; runall $m; done
