#!/usr/bin/env bash
# Parallel lockstep runs for core 3 (tools/lockstep/run.sh, but many programs at once on one Verilator build).
#   tools/core3/lsrun.sh [-j N] [-w WORKDIR] MODE PROG.S ...      (MODE: pm32 / real / ...; per-program mode: PROG.S:MODE)
# STALL=N: the model's stall checker (+stall, default 20000 cycles; 0 off). JSEED=N: +jseed (a C3_JITTER build's timing
# jitter; DEFINES must have C3_JITTER).
# Builds sim/pc_soc's Verilator model once (DEFINES=CORE3 unless DEFINES is set), then for each program: assembles it,
# runs the model in its own directory (WORKDIR/NAME/), runs QEMU, compares. One line per program on stdout.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
J=8; WD=/tmp/c3ls.$$
while getopts "j:w:" o; do case $o in j) J=$OPTARG;; w) WD=$OPTARG;; esac; done
shift $((OPTIND-1))
mode=$1; shift
export DEFINES="${DEFINES:-CORE3}"
export STALL="${STALL:-20000}" JSEED="${JSEED:-}"
# (CPU586) a Pentium-personality model: QEMU's reference is the same CPU (CPUID 052Ch / EDX 0131h: FPU TSC MSR CX8)
case " $DEFINES " in *" CPU586 "*) export LOCKSTEP_CPU="486,family=5,model=2,stepping=12,+tsc,+msr,+cx8,-vme,-pse,-de";; esac
export B="${B:-build}"      # (B=build2: a second model, so a long run and development builds do not collide)
make -C "$root/sim/pc_soc" B="$B" "$B/obj_dir/Vtb_pc_soc" DEFINES="$DEFINES" > /dev/null 2>&1 || { echo "BUILD FAILED"; tail -30 "$root/sim/pc_soc/$B/verilator.log"; exit 2; }
mkdir -p "$WD"
one() {
    root=$1; WD=$2; dmode=$3; arg=$4
    src="${arg%%:*}"; m="$dmode"; [ "$src" != "$arg" ] && m="${arg##*:}"
    src="$(readlink -f "$src")"; n="$(basename "${src%.S}")"; d="$WD/$n"; base="${src%.S}"
    rm -rf "$d"; mkdir -p "$d/build"
    ( cd "$d" && as --32 -o build/rom.o "$src" && ld -m elf_i386 -Ttext=0 --oformat binary -o build/rom.bin build/rom.o ) > "$d/make.log" 2>&1 \
        || { echo "$n: ASSEMBLY FAILED"; return; }
    python3 "$root/tools/bin2hex32.py" "$d/build/rom.bin" "$d/build/rom.hex" --total 0x18000 > /dev/null
    python3 "$root/tools/mkbootcfg.py" "$d/build/cfg.hex" > /dev/null
    off=$(nm "$d/build/rom.o" | awk '$3 == "done" {print $1}')
    [ -n "$off" ] || { echo "$n: no done: label"; return; }
    if [ "$m" != real ] && [ "$m" != v86 ] && [ "$m" != pm16 ]; then stop=$(printf '%x' $((0xF0000 + 0x$off))); else stop=$(printf '%x' $((0x$off))); fi
    ( cd "$d" && timeout 1800 "$root/sim/pc_soc/$B/obj_dir/Vtb_pc_soc" +rtrace +stall=${STALL:-20000} ${JSEED:+"+jseed=$JSEED"} ${PLUSARGS:-} > sim.log 2>&1 )
    python3 "$root/tools/lockstep/qemu_trace.py" "$d/build/rom.bin" "$d/ref.txt" --max 3000000 --stop-eip "$stop" > /dev/null 2>&1
    acc=$(cat "$src" "$base.accept" 2>/dev/null | awk '$1 == "#" && $2 == "lockstep-accept:" {printf " --accept %s:%s:%s", $3, $4, $5}')
    acc="$acc$(cat "$src" 2>/dev/null | awk '$1 == "#" && $2 == "lockstep-skip:" {printf " --skip %s:%s", $3, $4}')"
    for e in $(awk '$1 == "#" && $2 == "lockstep-expect:" {print $3 ":" $4 ":" $5}' "$src"); do
        lo=$(nm "$d/build/rom.o" | awk -v l="${e##*:}" '$3 == l {print $1}')
        if [ "$m" != real ] && [ "$m" != v86 ] && [ "$m" != pm16 ]; then ea=$(printf '%x' $((0xF0000 + 0x${lo:-0}))); else ea=$(printf '%x' $((0x${lo:-0}))); fi
        acc="$acc --expect ${e%:*}:$ea"
    done
    r=$(python3 "$root/tools/lockstep/compare.py" "$d/build/rtrace.txt" "$d/ref.txt" --rom "$d/build/rom.bin" $acc 2>&1)
    # (gate) the QEMU reference is not always the same run to run under load (a stray high bit in one record's
    # register, seen in task 2 / pm16 4 / empty compares): on anything but MATCH, trace QEMU again once and compare
    if ! echo "$r" | grep -q '^MATCH'; then
        python3 "$root/tools/lockstep/qemu_trace.py" "$d/build/rom.bin" "$d/ref.txt" --max 3000000 --stop-eip "$stop" > /dev/null 2>&1
        r=$(python3 "$root/tools/lockstep/compare.py" "$d/build/rtrace.txt" "$d/ref.txt" --rom "$d/build/rom.bin" $acc 2>&1)
    fi
    cyc=$(grep '\[tb\] done' "$d/sim.log" | grep -o '[0-9]* cycles' | tail -1)
    echo "$r" > "$d/cmp.txt"
    if grep -q '^\[tb\] STALL' "$d/sim.log"; then r="STALL: $(grep -m1 '^\[tb\] STALL' "$d/sim.log" | cut -c13-160)"; echo "$r" > "$d/cmp.txt"; fi
    echo "$n ($m): $(echo "$r" | head -1 | cut -c1-200) [$cyc]"
}
export -f one
printf '%s\n' "$@" | xargs -P "$J" -I{} bash -c 'one "$0" "$1" "$2" "$3"' "$root" "$WD" "$mode" {}
