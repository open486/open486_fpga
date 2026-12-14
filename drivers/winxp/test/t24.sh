#!/bin/bash
# T2.4 (spec 4.3) on a VM that already runs our driver (left by qemu_p1.sh): one step per call, screenshots to check.
#   t24.sh WORK NAME OS STEP     STEP = bsod | after | shutdown | f8 | key K... | shot TAG
set -u
W=$(cd "$1" && pwd); N=$2; OS=$3; STEP=$4; shift 4
T=$(cd "$(dirname "$0")" && pwd)
MON="python3 -I $T/qmon.py $W/$N.sock"
logon() { [ "$OS" = w2k ] && $MON "key alt-p" "sleep 1" "key end" "key backspace" "key backspace" "key backspace" "key kp_enter"; true; }
e9mark() { echo "=== t24 $1 ===" >> "$W/$N.t24.txt"; wc -l < "$W/$N.e9.txt" >> "$W/$N.t24.txt"; }
case "$STEP" in
bsod)       # arm CrashOnCtrlScroll (needs a restart), restart, log on, Right Ctrl + Scroll Lock twice
    $MON "key meta_l-r" "sleep 2" "type D:\\BSOD.CMD\n"
    sleep 110; logon; sleep 40
    $MON "shot ${N}_t24_armed"
    e9mark bsod
    $MON "key ctrl_r-scroll_lock" "sleep 0.3" "key ctrl_r-scroll_lock" "sleep 15" "shot ${N}_t24_bsod" ;;
after)      # hard reset (AutoReboot is off), boot normally, log on
    e9mark reset
    $MON "system_reset"; sleep 110; logon; sleep 40
    $MON "shot ${N}_t24_after" ;;
shutdown)   # Start, Shut Down, Enter on the default choice ("Turn Off" on XP is the 'u' button)
    e9mark shutdown
    if [ "$OS" = xp ]; then $MON "key ctrl-esc" "sleep 2" "key u" "sleep 3" "key u"
    else $MON "key ctrl-esc" "sleep 2" "key u" "sleep 3" "key ret"; fi
    sleep 60; $MON "shot ${N}_t24_off" ;;
f8)         # reset and hold F8 through the loader, show the advanced boot menu
    e9mark f8
    $MON "system_reset"
    for i in $(seq 1 40); do $MON "key f8"; sleep 0.25; done
    sleep 3; $MON "shot ${N}_t24_menu" ;;
key)        # send keys, then a screenshot
    for k in "$@"; do $MON "key $k"; sleep 0.5; done
    sleep 2; $MON "shot ${N}_t24_key" ;;
shot)       $MON "shot ${N}_t24_$1" ;;
esac
