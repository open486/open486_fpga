#!/usr/bin/env bash
# Core 3 regression in parallel: the program list of tools/lockstep/run_reg.sh (every directed test with its run.sh
# mode, then generated programs: seeds 1-5 x real pm32 pm32p sys ring3 task v86 pm16 smc, 3000 instructions each,
# x87_sys.py seeds 206 228 248, spend_storm.py seeds 1 2 4),
# run through tools/core3/lsrun.sh on one Verilator build.
#   tools/core3/reg_par.sh OUTDIR [JOBS]        (DEFINES: default CORE3; B: the build directory, default build)
# Prints run_reg.sh's lines ("<file>.S <mode>: <result>", "<mode> <seed>: <result>"), each with the cycle count, then
# a MATCH count and REG_DONE. The per-program work directories (sim.log, rtrace, cmp.txt) are OUTDIR/w/<name>/.
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
out=$(readlink -f "$1"); J=${2:-16}
mkdir -p "$out/gen"
cd "$root"
# (CPU586) a Pentium-personality model (DEFINES): the generated programs use its instructions too (gen_rand.py --p5),
# and the directed tests marked `# lockstep-cpu: 586` run (only) on it
P5=""; case " ${DEFINES:-CORE3} " in *" CPU586 "*) P5="--p5";; esac
L=()
for f in tools/lockstep/directed/*.S; do
    head -1 "$f" | grep -q "^# Self-checking simulation test" && continue    # (not lockstep: ms_irq_pm, ms_irq_modes)
    grep -q "^# lockstep-cpu: 586" "$f" && [ -z "$P5" ] && continue
    m=$(grep -o -m1 "run.sh [^ ]*\.S [a-z0-9]*" "$f" | awk '{print $3}')
    L+=("$f:${m:-pm32}")
done
for mode in real pm32 pm32p sys ring3 task v86 pm16 smc; do
    for s in 1 2 3 4 5; do
        python3 tools/lockstep/gen_rand.py "$out/gen/${mode}_$s.S" --seed "$s" --count 3000 --mode "$mode" $P5 > /dev/null
        L+=("$out/gen/${mode}_$s.S:$mode")
    done
done
# (gate) x87 system programs (tools/lockstep/gen/x87_sys.py) whose seeds found bugs: 206 / 228 / 248 ran an
# instruction twice after a serializing x87 one with C3_BTB_STRESS + C3_JITTER (JSEED 21 / 23)
for s in 206 228 248; do
    python3 tools/lockstep/gen/x87_sys.py "$out/gen/x87sys_$s.S" --seed "$s" --count 1500 > /dev/null
    L+=("$out/gen/x87sys_$s.S:pm32")
done
# (gate) store storms in pages sharing a spend bit (tools/lockstep/gen/spend_storm.py): seeds 1 2 4 deadlocked fix A's
# spend before F_FINV (C3h1 on the board)
for s in 1 2 4; do
    python3 tools/lockstep/gen/spend_storm.py "$out/gen/storm_$s.S" --seed "$s" > /dev/null
    L+=("$out/gen/storm_$s.S:pm32")
done
# (gate) C3h4's store-queue port deadlock (x87_sys.py --wchain): seeds 9002 / 9027 stalled before c3_dmem m_yld
for s in 9002 9027; do
    python3 tools/lockstep/gen/x87_sys.py "$out/gen/wchain_$s.S" --seed "$s" --count 600 --wchain > /dev/null
    L+=("$out/gen/wchain_$s.S:pm32")
done
bash tools/core3/lsrun.sh -j "$J" -w "$out/w" pm32 "${L[@]}" > "$out/raw.txt"
# lsrun: "<name> (<mode>): <result> [<cycles>]" -> run_reg.sh's form, in run_reg.sh's order
{
    for a in "${L[@]}"; do
        f="${a%%:*}"; m="${a##*:}"; n=$(basename "${f%.S}")
        r=$(grep -m1 "^$n ($m): " "$out/raw.txt" | sed "s/^$n ($m): //")
        [ -n "$r" ] || r="NO RESULT (see $out/raw.txt)"
        case "$f" in "$out/gen/storm_"*) echo "storm ${n##*_}: $r";; "$out/gen/x87sys_"*) echo "x87sys ${n##*_}: $r";; "$out/gen/"*) echo "$m ${n##*_}: $r";; *) echo "$n.S $m: $r";; esac
    done
    # (seglim) the self-checking tests marked "Regression: yes" (QEMU is no reference for them)
    for f in $(grep -l "^# Self-checking simulation test.*Regression: yes" tools/lockstep/directed/*.S); do
        n=$(basename "${f%.S}")
        r=$(MAXC=3000000 bash tools/core3/selfchk_run.sh "$f" "$out/w/$n" ${PLUSARGS:-} | tail -n 1)
        [ "$r" = PASS ] && r="MATCH (self-checking: PASS)"
        echo "$n.S self: $r"
    done
} | tee "$out/reg.txt"
echo "$(grep -c ': MATCH' "$out/reg.txt") of $(wc -l < "$out/reg.txt") MATCH"
echo REG_DONE
