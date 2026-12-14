// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n: core 3's x87 unit, FPU3N (docs/CORE3_FPU.md): the control half fpu3n_ctl (microcode, stack, CPU interface)
// over the execution unit fpu3n_ex. The same ports as fpu3 / fpu.
module fpu3n (
    input               clk,
    input               rst_n,
    input               start,
    input               abort,
    input       [10:0]  opcode,
    input               op16,
    input               pm,
    input       [31:0]  ip,
    input       [15:0]  cs,
    input       [31:0]  dp,
    input       [15:0]  ds,
    input       [31:0]  din,
    input               din_valid,
    output      [31:0]  dout,
    output              out_valid,
    output              out_word,
    output              out_skip,
    input               dout_ack,
    output              busy,
    output              busy_run,
    output              idle,
    output              ax_we,
    output      [15:0]  ax,
    output              ferr,
    output      [15:0]  status,
    output      [15:0]  control,
    output              unimpl
);
localparam TW = 4;
wire          pre_v;
wire [3:0]    pre_tag;
wire          kill, in_v, rdy_add, rdy_mul, rdy_it, ex_idle, out_v, out_wr, out_c1, out_ccw, out_qrnd;
wire [4:0]    in_op;
wire [79:0]   in_a, in_b, out_r;
wire [11:0]   in_cw;
wire [1:0]    in_fmt, in_den;
wire signed [17:0] in_scale;
wire [TW-1:0] in_tag, out_tag;
wire [5:0]    out_exc;
wire [2:0]    out_cc;
wire [63:0]   out_q;

fpu3n_ctl #(.TW(TW)) ctl (
    .clk(clk), .rst_n(rst_n), .start(start), .abort(abort), .opcode(opcode), .op16(op16), .pm(pm), .ip(ip), .cs(cs),
    .dp(dp), .ds(ds), .din(din), .din_valid(din_valid), .dout(dout), .out_valid(out_valid), .out_word(out_word),
    .out_skip(out_skip), .dout_ack(dout_ack), .busy(busy), .busy_run(busy_run), .idle(idle), .ax_we(ax_we), .ax(ax),
    .ferr(ferr), .status(status), .control(control), .unimpl(unimpl),
    .ex_kill(kill), .ex_in_v(in_v), .ex_in_op(in_op), .ex_in_a(in_a), .ex_in_b(in_b), .ex_in_cw(in_cw),
    .ex_in_fmt(in_fmt), .ex_in_den(in_den), .ex_in_scale(in_scale), .ex_in_tag(in_tag),
    .ex_rdy_add(rdy_add), .ex_rdy_mul(rdy_mul), .ex_rdy_it(rdy_it), .ex_idle(ex_idle), .ex_out_v(out_v),
    .ex_out_tag(out_tag), .ex_out_r(out_r), .ex_out_wr(out_wr), .ex_out_exc(out_exc), .ex_out_c1(out_c1),
    .ex_out_cc(out_cc), .ex_out_ccw(out_ccw), .ex_out_q(out_q), .ex_out_qrnd(out_qrnd),
    .ex_pre_v(pre_v), .ex_pre_tag(pre_tag));

fpu3n_ex #(.TW(TW)) ex (
    .clk(clk), .rst_n(rst_n), .kill(kill), .in_v(in_v), .in_op(in_op), .in_a(in_a), .in_b(in_b), .in_cw(in_cw),
    .in_fmt(in_fmt), .in_den(in_den), .in_scale(in_scale), .in_tag(in_tag), .rdy_add(rdy_add), .rdy_mul(rdy_mul),
    .rdy_it(rdy_it), .idle(ex_idle), .out_v(out_v), .out_tag(out_tag), .out_r(out_r), .out_wr(out_wr),
    .out_exc(out_exc), .out_c1(out_c1), .out_cc(out_cc), .out_ccw(out_ccw), .out_q(out_q), .out_qrnd(out_qrnd),
    .pre_v(pre_v), .pre_tag(pre_tag));
endmodule
