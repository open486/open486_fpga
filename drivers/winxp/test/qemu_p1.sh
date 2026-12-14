#!/bin/bash
# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Phase 1 test run in QEMU (spec 4.3 T1 / T2): install the driver with ARTYINST, restart, then P1TEST.CMD: every
# mode, the fixed picture checked against a screendump (checkpat.py), GDITEST in each mode.
#   qemu_p1.sh WORK BASE.qcow2 NAME OS BUILD     OS = xp | w2k (which key answers the unsigned-driver warning)
#   TEST=P2 qemu_p1.sh ...                       phase 2: P2TEST.CMD (the same, plus the cursor test)
# Results: WORK/NAME.p1.txt (summary), WORK/NAME/ (COM1 files), WORK/NAME_*.png (screens).
set -u
T=$(cd "$(dirname "$0")" && pwd)
W=$(readlink -f "$1"); BASE=$2; N=$3; OS=$4; B=$(readlink -f "$5")
MON="python3 -I $T/qmon.py $W/$N.sock"
COM="$W/$N.com.txt"
SUM="$W/$N.p1.txt"
cd "$W"
: > "$SUM"
say() { echo "$*" | tee -a "$SUM"; }

# the CD: the build and the VM scripts
rm -rf "$W/$N.cd"; mkdir -p "$W/$N.cd/DRV"
cp "$B"/* "$W/$N.cd/DRV/"; cp "$T"/vm/* "$W/$N.cd/"
mkisofs -quiet -J -r -V ARTYTEST -o "$W/$N.iso" "$W/$N.cd"

wait_com() {   # wait_com PATTERN SECONDS
    local i
    for ((i = 0; i < $2; i++)); do grep -aq "$1" "$COM" 2>/dev/null && return 0; sleep 1; done
    return 1
}
run_cmd() {    # run_cmd "D:\X.CMD" : Win+R and type it
    $MON "key meta_l-r" "sleep 2" "type $1\\n"
}

if [ "${STAGE:-all}" = test ]; then        # the VM is running with the driver installed: only the tests
    : > "$COM"
    $MON "change ide1-cd0 $W/$N.iso" "sleep 4"
else
rm -f "$W/$N.qcow2" "$COM" "$W/$N.e9.txt"
"$T/qemu_vm.sh" "$W" "$BASE" "$N" "$W/$N.iso" > "$W/$N.qemu.log" 2>&1 &
QPID=$!
echo $QPID > "$W/$N.pid"
sleep 75
$MON "shot ${N}_0desk"
run_cmd 'D:\P1INST.CMD'
wait_com "===INST START===" 60 || say "no INST START"
# the unsigned-driver warning: XP "Continue Anyway" (Alt+C), Windows 2000 "Yes" (Alt+Y)
KEY=alt-c; [ "$OS" = w2k ] && KEY=alt-y
for t in 1 2 3 4; do
    sleep 15
    grep -aq "===INST DONE===" "$COM" && break
    $MON "shot ${N}_1warn$t" "key $KEY"
done
wait_com "===INST DONE===" 120 || say "no INST DONE"
python3 -I "$T/splitcom.py" "$COM" "$W/$N" > /dev/null
say "install: $(tr -d '\r' < "$W/$N/inst.txt" 2>/dev/null | tr '\n' ' ')"
sleep 100                                      # restart + logon
# Windows 2000 shows the logon box after the forced restart (no automatic logon): blank password, Enter
[ "$OS" = w2k ] && { $MON "key alt-p" "sleep 1" "key end" "key backspace" "key backspace" "key backspace" \
                          "key kp_enter"; sleep 40; }
$MON "shot ${N}_2after"
fi
: > "$COM.t"
run_cmd "D:\\${TEST:-P1}TEST.CMD"
wait_com "===P1 START===" 60 || say "no P1 START"
seen=0
for ((i = 0; i < 900; i++)); do
    n=$(grep -ac "^PATTERN" "$COM")
    if [ "$n" -gt "$seen" ]; then
        seen=$((seen + 1))
        set -- $(grep -a "^PATTERN" "$COM" | sed -n "${seen}p" | tr -d '\r')
        sleep 5
        $MON "shot ${N}_pat_$2x$3x$4"
        PAL=$(grep -a "^DEFPAL" "$COM" | tail -1 | tr -d '\r' | cut -c8-)
        say "$(python3 -I "$T/checkpat.py" "${N}_pat_$2x$3x$4.png" "$2" "$3" "$4" "$PAL")"
    fi
    grep -aq "===P1 DONE===" "$COM" && break
    sleep 1
done
python3 -I "$T/splitcom.py" "$COM" "$W/$N" > /dev/null
say "--- p1.txt"
tr -d '\r' < "$W/$N/p1.txt" >> "$SUM" 2>/dev/null
$MON "shot ${N}_3end"
grep -a "artysvga\|artydisp" "$W/$N.e9.txt" | head -40 > "$W/$N.e9.head.txt"
echo "qemu pid $QPID still running (monitor $W/$N.sock)"
