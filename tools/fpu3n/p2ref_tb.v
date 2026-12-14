// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Reference results for the phase 2 model (tools/fpu3n/p2model.py, docs/CORE3_FPU.md "Phase 2"): reads request
// vectors, runs each one alone through fpu3n_ex (the as-built FPU3N execution unit, slow mode included) and, for ops
// 0-10, through fpu_arith (core 2's arithmetic), and writes both results.
//   vector line (hex): op a b cw fmt den scale(18 bits)
//   result line (hex): idx | ex: r wr exc c1 cc ccw q qrnd | ar: r wr exc c1 q qrnd   (ar fields are 0 for ops > 10)
// Build: tools/fpu3n/p2run.sh, or
//   (Verilator 5) --binary -j 4 --top-module p2ref_tb -Wno-fatal tools/fpu3n/p2ref_tb.v hw/rtl/fpu/fpu_arith.v \
//       hw/rtl/fpu3/fpu3n_div.v hw/rtl/fpu3/fpu3n_dp.v hw/rtl/fpu3/fpu3n_ex.v
//   obj_dir/Vp2ref_tb +vec=<in> +out=<out>
`timescale 1ns/1ps
module p2ref_tb;
reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

reg         r_start = 0;
reg  [3:0]  op;
reg  [79:0] a, b;
reg  [15:0] cw;
reg  [1:0]  fmt, den;
reg  signed [17:0] scale;
wire        r_done, r_wr, r_c1, r_qrnd;
wire [79:0] r_r;
wire [5:0]  r_exc;
wire [63:0] r_q;
fpu_arith u_ref (.clk(clk), .rst_n(rst_n), .start(r_start), .op(op), .scale(scale), .den(den), .a(a), .b(b), .cw(cw),
               .fmt(fmt), .done(r_done), .r(r_r), .wr(r_wr), .exc(r_exc), .c1(r_c1), .q_o(r_q), .qrnd(r_qrnd),
               .p3_i(128'd0));

reg         n_v = 0;
reg  [4:0]  n_op;
reg  [79:0] n_a, n_b;
reg  [11:0] n_cw;
reg  [1:0]  n_fmt, n_den;
reg  signed [17:0] n_scale;
reg  [15:0] n_tag;
wire        rdy, rdy2, rdy3, idle, o_v, o_wr, o_c1, o_ccw, o_qrnd, pre_v;
wire [15:0] o_tag, pre_tag;
wire [79:0] o_r;
wire [5:0]  o_exc;
wire [2:0]  o_cc;
wire [63:0] o_q;
fpu3n_ex #(.TW(16)) dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .in_v(n_v), .in_op(n_op), .in_a(n_a), .in_b(n_b),
    .in_cw(n_cw), .in_fmt(n_fmt), .in_den(n_den), .in_scale(n_scale), .in_tag(n_tag), .rdy_add(rdy), .rdy_mul(rdy2),
    .rdy_it(rdy3), .idle(idle), .out_v(o_v), .out_tag(o_tag), .out_r(o_r), .out_wr(o_wr), .out_exc(o_exc), .out_c1(o_c1),
    .out_cc(o_cc), .out_ccw(o_ccw), .out_q(o_q), .out_qrnd(o_qrnd), .pre_v(pre_v), .pre_tag(pre_tag));

integer fi, fo, rc, idx, t;
reg [8*256-1:0] vfile, ofile;
reg [7:0]  v_op;
reg [79:0] v_a, v_b;
reg [15:0] v_cw;
reg [3:0]  v_fmt, v_den;
reg [19:0] v_sc;
reg [79:0] e_r; reg e_wr, e_c1, e_ccw, e_qr; reg [5:0] e_exc; reg [2:0] e_cc; reg [63:0] e_q;
initial begin
    if (!$value$plusargs("vec=%s", vfile)) begin $display("need +vec="); $finish; end
    if (!$value$plusargs("out=%s", ofile)) begin $display("need +out="); $finish; end
    fi = $fopen(vfile, "r"); fo = $fopen(ofile, "w");
    repeat (3) @(posedge clk);
    rst_n = 1;
    repeat (2) @(posedge clk);
    idx = 0;
    while (!$feof(fi)) begin
        rc = $fscanf(fi, "%h %h %h %h %h %h %h\n", v_op, v_a, v_b, v_cw, v_fmt, v_den, v_sc);
        if (rc == 7) begin
            // ---- fpu3n_ex
            @(posedge clk);
            n_v <= 1; n_op <= v_op[4:0]; n_a <= v_a; n_b <= v_b; n_cw <= v_cw[11:0]; n_fmt <= v_fmt[1:0];
            n_den <= v_den[1:0]; n_scale <= v_sc[17:0]; n_tag <= idx[15:0];
            @(posedge clk); n_v <= 0;
            t = 0;
            #1;
            while (!o_v && t < 600) begin @(posedge clk); #1; t = t + 1; end
            e_r = o_r; e_wr = o_wr; e_exc = o_exc; e_c1 = o_c1; e_cc = o_cc; e_ccw = o_ccw; e_q = o_q; e_qr = o_qrnd;
            if (!o_v) begin e_r = 80'hDEAD; e_wr = 1'bx; end
            while (!idle) @(posedge clk);
            // ---- fpu_arith (ops 0..10)
            if (v_op <= 8'd10) begin
                op = v_op[3:0]; a = v_a; b = v_b; cw = v_cw; fmt = v_fmt[1:0]; den = v_den[1:0]; scale = v_sc[17:0];
                @(posedge clk) r_start <= 1;
                @(posedge clk) r_start <= 0;
                while (!r_done) @(posedge clk);
                #1;
                $fdisplay(fo, "%0d %h %h %h %h %h %h %h %h %h %h %h %h %h %h", idx, e_r, e_wr, e_exc, e_c1, e_cc, e_ccw, e_q, e_qr,
                          r_r, r_wr, r_exc, r_c1, r_q, r_qrnd);
            end else
                $fdisplay(fo, "%0d %h %h %h %h %h %h %h %h 0 0 0 0 0 0", idx, e_r, e_wr, e_exc, e_c1, e_cc, e_ccw, e_q, e_qr);
            idx = idx + 1;
        end
    end
    $fclose(fo);
    $display("p2ref: %0d vectors", idx);
    $finish;
end
endmodule
