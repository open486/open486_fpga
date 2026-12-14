#!/usr/bin/env bash
# Differential record / replay: core 2 records a full-system run, core 3 replays it and is compared instruction by
# instruction (sim/pc_soc tb_pc_soc DIFF_REC / DIFF_REP, sim/pc_soc/diff_dpi.cpp).
#
#   tools/diff/diffrun.sh build                         both models: sim/pc_soc/bR (core 2, record), bP (core 3, replay)
#   tools/diff/diffrun.sh record NAME IMAGE [PLUSARGS]  core 2 boots IMAGE (+sd_file, read-only) -> RUNS/NAME/rec.zst
#   tools/diff/diffrun.sh replay NAME [PLUSARGS]        core 3 against RUNS/NAME/rec.zst -> RUNS/NAME/rep.log, report.txt
#   tools/diff/diffrun.sh both NAME IMAGE [PLUSARGS]    both at once (the replay follows the record as it is written)
#
# RUNS: the run directory (default ~/rsim/diff/runs). ROMDIR: rom.hex / cfg.hex (system + VGA BIOS, quick-boot CMOS
# with the image's geometry; default ~/rsim/diff/img). MAXC: the record's cycle limit (default 6e9).
# REC_DEFINES / REP_DEFINES: the models' defines (see below). Record and replay both have DIFF_SYNC (a read of the
# blitter's registers waits for it to be idle, so the value does not depend on the CPU's speed).
#
# What the replay does: I/O reads get the record's values in order (the devices still see the accesses), interrupts
# are forced at the recorded instruction (core 3's PIC request ignored: c3_commit C3_REPLAY), I/O writes are checked,
# every retire's EIP CS EFLAGS GPRs and segment selectors are compared (an arithmetic-flag-only difference is accepted
# and carried: undefined flags). Core 2 takes no interrupt inside a REP string in the record (core 3 never does).
# The first divergence stops the replay; RUNS/NAME/report.txt has the last 8192 retires of both and the events.
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
RUNS="${RUNS:-$HOME/rsim/diff/runs}"
ROMDIR="${ROMDIR:-$HOME/rsim/diff/img}"
MAXC="${MAXC:-6000000000}"
REC_DEFINES="${REC_DEFINES:-SYS75 L2_CACHE L2_256K DIFF_REC DIFF_SYNC}"
REP_DEFINES="${REP_DEFINES:-CORE3 SYS75 FPU3N L2_CACHE L2_256K C3_REPLAY DIFF_REP DIFF_SYNC}"
VLX="${VLX:--O3 -MAKEFLAGS OPT_FAST=-O2}"
M="$root/sim/pc_soc"
cmd="${1:-}"; shift || true

prep() {    # prep DIR: the ROM, the boot table and the USB ROM a run reads from its working directory
    mkdir -p "$1/build"
    cp "$ROMDIR/rom.hex" "$ROMDIR/cfg.hex" "$1/build/"
    cp "$root/third_party/usb_hid_host/src/usb_hid_host_rom.hex" "$1/"
}
case "$cmd" in
build)
    make -C "$M" VL_J="${VL_J:-8}" B=bR bR/obj_dir/Vtb_pc_soc DEFINES="$REC_DEFINES" VL_EXTRA="$VLX" > "$M/bR.log" 2>&1 || { tail -n 30 "$M/bR/verilator.log"; exit 2; }
    make -C "$M" VL_J="${VL_J:-8}" B=bP bP/obj_dir/Vtb_pc_soc DEFINES="$REP_DEFINES" VL_EXTRA="$VLX" > "$M/bP.log" 2>&1 || { tail -n 30 "$M/bP/verilator.log"; exit 2; }
    echo "built $M/bR/obj_dir/Vtb_pc_soc $M/bP/obj_dir/Vtb_pc_soc" ;;
record)
    n=$1; img=$(readlink -f "$2"); shift 2; d="$RUNS/$n"
    [ -e "$d/rec.zst" ] && { echo "$d/rec.zst exists"; exit 1; }
    prep "$d"; cd "$d" || exit 1
    exec "$M/bR/obj_dir/Vtb_pc_soc" +record=rec.zst +sd_file="$img" +sd_quiet +max_cycles="$MAXC" "$@" > rec.log 2>&1 ;;
replay)
    n=$1; shift; d="$RUNS/$n"
    mkdir -p "$d/rp"; prep "$d/rp"; cd "$d/rp" || exit 1
    exec "$M/bP/obj_dir/Vtb_pc_soc" +replay=../rec.zst +diff_report=../report.txt +sd_file="$(grep -ao 'sd\] reading blocks from [^ ]*' ../rec.log | head -n 1 | awk '{print $5}')" \
        +sd_quiet +max_cycles=100000000000 "$@" > ../rep.log 2>&1 ;;
both)
    n=$1; img=$(readlink -f "$2"); shift 2; d="$RUNS/$n"
    [ -e "$d/rec.zst" ] && { echo "$d/rec.zst exists"; exit 1; }
    prep "$d"; mkdir -p "$d/rp"; prep "$d/rp"
    ( cd "$d" && exec "$M/bR/obj_dir/Vtb_pc_soc" +record=rec.zst +sd_file="$img" +sd_quiet +max_cycles="$MAXC" "$@" > rec.log 2>&1 ) &
    echo $! > "$d/rec.pid"
    until [ -s "$d/rec.zst" ]; do sleep 1; done
    ( cd "$d/rp" && exec "$M/bP/obj_dir/Vtb_pc_soc" +replay=../rec.zst +replay_follow +diff_report=../report.txt +sd_file="$img" \
        +sd_quiet +max_cycles=100000000000 > ../rep.log 2>&1 ) &
    echo $! > "$d/rep.pid"
    echo "record pid $(cat "$d/rec.pid"), replay pid $(cat "$d/rep.pid"): $d" ;;
*)
    sed -n '2,20p' "$0"; exit 1 ;;
esac
