#!/bin/sh
# 85 MHz margin rewrites against their previous copies (in this directory, *_old.v; opl3 from git <BASE>):
#   sim/margin/run.sh [out dir] [BASE commit for opl3, default newcore]
# tb_asvga_eq: asvga start_offset; tb_ide_chs_eq: ide_sd CHS -> LBA; opl3: tb_opl3 on every gen_tests.py script, the
# samples of the old and new opl3.v equal (bit for bit).
cd "$(dirname "$0")" || exit 1
O=${1:-build}; BASE=${2:-newcore}; mkdir -p "$O"; fail=0
V="verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing"
$V --top-module tb_asvga_eq -Mdir $O/asvga tb_asvga_eq.v asvga_old.v ../../hw/rtl/port/asvga.v > $O/asvga.log 2>&1 &&
    $O/asvga/Vtb_asvga_eq | grep -E "errors|RESULT" | tee $O/asvga.out; grep -q "RESULT: PASS" $O/asvga.out || fail=1
$V --top-module tb_ide_chs_eq -Mdir $O/ide tb_ide_chs_eq.v ide_sd_old.v ../../hw/rtl/port/ide_sd.v ../../hw/rtl/port/sd_host.v \
    > $O/ide.log 2>&1 && $O/ide/Vtb_ide_chs_eq | grep -E "seeks|RESULT" | tee $O/ide.out; grep -q "RESULT: PASS" $O/ide.out || fail=1
git show "$BASE":hw/rtl/port/opl3.v > $O/opl3_old.v && python3 ../opl3/gen_tests.py $O > /dev/null || fail=1
for v in old new; do R=../../hw/rtl/port/opl3.v; [ $v = old ] && R=$O/opl3_old.v
    $V --top-module tb_opl3 -Mdir $O/opl3_$v ../opl3/tb_opl3.v $R > $O/opl3_$v.log 2>&1 || fail=1; done
for t in waves env fb lfo rhythm all9 all18 4op stereo fuzz1 fuzz2 fuzz3; do
    for v in old new; do $O/opl3_$v/Vtb_opl3 +cmd=$O/$t.txt +out=$O/$t.$v > /dev/null; done
    if cmp -s $O/$t.old $O/$t.new; then echo "opl3 $t: equal ($(wc -l < $O/$t.new) samples)"; else echo "opl3 $t: DIFFERENT"; fail=1; fi
done
if [ $fail = 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
