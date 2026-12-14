#!/usr/bin/env bash
# Seed sweep of tools/lockstep/gen/win16.py (Win16 far CALL / RETF n programs) through lsrun.sh, in chunks:
#   tools/core3/w16_sweep.sh OUTDIR FIRST LAST JOBS [GEN ARGS...]      (DEFINES / B / STALL / PLUSARGS as lsrun.sh)
# JSEED: +jseed for every chunk; JSEED=auto: a new jitter seed per chunk (the chunk's first seed). MIG=auto: +mig_stall
# 0 / 10 / 30 by chunk; JPCT=auto: +jpct 25 / 50 / 10 by chunk. Work directories of matching programs are deleted (KEEP=1 keeps them); OUTDIR/raw.txt has one
# line per program. GEN=tlbrace: tools/lockstep/gen/tlbrace.py instead (default win16).
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
out=$(mkdir -p "$1" && readlink -f "$1"); first=$2; last=$3; J=$4; shift 4
C=${CHUNK:-$J}
mkdir -p "$out/gen"; cd "$root"
touch "$out/raw.txt"
js0=${JSEED:-}; mg0=${MIG:-}; pa0=${PLUSARGS:-}
for s0 in $(seq "$first" "$C" "$last"); do
    s1=$((s0 + C - 1)); [ $s1 -gt "$last" ] && s1=$last
    L=()
    for s in $(seq "$s0" "$s1"); do
        python3 "tools/lockstep/gen/${GEN:-win16}.py" "$out/gen/w16_$s.S" --seed "$s" "$@" > /dev/null
        L+=("$out/gen/w16_$s.S:pm32")
    done
    js=$js0; [ "$js0" = auto ] && js=$s0
    pa=$pa0; [ "$mg0" = auto ] && pa="$pa0 +mig_stall=$(( (s0 / C) % 3 == 0 ? 0 : (s0 / C) % 3 == 1 ? 10 : 30 ))"
    [ "${JPCT:-}" = auto ] && pa="$pa +jpct=$(( (s0 / C / 3) % 3 == 0 ? 25 : (s0 / C / 3) % 3 == 1 ? 50 : 10 ))"
    JSEED="$js" PLUSARGS="$pa" bash tools/core3/lsrun.sh -j "$J" -w "$out/w" pm32 "${L[@]}" > "$out/chunk.txt"
    sed "s/\$/ {jseed=$js $pa}/" "$out/chunk.txt" >> "$out/raw.txt"
    if [ -z "${KEEP:-}" ]; then
        grep ': MATCH' "$out/chunk.txt" | sed 's/ (.*//' | while read -r p; do rm -rf "$out/w/$p"; done
    fi
    echo "seeds $s0-$s1 (jseed $js$pa): $(grep -c ': MATCH' "$out/raw.txt") of $(wc -l < "$out/raw.txt") MATCH"
done
echo "$(grep -c ': MATCH' "$out/raw.txt") of $(wc -l < "$out/raw.txt") MATCH"
echo SWEEP_DONE
