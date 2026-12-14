#!/bin/bash
# Phase 2 fails-before runs in QEMU (spec 4.4): each BLT_SOFT mutant build installed on a fresh XP overlay and run
# with P2M.CMD; two VMs at a time. Each must FAIL; the summary is WORK/NAME.p1.txt.
#   run_mutants2.sh WORK BASE.qcow2 OS PREFIX MUTANT...     (build dirs WORK/build_m2_MUTANT)
set -u
T=$(cd "$(dirname "$0")" && pwd)
W=$1; BASE=$2; OS=$3; P=$4; shift 4
one() {
    TEST=P2M "$T/qemu_p1.sh" "$W" "$BASE" "${P}_$1" "$OS" "$W/build_m2_$1" > "$W/${P}_$1.run.log" 2>&1
    python3 -I "$T/qmon.py" "$W/${P}_$1.sock" quit
}
while [ $# -gt 0 ]; do
    one "$1" & a=$!
    if [ $# -gt 1 ]; then one "$2" & b=$!; wait $b; shift; fi
    wait $a; shift
done
echo "mutants2 done"
