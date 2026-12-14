#!/usr/bin/env python3
"""End-to-end check of fpu3n_div (sim only): write a copy of fpu3n_dp.v whose radix-2 loop (S_IT / S_IE0) is
replaced by fpu3n_div through the decided port, for sim/fpu3/tb_arith_diff.v with -DDUT=fpu3n_dp.
    mkdp.py REPO OUT.v"""
import sys
repo, out = sys.argv[1], sys.argv[2]
s = open(repo + '/hw/rtl/fpu3/fpu3n_dp.v').read()

def rep(a, b):
    global s
    assert s.count(a) == 1, a
    s = s.replace(a, b)

old_it = s[s.index('        S_IT: begin\n            if (dv_sq) begin'):s.index('        S_IE: begin : ie_blk')]
rep(old_it, '''        S_IT: if (xd_done) begin
            dv_q <= xd_q; ie_rnd <= xd_rnd;
            dv_rem <= (w_op == OP_PREM || w_op == OP_PREM1) ? { 5'd0, xd_rem } : { 69'd0, xd_stk };
            ss <= S_IE;
        end
''')
rep('reg         ie_rnd;', '''reg         ie_rnd;
// ---- fpu3n_div in place of the radix-2 loop (sim copy)
reg         xd_busy;
wire        xd_start = ss == S_IT && !xd_busy;
wire        xd_done, xd_stk, xd_rnd;
wire [67:0] xd_q;
wire [64:0] xd_rem;
always @(posedge clk) xd_busy <= rst_n && !kill && !kill_slow && (xd_start || (xd_busy && !xd_done));
fpu3n_div u_xdiv (.clk(clk), .rst_n(rst_n), .kill(kill || kill_slow), .start(xd_start),
    .op(w_op == OP_DIV ? 2'd0 : w_op == OP_SQRT ? 2'd1 : w_op == OP_PREM ? 2'd2 : 2'd3),
    .na(w_na), .nb(w_nb), .xa0(w_xa[0]), .nq((w_op == OP_PREM || w_op == OP_PREM1) ? w_scale[6:0] + 7'd1 : 7'd68),
    .done(xd_done), .q(xd_q), .stk(xd_stk), .rem(xd_rem), .rnd(xd_rnd));''')
open(out, 'w').write(s)
