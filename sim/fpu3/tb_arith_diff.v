// fpu3_arith against fpu_arith (core 2's arithmetic) on random operands: every op 0..10 in slow mode, and the ops
// that qualify for fast mode again back to back through the pipeline. Compares r (when written), wr, exc, c1 and, for
// PREM, q / qrnd.
//   iverilog -g2012 -o tb tb_arith_diff.v ../../hw/rtl/fpu/fpu_arith.v ../../hw/rtl/fpu3/fpu3_arith.v
//   vvp tb +n=20000 +seed=1
`timescale 1ns/1ps
module tb_arith_diff;

reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

// ---- reference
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

// ---- new
reg         n_v = 0, n_slow = 0;
reg  [3:0]  n_op;
reg  [79:0] n_a, n_b;
reg  [11:0] n_cw;
reg  [1:0]  n_fmt, n_den;
reg  signed [17:0] n_scale;
reg  [15:0] n_tag;
wire        sbusy, pbusy, o_v, o_wr, o_c1, o_ccw, o_qrnd;
wire [15:0] o_tag;
wire [79:0] o_r;
wire [5:0]  o_exc;
wire [2:0]  o_cc;
wire [63:0] o_q;
`ifndef DUT
`define DUT fpu3_arith
`endif
`DUT dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .kill_slow(1'b0), .in_v(n_v), .in_slow(n_slow), .in_op(n_op), .in_a(n_a),
                .in_b(n_b), .in_sa(n_a), .in_sb(n_b), .in_cw(n_cw), .in_fmt(n_fmt), .in_den(n_den), .in_scale(n_scale), .in_tag(n_tag),
                .sbusy(sbusy), .pipe_busy(pbusy), .out_v(o_v), .out_tag(o_tag), .out_r(o_r), .out_wr(o_wr),
                .out_exc(o_exc), .out_c1(o_c1), .out_cc(o_cc), .out_ccw(o_ccw), .out_q(o_q), .out_qrnd(o_qrnd));

// ---- operand generation
integer seed;
function [79:0] rval(input integer kind);
    reg [14:0] e;
    reg [63:0] m;
    reg s;
    integer k;
    begin
        s = $random(seed);
        m = { $random(seed), $random(seed) };
        k = kind;
        if (k < 0) k = ($random(seed) & 32'h7FFF_FFFF) % 100;
        if (($random(seed) & 3) == 0) m = m & ({64{1'b1}} << (($random(seed) & 32'h7FFF_FFFF) % 64));  // short significands
        if (($random(seed) & 7) == 0) m = m | ({64{1'b1}} >> (($random(seed) & 32'h7FFF_FFFF) % 64));  // long runs of ones
        if (k < 50)      begin e = 15'd16383 + (($random(seed) & 32'h7FFF_FFFF) % 140) - 70; m[63] = 1'b1; end
        else if (k < 60) begin e = $random(seed); if (e == 15'h7FFF) e = 15'h7FFE; if (e == 0) e = 1; m[63] = 1'b1; end
        else if (k < 66) begin e = 15'd0; m[63] = 1'b0; end                                  // denormal
        else if (k < 68) begin e = 15'd0; m[63] = 1'b1; end                                  // pseudo-denormal
        else if (k < 72) begin e = 15'd0; m = 64'd0; end                                     // zero
        else if (k < 75) begin e = 15'h7FFF; m = 64'h8000_0000_0000_0000; end                // inf
        else if (k < 78) begin e = 15'h7FFF; m[63:62] = 2'b11; end                           // qnan
        else if (k < 80) begin e = 15'h7FFF; m[63:62] = 2'b10; if (m[61:0] == 0) m[0] = 1; end // snan
        else if (k < 82) begin e = $random(seed); m[63] = 1'b0; end                          // unnormal / pseudo
        else if (k < 88) begin e = 15'd16383 + (($random(seed) & 32'h7FFF_FFFF) % 16) - 8; m[63] = 1'b1;
                               m[30:0] = 31'd0; end                                         // round-ish
        else if (k < 94) begin e = (($random(seed) & 1) ? 15'd32766 : 15'd1) + (($random(seed) & 32'h7FFF_FFFF) % 40) * ((e[0]) ? 1 : 1);
                               if (e > 15'd32766) e = 15'd32766 - (e - 15'd32766); m[63] = 1'b1; end      // extremes
        else             begin e = 15'd16383 + ((($random(seed) & 1) ? 15'd127 : 15'd1023)) * ((($random(seed) & 1)) ? 1 : -1)
                                   + (($random(seed) & 32'h7FFF_FFFF) % 9) - 4 + ((($random(seed)&1)) ? 0 : (($random(seed) & 32'h7FFF_FFFF) % 70));
                               m[63] = 1'b1; end                                            // single / double edges
        rval = { s, e, m };
    end
endfunction

integer i, n, nfail, nfast, maxfail, nslow;
reg [79:0] exp_r   [0:65535];
reg [5:0]  exp_exc [0:65535];
reg        exp_wr  [0:65535];
reg        exp_c1  [0:65535];
reg        exp_fq  [0:65535];               // fast-qualified
reg [3:0]  v_op    [0:65535];
reg [79:0] v_a     [0:65535];
reg [79:0] v_b     [0:65535];
reg [15:0] v_cw    [0:65535];
reg [1:0]  v_fmt   [0:65535];
reg [1:0]  v_den   [0:65535];
reg [17:0] v_sc    [0:65535];
reg [63:0] exp_q   [0:65535];
reg        exp_qr  [0:65535];
reg        seen    [0:65535];

// a fast-mode candidate as fpu3's issue stage decides it (all exceptions masked, normal operands in the safe range)
function fastok(input [3:0] o, input [79:0] x, input [79:0] y, input [15:0] c, input [1:0] f, input [1:0] d);
    reg nx, ny;
    begin
        nx = x[63] && x[78:64] != 0 && x[78:64] != 15'h7FFF;
        ny = y[63] && y[78:64] != 0 && y[78:64] != 15'h7FFF;
        fastok = 1'b0;
        if (c[5:0] == 6'h3F && d == 2'b00 && (o == 4'd5 || o == 4'd6 || f == 2'd0 || f == 2'd3)) begin
            if (o <= 4'd1)      fastok = nx && ny && x[78:64] >= 15'h0044 && y[78:64] >= 15'h0044 && x[78:64] <= 15'h7FFD && y[78:64] <= 15'h7FFD;
            else if (o == 4'd2) fastok = nx && ny && x[78:64] >= 15'h2000 && y[78:64] >= 15'h2000 && x[78:64] <= 15'h5FFF && y[78:64] <= 15'h5FFF;
            else if (o == 4'd5) fastok = nx && (f == 2'd1 ? (x[78:64] >= 15'h3F81 && x[78:64] <= 15'h407D) :
                                                f == 2'd2 ? (x[78:64] >= 15'h3C01 && x[78:64] <= 15'h43FD) : 1'b1);
            else if (o == 4'd6) fastok = nx && x[78:64] >= 15'h3FFF && x[78:64] <= 15'h403D;
        end
    end
endfunction

task check(input integer k, input [79:0] gr, input gwr, input [5:0] gx, input gc1, input [63:0] gq, input gqr, input fast);
    reg bad;
    begin
        bad = (gwr !== exp_wr[k]) || (gx !== exp_exc[k]) || (gc1 !== exp_c1[k]) || (exp_wr[k] && gr !== exp_r[k]);
        if (!fast && (v_op[k] == 4'd9 || v_op[k] == 4'd10)) bad = bad || gq !== exp_q[k] || gqr !== exp_qr[k];
        if (bad) begin
            nfail = nfail + 1;
            if (nfail <= maxfail)
                $display("FAIL%s #%0d op %0d fmt %0d cw %h den %b sc %0d a %h b %h: got %h wr %b exc %b c1 %b q %h/%b, want %h wr %b exc %b c1 %b q %h/%b",
                         fast ? "(fast)" : "", k, v_op[k], v_fmt[k], v_cw[k], v_den[k], $signed(v_sc[k]), v_a[k], v_b[k],
                         gr, gwr, gx, gc1, gq, gqr, exp_r[k], exp_wr[k], exp_exc[k], exp_c1[k], exp_q[k], exp_qr[k]);
        end
    end
endtask

integer t, iss, gap, cyc, mulc, mulp, sl;
always @(posedge clk) cyc <= cyc + 1;
initial begin cyc = 0; mulc = -10; end
initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("n=%d", n)) n = 5000;
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 20;
    if (n > 65536) n = 65536;
    nfail = 0; nfast = 0; nslow = 0;
    // ---- vectors
    for (i = 0; i < n; i = i + 1) begin : gen
        reg [3:0] o;
        reg [79:0] x, y;
        o = ($random(seed) & 32'h7FFF_FFFF) % 11;
        x = rval(-1); y = rval(-1);
        // near-equal operands for add / sub cancellation
        if (o <= 1 && ($random(seed) & 3) == 0) begin y = x; y[79] = $random(seed); y[20:0] = $random(seed);
            if (($random(seed) & 1)) y[78:64] = x[78:64] + 1; end
        v_cw[i]  = { 4'h0, $random(seed) } & 16'h0F3F | 16'h0040;
        if (($random(seed) & 3) != 0) v_cw[i][5:0] = 6'h3F;
        v_fmt[i] = (o == 4'd5) ? (($random(seed) & 3)) : (o <= 4'd3 || o == 4'd4) ? ((($random(seed) & 7) == 0) ? ($random(seed) & 3) : 2'd0) : 2'd0;
        v_den[i] = (($random(seed) & 31) == 0) ? ($random(seed) & 3) : 2'b00;
        v_sc[i]  = 18'd0;
        if (o == 4'd8) v_sc[i] = (($random(seed) & 1) ? ($random(seed) % 70) : ($random(seed) % 40000));
        if (o == 4'd9 || o == 4'd10) begin : premv
            // finite nonzero operands, b's exponent at most one above a's; n = the exponent difference (< 64), or
            // a partial step (scale[7]); PREM1 half mode when b's exponent is one above
            reg [14:0] ea;
            integer d;
            x = rval(($random(seed) & 1) ? 10 : 62); y = rval(($random(seed) & 1) ? 10 : 63);
            if (x[78:64] == 0) x[78:64] = 1;
            ea = x[78:64]; if (ea < 15'd200) ea = 15'd200; x[78:64] = ea; x[63] = 1'b1;
            d = ($random(seed) & 32'h7FFF_FFFF) % 70;
            y[78:64] = ea - d; y[63] = 1'b1;
            v_cw[i] = 16'h037F;
            if (d < 64) v_sc[i] = d;
            else begin v_sc[i] = 18'h80 | ((($random(seed) & 32'h7FFF_FFFF) % 32) + 32); end
            if (o == 4'd10 && ($random(seed) & 7) == 0) begin y[78:64] = ea + 1; v_sc[i] = 18'h100; end
        end
        v_op[i] = o; v_a[i] = x; v_b[i] = y;
    end
    repeat (3) @(posedge clk);
    rst_n = 1;
    @(posedge clk);
    // ---- reference results
    for (i = 0; i < n; i = i + 1) begin
        op = v_op[i]; a = v_a[i]; b = v_b[i]; cw = v_cw[i]; fmt = v_fmt[i]; den = v_den[i]; scale = v_sc[i];
        @(posedge clk) r_start <= 1;
        @(posedge clk) r_start <= 0;
        while (!r_done) @(posedge clk);
        exp_r[i] = r_r; exp_wr[i] = r_wr; exp_exc[i] = r_exc; exp_c1[i] = r_c1; exp_q[i] = r_q; exp_qr[i] = r_qrnd;
        exp_fq[i] = fastok(op, a, b, cw, fmt, den); seen[i] = 0;
    end
    // ---- slow mode, one at a time
    for (i = 0; i < n; i = i + 1) begin
        @(posedge clk);
        n_v <= 1; n_slow <= 1; n_op <= v_op[i]; n_a <= v_a[i]; n_b <= v_b[i]; n_cw <= v_cw[i][11:0]; n_fmt <= v_fmt[i];
        n_den <= v_den[i]; n_scale <= v_sc[i]; n_tag <= i;
        @(posedge clk); n_v <= 0;
        t = 0;
        while (!o_v && t < 400) begin @(posedge clk); t = t + 1; end
        if (!o_v) begin nfail = nfail + 1; $display("TIMEOUT #%0d op %0d", i, v_op[i]); end
        else check(i, o_r, o_wr, o_exc, o_c1, o_q, o_qrnd, 0);
        nslow = nslow + 1;
        while (sbusy) @(posedge clk);
    end
    // ---- fast mode, back to back (an adder-path op not 2 cycles after a multiply)
    iss = 0;
    fork
        begin
            sl = 0; mulc = -10; mulp = -10;
            for (i = 0; i < n; i = i + 1) if (exp_fq[i]) begin
                @(posedge clk); sl = sl + 1;
                while (v_op[i] != 4'd2 && (sl == mulc + 2 || sl == mulp + 2)) begin n_v <= 0; @(posedge clk); sl = sl + 1; end
                n_v <= 1; n_slow <= 0; n_op <= v_op[i]; n_a <= v_a[i]; n_b <= v_b[i]; n_cw <= v_cw[i][11:0];
                n_fmt <= v_fmt[i]; n_den <= 0; n_scale <= 0; n_tag <= i;
                if (v_op[i] == 4'd2) begin mulp = mulc; mulc = sl; end
                if (($random(seed) & 3) == 0) begin @(posedge clk); sl = sl + 1; n_v <= 0; end
                iss = iss + 1;
            end
            @(posedge clk); n_v <= 0;
        end
        begin
            t = 0;
            while (t < 40 || iss != nfast) begin
                @(posedge clk); #1;
                if (o_v) begin seen[o_tag] = 1; check(o_tag, o_r, o_wr, o_exc, o_c1, 64'd0, 1'b0, 1); nfast = nfast + 1; t = 0; end
                else t = t + 1;
                if (t > 2000) begin : stk
                    integer j, c;
                    c = 0;
                    $display("fast: stuck (%0d issued, %0d out)", iss, nfast);
                    for (j = 0; j < n; j = j + 1) if (exp_fq[j] && !seen[j] && c < 10) begin
                        c = c + 1; $display("  missing #%0d op %0d", j, v_op[j]); end
                    nfail = nfail + 1; t = 0; iss = nfast; end
            end
        end
    join
    $display("%0d slow, %0d fast, %0d failures", nslow, nfast, nfail);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end

endmodule
