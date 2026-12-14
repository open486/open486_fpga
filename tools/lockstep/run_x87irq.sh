#!/usr/bin/env bash
# x87 state across interrupts / lazy FPU switching / demand paging (tools/lockstep/gen/x87_irq.py) on our core
# in sim/pc_soc_c. DEFINES must be exported (as for every pc_soc_c run), e.g.
#   export DEFINES="L2_CACHE L2_256K OWN_CORE OWN_CORE2 TLB_LEAN BLT_BRAM SCAN_BRAM OWN_VGA"
#   tools/lockstep/run_x87irq.sh [N] [SEED]          (N iterations per pass, default 512; ~25-60 M cycles)
# Exit status 0 = the no-interrupt passes match the host x87 and every interrupt pass matches them.
set -u
[ -n "${DEFINES:-}" ] || { echo "export DEFINES first"; exit 2; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
d="$root/sim/fpu_cpu/x87irq"
python3 "$root/tools/lockstep/gen/x87_irq.py" gen "$d" "${1:-512}" "${2:-1}" || exit 2
python3 "$root/tools/lockstep/gen/x87_irq.py" host "$d" || exit 2
cd "$root/sim/pc_soc_c"
make build/obj_dir/Vtb_pc_soc > "$d/make.log" 2>&1 || { echo "BUILD FAILED ($d/make.log)"; exit 2; }
make image ROM=cpu_smoke ROM_SRC="$d/rom.S" >> "$d/make.log" 2>&1 || { echo "ASSEMBLY FAILED"; exit 2; }
build/obj_dir/Vtb_pc_soc +max_cycles=300000000 > "$d/sim.log" 2>&1
python3 "$root/tools/lockstep/gen/x87_irq.py" parse "$d" "$d/sim.log" | tee "$d/result.txt"
grep -q 'RESULT: PASS' "$d/result.txt"
