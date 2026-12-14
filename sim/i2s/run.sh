#!/bin/bash
# sim/i2s/run.sh [out dir]: tb_i2s_tx in several clock / format settings, then mutants of i2s_tx.v that must fail.
# Output (the compiled sims, the mutant sources) in <out dir> (default sim/i2s/build). Exit 0 = all as expected.
set -u
cd "$(dirname "$0")/../.."
O=${1:-sim/i2s/build}; mkdir -p "$O"
rc=0

run() {     # run <name> <i2s_tx source> <iverilog -P settings...>; prints the PASS / FAILED line
    local n=$1 src=$2; shift 2
    local p=() a; for a in "$@"; do p+=(-P "tb_i2s_tx.$a"); done
    iverilog -g2005 "${p[@]}" -o "$O/$n.vvp" sim/i2s/tb_i2s_tx.v "$src" || { echo "$n: COMPILE ERROR"; return 2; }
    vvp -n "$O/$n.vvp" | grep -E "^(PASS|FAILED)" | tail -1
}

echo "== settings"
for cfg in "SYS_PS=11111" "SYS_PS=13333" "SYS_PS=10000" "SYS_PS=10526 JITTER=0" \
           "SYS_PS=11111 BITS=16" "SYS_PS=11111 MCLK_FS=384 MCLK_PS=54340" "SYS_PS=11765 MCLK_FS=512 MCLK_PS=40755 BITS=20"; do
    out=$(run "cfg" hw/rtl/port/i2s_tx.v $cfg)
    echo "  [$cfg] $out"
    grep -q '^PASS' <<< "$out" || rc=1
done

echo "== mutants (each must FAIL)"
mut() {     # mut <name> <sed expression>
    local n=$1 e=$2
    sed "$e" hw/rtl/port/i2s_tx.v > "$O/mut_$n.v"
    if cmp -s hw/rtl/port/i2s_tx.v "$O/mut_$n.v"; then echo "  $n: the mutation did not apply"; rc=1; return; fi
    out=$(run "mut_$n" "$O/mut_$n.v" SYS_PS=11111)
    echo "  $n: $out"
    grep -q '^FAILED' <<< "$out" || { echo "  $n: SURVIVED"; rc=1; }
}
mut swap_lr      's/sh   <= bn\[5\] ? word_r\[23 -: BITS\] : word_l\[23 -: BITS\];/sh   <= bn[5] ? word_l[23 -: BITS] : word_r[23 -: BITS];/'
mut lrck_inv     's/lrck <= bn\[5\];/lrck <= !bn[5];/'
mut no_delay_bit 's/lrck <= bn\[5\];/lrck <= bn[5] ^ (bn[4:0] == 5'"'"'d0);/'
mut lsb_first    's/sdin <= sh\[BITS-1\];/sdin <= sh[0];/; s/sh   <= { sh\[BITS-2:0\], 1'"'"'b0 };/sh   <= { 1'"'"'b0, sh[BITS-1:1] };/'
mut point_sample 's/acc_l <= ((bn == 6'"'"'d0)  ? 22'"'"'sd0 : acc_l) + xl22;/acc_l <= xl22 <<< 6;/; s/acc_r <= ((bn == 6'"'"'d32) ? 22'"'"'sd0 : acc_r) + xr22;/acc_r <= xr22 <<< 6;/'
mut sclk_edge    's/if (ph == DIV \/ 2) sclk <= 1'"'"'b1;/if (ph == 1) sclk <= 1'"'"'b1;/'
mut no_copy      's/x_l <= hold_l; x_r <= hold_r;/x_r <= hold_r;/'

[ $rc = 0 ] && echo "ALL OK" || echo "SOMETHING WRONG"
exit $rc
