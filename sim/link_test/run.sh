#!/usr/bin/env bash
# PCI link test: the host script against both chips' RTL (iverilog). A good link must pass; each fault must be reported.
# The cases are independent and run side by side (JOBS at a time, default: half the CPUs).
cd "$(dirname "$0")" || exit 1
R=../../hw; mkdir -p build
build() { iverilog -g2005-sv -Wall -Wno-timescale -P tb.T="$1" -o "build/tb_$1" tb_link_test.v $R/link_test/lt_pattern.v $R/link_test/lt_bridge.v \
          $R/link_test/lt_arty_core.v $R/rtl/port/uart_rx.v $R/rtl/port/uart_tx.v; }
build 20000 && build 10000 || exit 1
JOBS=${JOBS:-$(( ($(nproc) + 1) / 2 ))}
names=()
t() {   # name, period, exit code, text expected, plusargs... (loop*: the script's --loopback)
    names+=("$1"); rm -f "build/$1.res"
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
    one "$@" > "build/$1.res" 2>&1 &
}
one() {
    local n=$1 T=$2 rc=$3 want=$4; shift 4
    local p=build/$n; rm -f $p.in $p.out; mkfifo $p.in $p.out
    local lb=; [[ $n = loop* ]] && lb=--loopback
    vvp -n build/tb_$T +pipe=$p "$@" > $p.vvp 2>&1 & local v=$!
    timeout 900 ../../tools/link_test.py $lb --sim $p --dwell 2e-5 --soak 1e-3 > $p.log 2>&1; local got=$?
    wait $v
    if [ $got = $rc ] && grep -q -- "$want" $p.log; then echo "ok    $n"; else echo "WRONG $n (exit $got, expected $rc: '$want')"; fi
    sed 's/^/      /' $p.log
}
t good      20000 0 '^PASS'
t slowedge  20000 1 'below 50%'                      +bad=9500
t noeye     10000 1 'no working phase'               +bad=9900
t swapped   20000 1 'bridge d0 .*high alone: d1 high' +swap
t open      20000 1 'Arty d3 .*high alone: - high'   +open=3
t nobridge  20000 2 'no answer from the bridge'      +dead
t loop      20000 0 '^PASS (loopback)'               +loop
t loopslow  20000 1 'below 50%'                      +loop +bad=9500
t loopnoeye 10000 1 'no working phase'               +loop +bad=9900
t loopswap  20000 1 'IO26->IO4 .*high alone: IO5 hi' +loop +swap
t loopopen  20000 1 'IO29->IO7 .*high alone: - high' +loop +open=3
t loopnoclk 20000 2 'no clock from the jumper'       +loop +dead
t loopunlock 20000 1 'lost lock with all lanes'     +loop +unlock
wait
bad=0
for n in "${names[@]}"; do cat "build/$n.res"; grep -q '^ok ' "build/$n.res" || bad=1; done
[ $bad = 0 ] && echo "ALL OK" || echo "FAILED"
exit $bad
