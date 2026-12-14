#!/usr/bin/env bash
# core 2 regression: every directed test, then random programs (5 seeds x 8 modes)
cd "$(dirname "$(readlink -f "$0")")/../.."      # (the tree it lives in: run it from a snapshot copy)
export DEFINES="$1"; out=$2; mkdir -p $out
for f in tools/lockstep/directed/*.S; do
  head -1 "$f" | grep -q "^# Self-checking simulation test" && continue    # (not lockstep: ms_irq_pm, ms_irq_modes)
  m=$(grep -o -m1 "run.sh [^ ]*\.S [a-z0-9]*" $f | awk '{print $3}'); m=${m:-pm32}
  r=$(tools/lockstep/run.sh $f $m 2>&1 | grep -v '^ ' | head -1)
  echo "$(basename $f) $m: ${r:0:150}"
done
for mode in real pm32 pm32p sys ring3 task v86 pm16 smc; do
  tools/lockstep/batch.sh $mode 1 5 $out/$mode
done
echo REG_DONE
