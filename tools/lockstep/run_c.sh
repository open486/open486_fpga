#!/usr/bin/env bash
# Lockstep check of one test ROM source: the RTL (Verilator, sim/pc_soc +rtrace) against
# QEMU (tools/lockstep/qemu_trace.py), compared instruction by instruction.
#   tools/lockstep/run.sh PROGRAM.S [pm32|real]     (the mode decides the EIP of the final hlt)
# The program must end with a `done:` label on a hlt (gen_rand.py does).
# Writes the traces next to the source (.rtl.txt, .ref.txt); exit status 0 = match.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$(readlink -f "$1")"; mode="${2:-pm32}"
base="${src%.S}"
cd "$root/sim/pc_soc_c"
make image ROM=cpu_smoke ROM_SRC="$src" > "$base.make.log" 2>&1 || { echo "ASSEMBLY FAILED ($base.make.log)"; exit 2; }
make build/obj_dir/Vtb_pc_soc >> "$base.make.log" 2>&1 || { echo "BUILD FAILED"; exit 2; }
off=$(nm build/rom.o | awk '$3 == "done" {print $1}')
[ -n "$off" ] || { echo "no done: label"; exit 2; }
if [ "$mode" != real ] && [ "$mode" != v86 ] && [ "$mode" != pm16 ]; then stop=$(printf '%x' $((0xF0000 + 0x$off))); else stop=$(printf '%x' $((0x$off))); fi
timeout 1800 build/obj_dir/Vtb_pc_soc +rtrace > "$base.sim.log" 2>&1
cp build/rtrace.txt "$base.rtl.txt"
python3 "$root/tools/lockstep/qemu_trace.py" build/rom.bin "$base.ref.txt" --max 3000000 --stop-eip "$stop" > /dev/null
cp build/rom.bin "$base.bin"
python3 "$root/tools/lockstep/compare.py" "$base.rtl.txt" "$base.ref.txt" --rom "$base.bin"
