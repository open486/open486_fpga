#!/usr/bin/env bash
# FPU regression: everything that checks fpu.v / fpu_arith.v against the host x87.
#   sim/fpu/regress.sh [quick]
# 1. fpu_arith alone: 20000 random add/sub/mul/div/sqrt/round vectors (bit-exact); fpu_fpipe against fpu_arith
# 2. fpu.v: random x87 programs (bit-exact FNSAVE images, status words), also with overlap (+ovl)
# 3. fpu.v: transcendentals within 2 ulp (random and edge-case operands)
# 4. the CPU + FPU in the system simulation: sim/fpu_cpu (fixed test), and generated
#    programs with paging (page faults inside x87 instructions) and FNSAVE/FRSTOR switching
# Prints one PASS/FAIL line per step; exits non-zero on any failure.
# DEFINES="... CORE3 FPU3N ...": FPU3N (fpu3n.v: fpu3n_ctl + fpu3n_ex) in steps 2-3 and the system simulation.
# DEFINES="... CORE3 ...": core 3's FPU (hw/rtl/fpu3: fpu3.v, fpu3_arith.v) in steps 1-3, and the defines passed to
# the system simulation (step 4). FPU_REG_DIR: where the run's files go (default build/fpu_reg).
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
B="${FPU_REG_DIR:-$root/build/fpu_reg}"
DEFINES="${DEFINES:-}"
core3=0; case " $DEFINES " in *" CORE3 "*) core3=1 ;; esac
fpu3n=0; case " $DEFINES " in *" FPU3N "*) fpu3n=1 ;; esac
mkdir -p "$B"
cd "$B"
quick=${1:-}
n_vec=20000; n_prog=200; n_trans=2000; n_cpu=40
[ "$quick" = quick ] && { n_vec=4000; n_prog=60; n_trans=400; n_cpu=15; }
fail=0
step() {   # name, log, pattern-for-pass
    if grep -a -q "$3" "$2"; then echo "PASS  $1"; else echo "FAIL  $1   ($2)"; fail=1; fi
}
FPU="$root/hw/rtl/fpu"
FPU3="$root/hw/rtl/fpu3"
if [ $core3 = 1 ]; then
    A_FILES="$FPU3/fpu3_arith.v"; A_DEF="-DFPU3"; A_NAME=fpu3_arith
    U_FILES="$FPU3/fpu3.v $FPU3/fpu3_arith.v $FPU/fpu_decode.v"; U_NAME=fpu3.v
    if [ $fpu3n = 1 ]; then     # FPU3N: fpu3n_ctl + fpu3n_ex in steps 2-3 (steps 1: fpu3_arith as before)
        U_FILES="$FPU3/fpu3n.v $FPU3/fpu3n_ctl.v $FPU3/fpu3n_rf.v $FPU3/fpu3n_urom.v $FPU3/fpu3n_ex.v $FPU3/fpu3n_dp.v"
        U_FILES="$U_FILES $FPU3/fpu3n_mul.v $FPU3/fpu3n_div.v $FPU/fpu_decode.v"; U_NAME=fpu3n.v
    fi
else
    A_FILES="$FPU/fpu_arith.v"; A_DEF=""; A_NAME=fpu_arith
    U_FILES="$FPU/fpu.v $FPU/fpu_arith.v $FPU/fpu_decode.v $FPU/fpu_fpipe.v"; U_NAME=fpu.v
fi

python3 "$root/tools/fpu_vectors.py" vectors.txt --count $n_vec > /dev/null
iverilog -g2012 $A_DEF -o tb_arith "$root/sim/fpu/tb_fpu_arith.v" $A_FILES && vvp -n tb_arith +vec=vectors.txt > arith.log 2>&1
step "$A_NAME vectors ($n_vec)" arith.log "RESULT: PASS"
if [ $core3 = 1 ]; then
    # fpu3_arith against fpu_arith on random operands: slow mode, and the fast-mode candidates pipelined
    iverilog -g2012 -o tb_adiff "$root/sim/fpu3/tb_arith_diff.v" "$FPU/fpu_arith.v" "$FPU3/fpu3_arith.v" && vvp -n tb_adiff +n=$n_vec > adiff.log 2>&1
    step "fpu3_arith vs fpu_arith, slow + fast ($n_vec)" adiff.log "RESULT: PASS"
else
    # the pipelined add / subtract / multiply (fast path) against fpu_arith, one operation a cycle (#56)
    iverilog -g2005-sv -o tb_fpipe "$root/sim/fpu/tb_fpipe.v" "$FPU/fpu_fpipe.v" "$FPU/fpu_arith.v" && vvp -n tb_fpipe +n=$n_vec > fpipe.log 2>&1
    step "fpu_fpipe vs fpu_arith ($n_vec)" fpipe.log "RESULT: PASS"
fi

python3 "$root/tools/fpu_programs.py" programs.txt --programs $n_prog > /dev/null
U_DEF=$A_DEF; [ $fpu3n = 1 ] && U_DEF="-DFPU3N"
# C3_JITTER (the lockstep gate): fpu3n_ctl's random S-stage / EX back-pressure in the unit tests too; JSEED picks the seed
JPLUS=""; case " $DEFINES " in *" C3_JITTER "*) U_DEF="$U_DEF -DC3_JITTER -I $root/hw/rtl/cpu/core3"; JPLUS="+jseed=${JSEED:-1}" ;; esac
iverilog -g2012 $U_DEF -I "$FPU" -I "$FPU3" -o tb_fpu "$root/sim/fpu/tb_fpu.v" $U_FILES && vvp -n tb_fpu $JPLUS +prog=programs.txt > prog.log 2>&1
step "$U_NAME random programs ($n_prog)" prog.log "RESULT: PASS"
# the same programs with the next opcode shown early (core 2's view): arithmetic left running behind an FLD (#53)
vvp -n tb_fpu $JPLUS +prog=programs.txt +ovl > ovl.log 2>&1
step "$U_NAME random programs, overlap" ovl.log "RESULT: PASS"
# the fast path's mix (#56): loads / add / mul chains, MP3-style blocks; sequential and with the next opcode shown early
python3 "$root/tools/fpu_programs.py" fast.txt --fast --programs $n_prog --length 48 > /dev/null
vvp -n tb_fpu $JPLUS +prog=fast.txt > fast.log 2>&1
step "$U_NAME fast-path programs ($n_prog)" fast.log "RESULT: PASS"
vvp -n tb_fpu $JPLUS +prog=fast.txt +ovl > fastovl.log 2>&1
step "$U_NAME fast-path programs, pipelined ($(grep -a -o '[0-9]* instructions run beside' fastovl.log))" fastovl.log "RESULT: PASS"
# core 2's timing (#56 phase 4): each start as early as core 2 gives it (+tight: the FPU drops busy in the cycle a
# one-cycle instruction dispatches and takes the next start in X_DONE), a one-dword operand with its start (+dinst)
vvp -n tb_fpu $JPLUS +prog=fast.txt +ovl +tight +dinst > fasttight.log 2>&1
step "$U_NAME fast-path programs, core 2 timing" fasttight.log "RESULT: PASS"
vvp -n tb_fpu $JPLUS +prog=programs.txt +ovl +tight +dinst > progtight.log 2>&1
step "$U_NAME random programs, core 2 timing" progtight.log "RESULT: PASS"
# FST / FSTP m32 / m64 at the rounding edges (the fast store rounding, X_STR, and its fallback to fpu_arith);
# known (#57): fpu_arith flags UE for a value just below the smallest normal that rounds up to it (the 486 does not) -
# rare, those programs are counted but not failed here. FPU3N (phase 2) detects tininess after rounding as the 486:
# there every such difference is a failure.
python3 "$root/tools/fpu_programs.py" stores.txt --stores --programs $n_prog --length 40 > /dev/null
# (every failure printed: +maxfail; a run that did not finish - no summary line - is a failure, not 0 differences)
timeout 1800 vvp -n tb_fpu $JPLUS +prog=stores.txt +ovl +tight +dinst +maxfail=1000000 > stores.log 2>&1
# (UE is sticky: the program's later instructions differ by it too; FNSAVE images of those programs as well)
# known: an instruction whose status word differs only by UE; an FNSAVE image of a program with such an instruction
read -r nall nue nkp nbad <<< "$(tr '\r' '\n' < stores.log | grep -a '^FAIL prog ' | awk '
    function hex(s,  i, v) { v = 0; s = tolower(s); for (i = 1; i <= length(s); i++) v = v * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1; return v }
    $4 == "instr" { g = hex($10); w = hex($12); n++
                    if (g == w + 16) { u++; kp[$3] = 1 } else bad++; next }
    { p = $3; sub(/:$/, "", p); n++; if ($4 == "FNSAVE" && (p in kp)) u++; else bad++ }
    END { for (k in kp) np++; print n+0, u+0, np+0, bad+0 }')"
nrun=$(grep -a -o '^[0-9]* programs, [0-9]* instructions' stores.log)
nue_ok=$nue; [ $fpu3n = 1 ] && nue_ok=0     # (FPU3N: #57 fixed - no known UE differences)
if [ -n "$nrun" ] && [ "$nbad" = 0 ] && [ "$nall" = "$nue" ] && [ "$nue" = "$nue_ok" ]; then
    echo "PASS  $U_NAME store rounding edges ($nrun; $nue known UE differences in $nkp programs)"
else echo "FAIL  $U_NAME store rounding edges (stores.log)"; fail=1; fi

python3 "$root/tools/fpu_trans.py" trans.txt --count $n_trans > /dev/null
vvp -n tb_fpu $JPLUS +prog=trans.txt +tol=2 > trans.log 2>&1
# (the transcendentals had failures before the size work: compare the counts with the baseline)
echo "INFO  transcendentals ($n_trans): $(grep -a 'programs,' trans.log)"
python3 "$root/tools/fpu_trans.py" edge.txt --edge > /dev/null
vvp -n tb_fpu $JPLUS +prog=edge.txt +tol=2 > edge.log 2>&1
echo "INFO  transcendentals, edge cases: $(grep -a 'programs,' edge.log)"

# system simulation (Verilator); the ROM image is regenerated per test
cd "$root/sim/pc_soc"
timeout 3000 make verilator ROM=fpu_cpu DEFINES="$DEFINES" EXTRA_ARGS="$JPLUS" > "$B/fpu_cpu.log" 2>&1
step "fpu_cpu (CPU + FPU)" "$B/fpu_cpu.log" "RESULT: PASS"
for mode in paging switch; do
    python3 "$root/tools/fpu_cpu_rom.py" gen "$B/g_$mode.S" "$B/g_$mode.expect" --$mode --programs $n_cpu > /dev/null
    timeout 3000 make verilator ROM=cpu_smoke ROM_SRC="$B/g_$mode.S" DEFINES="$DEFINES" EXTRA_ARGS="$JPLUS" > "$B/g_$mode.log" 2>&1
    if python3 "$root/tools/fpu_cpu_rom.py" check "$B/g_$mode.expect" "$B/g_$mode.log" > "$B/g_$mode.check" 2>&1 \
       && tail -1 "$B/g_$mode.check" | grep -q PASS; then echo "PASS  generated CPU programs, --$mode ($n_cpu)"
    else echo "FAIL  generated CPU programs, --$mode   ($B/g_$mode.check)"; fail=1; fi
done
echo "(note: this leaves sim/pc_soc/build/rom.hex as a test ROM - run 'make -C sim/pc_soc image ROM=bios' before a board build)"
exit $fail
