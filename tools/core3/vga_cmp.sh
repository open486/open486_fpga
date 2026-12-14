#!/usr/bin/env bash
# Runs a real-mode test ROM (default tools/core3/c3v_vga.S) on core 2 and core 3 (sim/pc_soc Verilator models B2 / B3,
# built with DEFINES= / DEFINES=CORE3) and compares the instruction traces (rtrace: EIP, registers per retirement).
#   tools/core3/vga_cmp.sh [PROG.S] [WORKDIR]       (B2=bc2 B3=bc3: the model directories under sim/pc_soc;
#                                                   ASFLAGS=--defsym=SKIP3=1: c3v_vga.S without its part 3)
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
src="$(readlink -f "${1:-$root/tools/core3/c3v_vga.S}")"; WD="${2:-$root/../core3-work/runs/vga_cmp}"
B2="${B2:-bc2}"; B3="${B3:-bc3}"
for c in c2:$B2 c3:$B3; do
    n=${c%%:*}; b=${c##*:}; d="$WD/$n"; rm -rf "$d"; mkdir -p "$d/build"
    ( cd "$d" && as --32 ${ASFLAGS:-} -o build/rom.o "$src" && ld -m elf_i386 -Ttext=0 --oformat binary -o build/rom.bin build/rom.o ) || exit 2
    python3 "$root/tools/bin2hex32.py" "$d/build/rom.bin" "$d/build/rom.hex" --total 0x18000 > /dev/null
    python3 "$root/tools/mkbootcfg.py" "$d/build/cfg.hex" > /dev/null
    ( cd "$d" && timeout 1800 "$root/sim/pc_soc/$b/obj_dir/Vtb_pc_soc" +rtrace +max_cycles=20000000 > sim.log 2>&1 ) &
done
wait
for n in c2 c3; do echo "$n: $(grep '\[tb\] done' "$WD/$n/sim.log") records $(wc -l < "$WD/$n/build/rtrace.txt")"; done
# compare EIP + the eight GPRs + segments (EFLAGS left out: core 2 and core 3 may differ in undefined flags)
cut -d' ' -f1,2,4-16 "$WD/c2/build/rtrace.txt" > "$WD/c2.t"
cut -d' ' -f1,2,4-16 "$WD/c3/build/rtrace.txt" > "$WD/c3.t"
if cmp -s "$WD/c2.t" "$WD/c3.t"; then echo "SAME ($(wc -l < "$WD/c2.t") records)"; else
    l=$(cmp "$WD/c2.t" "$WD/c3.t" | grep -o 'line [0-9]*' | awk '{print $2}')
    echo "DIFFER from record $l (of $(wc -l < "$WD/c2.t") / $(wc -l < "$WD/c3.t")); differing records: $(diff "$WD/c2.t" "$WD/c3.t" | grep -c '^<')"
    sed -n "$((l > 2 ? l - 2 : 1)),$((l + 1))p" "$WD/c2/build/rtrace.txt" | sed 's/^/  c2 /'
    sed -n "$((l > 2 ? l - 2 : 1)),$((l + 1))p" "$WD/c3/build/rtrace.txt" | sed 's/^/  c3 /'
fi
tail -1 "$WD/c2/build/rtrace.txt" | sed 's/^/  c2 last /'
tail -1 "$WD/c3/build/rtrace.txt" | sed 's/^/  c3 last /'
