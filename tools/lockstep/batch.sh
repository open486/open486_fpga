#!/usr/bin/env bash
# Run a range of generated programs through the lockstep checker.
#   tools/lockstep/batch.sh MODE FIRST LAST OUTDIR [COUNT]
# MODE: real | pm32 | pm32p | sys | ring3 | task | v86 | pm16 | smc | sweep. DEFINES (environment) selects RTL options, e.g.
#   DEFINES=OWN_TLB tools/lockstep/batch.sh pm32p 1 20 /tmp/ls
# One line per program: "<mode> <seed>: MATCH ..." or the first divergence.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
mode=$1; first=$2; last=$3; out=$4; count=${5:-3000}
mkdir -p "$out"
for s in $(seq "$first" "$last"); do
    f="$out/${mode}_${s}.S"
    python3 "$root/tools/lockstep/gen_rand.py" "$f" --seed "$s" --count "$count" --mode "$mode"
    r=$("$root/tools/lockstep/run.sh" "$f" "$mode" 2>&1 | grep -v '^ ' | head -1)
    echo "$mode $s: ${r:0:170}"
done
