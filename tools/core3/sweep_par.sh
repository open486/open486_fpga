#!/usr/bin/env bash
# Seed sweep in parallel (like reg_par.sh's generated part):
#   tools/core3/sweep_par.sh OUTDIR FIRST LAST JOBS MODES...      (DEFINES / B as lsrun.sh)
# Runs the seeds in chunks of CHUNK (default 25) per mode; after each chunk the work directories of programs that
# MATCH are deleted (KEEP=1 keeps them). OUTDIR/raw.txt: one line per program; failures keep OUTDIR/w/NAME.
set -u
root="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
out=$(mkdir -p "$1" && readlink -f "$1"); first=$2; last=$3; J=$4; shift 4
C=${CHUNK:-25}
mkdir -p "$out/gen"; cd "$root"
: > "$out/raw.txt"; n=0
for s0 in $(seq "$first" "$C" "$last"); do
    s1=$((s0 + C - 1)); [ $s1 -gt "$last" ] && s1=$last
    L=()
    for mode in "$@"; do
        for s in $(seq "$s0" "$s1"); do
            python3 tools/lockstep/gen_rand.py "$out/gen/${mode}_$s.S" --seed "$s" --count 3000 --mode "$mode" > /dev/null
            L+=("$out/gen/${mode}_$s.S:$mode")
        done
    done
    n=$((n + ${#L[@]}))
    bash tools/core3/lsrun.sh -j "$J" -w "$out/w" pm32 "${L[@]}" > "$out/chunk.txt"
    cat "$out/chunk.txt" >> "$out/raw.txt"
    if [ -z "${KEEP:-}" ]; then
        grep ': MATCH' "$out/chunk.txt" | sed 's/ (.*//' | while read -r p; do rm -rf "$out/w/$p"; done
    fi
    echo "seeds $s0-$s1: $(grep -c ': MATCH' "$out/raw.txt") of $n MATCH"
done
echo "$(grep -c ': MATCH' "$out/raw.txt") of $n MATCH"
echo SWEEP_DONE
