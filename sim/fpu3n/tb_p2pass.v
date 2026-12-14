// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_dp, pass by pass (docs/CORE3_FPU.md, phase 2): every pass the rare-case sequences make, from the bit-exact
// model (tools/fpu3n/p2model.py --trace FILE: the pass word, the operands, the expected output), issued as fpu3n_ex
// would - one a cycle with random gaps, an adder-path pass never 2 cycles after a MUL - and matched by tag.
//   build: Verilator --binary -j 4 --top-module tb_p2pass sim/fpu3n/tb_p2pass.v hw/rtl/fpu3/fpu3n_dp.v
//   obj_dir/Vtb_p2pass +passes=FILE [+seed=N] [+gap=PERCENT] [+maxfail=N]
`timescale 1ns/1ps
module tb_p2pass;
reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

reg         i_v = 0, i_mul, i_rnd, i_raw, i_fin, i_rndi, i_nsw, i_int, i_cmp, i_cvt, i_zk, i_sa, i_az, i_sb, i_bz;
reg  [1:0]  i_fmt;
reg  [11:0] i_cw;
reg  signed [19:0] i_ea, i_eb;
reg  [66:0] i_ma;
reg  [63:0] i_mb;
reg  [7:0]  i_tag;
wire        o_v, o_wr, o_c1, o_ccw, o_s, pre_v, busy;
wire [7:0]  o_tag, pre_tag;
wire [79:0] o_r;
wire [5:0]  o_exc;
wire [2:0]  o_cc;
wire signed [19:0] o_e;
wire [66:0] o_m;
fpu3n_dp #(.TW(8)) dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .in_v(i_v), .in_mul(i_mul), .in_rnd(i_rnd),
    .in_raw(i_raw), .in_fin(i_fin), .in_rndi(i_rndi), .in_nsw(i_nsw), .in_int(i_int), .in_cmp(i_cmp), .in_cvt(i_cvt),
    .in_zk(i_zk), .in_sp(3'd0), .in_spg(1'b0), .in_fmt(i_fmt), .in_cw(i_cw), .in_sa(i_sa), .in_ea(i_ea), .in_ma(i_ma), .in_az(i_az), .in_sb(i_sb),
    .in_eb(i_eb), .in_mb(i_mb), .in_bz(i_bz), .in_tag(i_tag), .pipe_busy(busy), .out_v(o_v),
    .out_tag(o_tag), .out_r(o_r), .out_wr(o_wr), .out_exc(o_exc), .out_c1(o_c1), .out_cc(o_cc), .out_ccw(o_ccw),
    .out_s(o_s), .out_e(o_e), .out_m(o_m), .pre_v(pre_v), .pre_tag(pre_tag));

// expected outputs by tag (at most 7 passes in flight)
reg  [1:0]  x_kind [0:255];
reg  [79:0] x_1 [0:255];
reg  [19:0] x_2 [0:255];
reg  [66:0] x_3 [0:255];
reg         x_4 [0:255];
reg         x_pend [0:255];
reg  [27:0] x_w [0:255];
integer     x_line [0:255];
integer nfail = 0, maxfail, nchk = 0, line = 0, seed, gap, npre = 0;
integer nk [0:3];
reg [7:0] prev_pre_tag [0:1];
reg       prev_pre [0:1];

always @(posedge clk) if (rst_n) begin : chk
    reg bad;
    // pre_v: the result of pre_tag leaves on out_v exactly two cycles later
    prev_pre[1] <= prev_pre[0]; prev_pre_tag[1] <= prev_pre_tag[0];
    prev_pre[0] <= pre_v; prev_pre_tag[0] <= pre_tag;
    if (prev_pre[1] && !(o_v && o_tag == prev_pre_tag[1])) begin
        npre = npre + 1;
        if (npre <= 5) $display("PRE: tag %0d announced, out_v %b tag %0d", prev_pre_tag[1], o_v, o_tag);
    end
    if (o_v) begin
        if (!x_pend[o_tag]) begin
            nfail = nfail + 1; $display("UNEXPECTED result tag %0d", o_tag);
        end else begin
            x_pend[o_tag] <= 1'b0;
            nchk = nchk + 1;
            nk[x_kind[o_tag]] = nk[x_kind[o_tag]] + 1;
            case (x_kind[o_tag])
            2'd0: bad = o_wr !== x_2[o_tag][0] || o_exc !== x_3[o_tag][5:0] || o_c1 !== x_4[o_tag] ||
                        (o_wr && o_r !== x_1[o_tag]);
            2'd1: bad = o_s !== x_1[o_tag][0] || o_m !== x_3[o_tag] || (o_m != 67'd0 && o_e !== x_2[o_tag]);
            2'd2: bad = o_cc !== x_1[o_tag][2:0] || o_ccw !== 1'b1;
            default: bad = o_wr !== x_2[o_tag][0] || o_exc[0] !== x_3[o_tag][0] ||
                           (o_wr && o_r[63:0] !== x_1[o_tag][63:0]);
            endcase
            if (bad) begin
                nfail = nfail + 1;
                if (nfail <= maxfail)
                    $display("FAIL line %0d kind %0d w %h: got r %h wr %b exc %b c1 %b cc %b s %b e %h m %h; want %h %h %h %b",
                             x_line[o_tag], x_kind[o_tag], x_w[o_tag], o_r, o_wr, o_exc, o_c1, o_cc, o_s, o_e, o_m,
                             x_1[o_tag], x_2[o_tag], x_3[o_tag], x_4[o_tag]);
            end
        end
    end
end

integer fd, rc, k, t;
reg [27:0] w;
reg [19:0] ea, eb, sc, e2;
reg [66:0] ma, x3;
reg [63:0] mb;
reg [79:0] x1;
reg [3:0]  kind, x4;
reg [1:0]  mulh;                                // a MUL issued 1 / 2 cycles ago
reg [1023:0] fname;
initial begin
    if (!$value$plusargs("passes=%s", fname)) begin $display("need +passes=FILE"); $finish; end
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("gap=%d", gap)) gap = 30;
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 20;
    for (k = 0; k < 256; k = k + 1) x_pend[k] = 1'b0;
    for (k = 0; k < 4; k = k + 1) nk[k] = 0;
    prev_pre[0] = 0; prev_pre[1] = 0;
    fd = $fopen(fname, "r");
    if (fd == 0) begin $display("cannot open the passes file"); $finish; end
    i_tag = 0; mulh = 2'b00;
    repeat (3) @(posedge clk);
    rst_n = 1;
    rc = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h\n", w, ea, ma, eb, mb, sc, kind, x1, e2, x3, x4);
    while (rc == 11) begin
        @(negedge clk);
        i_v = 0;
        // an adder-path pass may not issue 2 cycles after a MUL (their results would meet in R); random gaps
        if ((($random(seed) & 32'h7FFF_FFFF) % 100) >= gap && !(w[0] == 1'b0 && mulh[1]) && !x_pend[i_tag]) begin
            i_v = 1;
            i_mul = w[0]; i_rnd = w[1]; i_raw = w[2]; i_fin = w[3]; i_rndi = w[4]; i_nsw = w[5]; i_int = w[6];
            i_cmp = w[7]; i_cvt = w[8]; i_zk = w[9]; i_fmt = w[11:10]; i_cw = w[23:12]; i_sa = w[24]; i_az = w[25];
            i_sb = w[26]; i_bz = w[27];
            i_ea = ea + sc; i_ma = ma; i_eb = eb; i_mb = mb;   // (SCALE: the sequencer adds the scale)
            x_kind[i_tag] = kind[1:0]; x_1[i_tag] = x1; x_2[i_tag] = e2; x_3[i_tag] = x3; x_4[i_tag] = x4[0];
            x_pend[i_tag] = 1'b1; x_w[i_tag] = w; x_line[i_tag] = line;
            line = line + 1;
            rc = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h\n", w, ea, ma, eb, mb, sc, kind, x1, e2, x3, x4);
        end
        @(posedge clk);
        #1;
        mulh = { mulh[0], i_v && i_mul };
        if (i_v) i_tag = i_tag + 8'd1;
    end
    @(negedge clk); i_v = 0;
    repeat (20) @(posedge clk);
    for (k = 0; k < 256; k = k + 1) if (x_pend[k]) begin nfail = nfail + 1; $display("LOST tag %0d", k); end
    nfail = nfail + npre;
    $display("%0d passes (rounded %0d, unrounded %0d, compare %0d, INT %0d), %0d failures", nchk, nk[0], nk[1], nk[2],
             nk[3], nfail);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end

endmodule
