#!/usr/bin/env bash
# Run a self-checking ROM test (tools/lockstep/directed/*.S whose first line is "# Self-checking simulation test")
# on the pc_soc model and print its POST codes and PASS / FAIL (POST B0 = pass):
#   tools/core3/selfchk_run.sh TEST.S WORKDIR [PLUSARGS...]      (B: the build directory, default build)
# SD=1: a boot config with a hard disk and a 4 MB random SD image (+sd_file) - c3x_insw_irq.S reads it.
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
src=$(readlink -f "$1"); d=$(mkdir -p "$2" && readlink -f "$2"); shift 2
B=${B:-build}
mkdir -p "$d/build"
( cd "$d" && as --32 -o build/rom.o "$src" && ld -m elf_i386 -Ttext=0 --oformat binary -o build/rom.bin build/rom.o ) > "$d/make.log" 2>&1 \
    || { echo "ASSEMBLY FAILED"; exit 1; }
python3 "$root/tools/bin2hex32.py" "$d/build/rom.bin" "$d/build/rom.hex" --total 0x18000 > /dev/null
sd=()
if [ -n "${SD:-}" ]; then
    python3 "$root/tools/mkbootcfg.py" "$d/build/cfg.hex" --hd 64,16,63 > /dev/null
    [ -f "$d/sd.img" ] || python3 -c "import random; r = random.Random(486); open('$d/sd.img', 'wb').write(bytes(r.randrange(256) for _ in range(4 << 20)))"
    sd=(+sd_file="$d/sd.img" +sd_quiet)
else
    python3 "$root/tools/mkbootcfg.py" "$d/build/cfg.hex" > /dev/null
fi
( cd "$d" && timeout 3600 "$root/sim/pc_soc/$B/obj_dir/Vtb_pc_soc" "${sd[@]}" +stall=200000 +max_cycles=${MAXC:-60000000} "$@" > sim.log 2>&1 )
p=$(grep -o '^\[post\] [0-9a-f]*' "$d/sim.log" | awk '{print $2}' | tr '\n' ' ')
echo "post: $p"
case "$p" in *b0*) echo PASS;; *) echo FAIL;; esac
