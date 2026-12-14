// fpu3n_ex (FPU3N's execution unit, docs/CORE3_FPU.md) on random operations issued as the control half would: a
// request whenever rdy allows (random gaps), results matched by tag, out of order.
//   ops 0-10: against fpu_arith (core 2's arithmetic), one at a time beforehand; CMP / UCMP: against fpu3.v's cmp
//   (cc when no IE; IE / DE by the x87 rules); CVT: exact integer -> extended; FIST: fpu_arith's RNDINT_ND, then the
//   integer and its range; LDF: fpu3.v's sng2ext / dbl2ext.
//   iverilog -g2012 -o tb sim/fpu3n/tb_ex.v hw/rtl/fpu/fpu_arith.v hw/rtl/fpu3/fpu3n_dp.v hw/rtl/fpu3/fpu3n_div.v \
//            hw/rtl/fpu3/fpu3n_ex.v
//   vvp tb +n=20000 +seed=1
`timescale 1ns/1ps
module tb_ex;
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
// ---- DUT
reg         n_v = 0;
reg  [4:0]  n_op;
reg  [79:0] n_a, n_b;
reg  [11:0] n_cw;
reg  [1:0]  n_fmt, n_den;
reg  signed [17:0] n_scale;
reg  [15:0] n_tag;
wire        rdy, rdy2, rdy3, idle, o_v, o_wr, o_c1, o_ccw, o_qrnd;
wire [15:0] o_tag;
wire [79:0] o_r;
wire [5:0]  o_exc;
wire [2:0]  o_cc;
wire [63:0] o_q;
fpu3n_ex #(.TW(16)) dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .in_v(n_v), .in_op(n_op), .in_a(n_a), .in_b(n_b),
    .in_cw(n_cw), .in_fmt(n_fmt), .in_den(n_den), .in_scale(n_scale), .in_tag(n_tag), .rdy_add(rdy), .rdy_mul(rdy2),
    .rdy_it(rdy3), .idle(idle), .out_v(o_v), .out_tag(o_tag), .out_r(o_r), .out_wr(o_wr), .out_exc(o_exc), .out_c1(o_c1),
    .out_cc(o_cc), .out_ccw(o_ccw), .out_q(o_q), .out_qrnd(o_qrnd), .pre_v(pre_v), .pre_tag(pre_tag));
// pre_v / pre_tag (the control's early wake-up): out_v with that tag exactly two cycles later
wire        pre_v;
wire [15:0] pre_tag;
reg  [1:0]  pv_d = 2'b00;
reg  [15:0] pt_d0, pt_d1;
integer     npre = 0, npre_bad = 0;
always @(posedge clk) begin
    pv_d <= { pv_d[0], pre_v && rst_n }; pt_d0 <= pre_tag; pt_d1 <= pt_d0;
    if (pv_d[1]) begin
        npre = npre + 1;
        if (!o_v || o_tag !== pt_d1) begin
            npre_bad = npre_bad + 1;
            if (npre_bad <= 5) $display("PRE MISMATCH at %0t: tag %0d, out_v %b tag %0d", $time, pt_d1, o_v, o_tag);
        end
    end
end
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

function [2:0] cmp(input [79:0] a, input [79:0] b);
    reg        an, bn, az, bz;
    reg [79:0] ka, kb;                          // magnitude keys
    begin
        an = (a[78:64] == 15'h7FFF && a[62:0] != 63'd0) || (a[78:64] != 15'd0 && !a[63]);
        bn = (b[78:64] == 15'h7FFF && b[62:0] != 63'd0) || (b[78:64] != 15'd0 && !b[63]);
        az = a[78:64] == 15'd0 && a[63:0] == 64'd0;
        bz = b[78:64] == 15'd0 && b[63:0] == 64'd0;
        ka = { 1'b0, (a[78:64] == 15'd0) ? 15'd1 : a[78:64], a[63:0] };
        kb = { 1'b0, (b[78:64] == 15'd0) ? 15'd1 : b[78:64], b[63:0] };
        if (an || bn)                 cmp = 3'b111;
        else if (az && bz)            cmp = 3'b100;
        else if (az)                  cmp = b[79] ? 3'b000 : 3'b001;
        else if (bz)                  cmp = a[79] ? 3'b001 : 3'b000;
        else if (a[79] != b[79])      cmp = a[79] ? 3'b001 : 3'b000;
        else if (ka == kb)            cmp = 3'b100;
        else if ((ka > kb) ^ a[79])   cmp = 3'b000;
        else                          cmp = 3'b001;
    end
endfunction

function [81:0] sng2ext(input [31:0] v, input [6:0] z, input [63:0] mz);
    begin
        if (v[30:23] == 8'hFF)
            sng2ext = { 1'b0, v[22] == 1'b0 && v[21:0] != 22'd0, v[31], 15'h7FFF, 1'b1, v[22:0], 40'd0 };
        else if (v[30:23] == 8'd0)
            sng2ext = (v[22:0] == 23'd0) ? { 2'b00, v[31], 79'd0 }
                    : { 2'b10, v[31], 15'd16257 - { 8'd0, z }, mz };       // frac * 2^-149
        else
            sng2ext = { 2'b00, v[31], { 7'd0, v[30:23] } - 15'd127 + 15'd16383, 1'b1, v[22:0], 40'd0 };
    end
endfunction

function [81:0] dbl2ext(input [63:0] v, input [6:0] z, input [63:0] mz);
    begin
        if (v[62:52] == 11'h7FF)
            dbl2ext = { 1'b0, v[51] == 1'b0 && v[50:0] != 51'd0, v[63], 15'h7FFF, 1'b1, v[51:0], 11'd0 };
        else if (v[62:52] == 11'd0)
            dbl2ext = (v[51:0] == 52'd0) ? { 2'b00, v[63], 79'd0 }
                    : { 2'b10, v[63], 15'd15361 - { 8'd0, z }, mz };       // frac * 2^-1074
        else
            dbl2ext = { 2'b00, v[63], { 4'd0, v[62:52] } - 15'd1023 + 15'd16383, 1'b1, v[51:0], 11'd0 };
    end
endfunction

integer i, n, nfail, maxfail, nout, n57;
reg [79:0] exp_r   [0:65535];
reg [5:0]  exp_exc [0:65535];
reg        exp_wr  [0:65535], exp_c1 [0:65535], exp_qr [0:65535], seen [0:65535], exp_ccw [0:65535];
reg [2:0]  exp_cc  [0:65535];
reg [63:0] exp_q   [0:65535];
reg [4:0]  v_op    [0:65535];
reg [79:0] v_a     [0:65535];
reg [79:0] v_b     [0:65535];
reg [15:0] v_cw    [0:65535];
reg [1:0]  v_fmt   [0:65535];
reg [1:0]  v_den   [0:65535];
reg [17:0] v_sc    [0:65535];
reg [5:0]  emask   [0:65535];               // exception bits compared

function isden(input [79:0] v); isden = v[78:64] == 15'd0 && v[63:0] != 64'd0; endfunction
function isnan(input [79:0] v); isnan = v[78:64] == 15'h7FFF && v[62:0] != 63'd0 && v[63]; endfunction
function isbad(input [79:0] v); isbad = (v[78:64] != 15'd0 && !v[63]) || (v[78:64] == 15'h7FFF && !v[63]); endfunction
function issnan(input [79:0] v); issnan = isnan(v) && !v[62]; endfunction

// exact integer / magnitude -> extended (CVT)
function [79:0] cvt(input [79:0] x, input f0);
    reg s; reg [63:0] m; reg signed [19:0] e; integer k;
    begin
        s = f0 ? x[79] : x[63];
        m = (f0 || !x[63]) ? x[63:0] : -x[63:0];
        e = x[78:64];
        if (m == 0) cvt = 80'd0;
        else begin
            k = 0; while (!m[63]) begin m = m << 1; k = k + 1; end
            e = e - k;
            cvt = { s, e[14:0], m };
        end
    end
endfunction

task check(input integer k);
    reg bad;
    begin
        bad = (o_wr !== exp_wr[k]) || ((o_exc & emask[k]) !== (exp_exc[k] & emask[k])) ||
              (exp_wr[k] && o_c1 !== exp_c1[k]) || (exp_wr[k] && ((v_op[k] == 14 && v_fmt[k] != 3) ? (o_r[63:0] !== exp_r[k][63:0]) : (o_r !== exp_r[k]))) ||
              (exp_ccw[k] && (o_ccw !== 1'b1 || o_cc !== exp_cc[k]));
        if (v_op[k] == 9 || v_op[k] == 10) bad = bad || o_q !== exp_q[k] || o_qrnd !== exp_qr[k];
        // #57 (fixed in phase 2): a tiny value that rounds up to the smallest normal raises PE only (tininess after
        // rounding, as a 486); fpu_arith raises UE too. Only that difference is accepted, and counted.
        if (bad && v_op[k] <= 8 && v_cw[k][4] && exp_exc[k][4] && o_exc === (exp_exc[k] & 6'b101111) &&
            o_wr === exp_wr[k] && o_c1 === exp_c1[k] && o_r === exp_r[k] &&
            ((v_fmt[k] == 1) ? (o_r[30:0] == { 8'd1, 23'd0 }) : (v_fmt[k] == 2) ? (o_r[62:0] == { 11'd1, 52'd0 }) :
                               (o_r[78:0] == { 15'd1, 64'h8000_0000_0000_0000 }))) begin
            bad = 1'b0; n57 = n57 + 1;
        end
        // (the same with UE unmasked: fpu_arith wraps the exponent / stores nothing, with UE; a 486 stores the
        //  smallest normal, PE and C1)
        if (bad && v_op[k] <= 8 && !v_cw[k][4] && exp_exc[k][4] && o_exc === ((exp_exc[k] & 6'b101111) | 6'b100000) &&
            o_wr === 1'b1 && o_c1 === 1'b1 &&
            ((v_fmt[k] == 1) ? (o_r[30:0] == { 8'd1, 23'd0 }) : (v_fmt[k] == 2) ? (o_r[62:0] == { 11'd1, 52'd0 }) :
                               (o_r[78:0] == { 15'd1, 64'h8000_0000_0000_0000 }))) begin
            bad = 1'b0; n57 = n57 + 1;
        end
        if (bad) begin
            nfail = nfail + 1;
            if (nfail <= maxfail)
                $display("FAIL #%0d op %0d fmt %0d cw %h den %b a %h b %h: got %h wr %b exc %b c1 %b cc %b/%b, want %h wr %b exc %b c1 %b cc %b/%b",
                         k, v_op[k], v_fmt[k], v_cw[k], v_den[k], v_a[k], v_b[k], o_r, o_wr, o_exc, o_c1, o_cc, o_ccw,
                         exp_r[k], exp_wr[k], exp_exc[k], exp_c1[k], exp_cc[k], exp_ccw[k]);
        end
    end
endtask

integer t, iss, opsel;
initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("n=%d", n)) n = 5000;
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 20;
    if (n > 65536) n = 65536;
    nfail = 0; nout = 0; n57 = 0;
    for (i = 0; i < n; i = i + 1) begin : gen
        reg [4:0] o; reg [79:0] x, y;
        opsel = ($random(seed) & 32'h7FFF_FFFF) % 100;
        // mostly the common ops (the pipeline), the rest spread
        o = (opsel < 30) ? (($random(seed) & 1) ? 5'd0 : 5'd1) : (opsel < 50) ? 5'd2 : (opsel < 56) ? 5'd5 :
            (opsel < 64) ? 5'd11 + ($random(seed) & 1) : (opsel < 70) ? 5'd13 : (opsel < 76) ? 5'd14 :
            (opsel < 84) ? 5'd15 : ($random(seed) & 32'h7FFF_FFFF) % 11;
        x = rval(($random(seed) & 1) ? 10 : -1); y = rval(($random(seed) & 1) ? 10 : -1);
        if (o <= 1 && ($random(seed) & 3) == 0) begin y = x; y[79] = $random(seed); y[20:0] = $random(seed); end
        v_cw[i] = { 4'h0, $random(seed) } & 16'h0F3F | 16'h0040;
        if (($random(seed) & 3) != 0) v_cw[i][5:0] = 6'h3F;
        v_fmt[i] = (o == 5) ? ($random(seed) & 3) : (o <= 4 && ($random(seed) & 7) == 0) ? ($random(seed) & 3) : 2'd0;
        v_den[i] = (o <= 12 && ($random(seed) & 31) == 0) ? ($random(seed) & 3) : 2'b00;
        v_sc[i] = 18'd0;
        if (o == 8) v_sc[i] = (($random(seed) & 1) ? ($random(seed) % 70) : ($random(seed) % 40000));
        if (o == 9 || o == 10) begin : premv
            reg [14:0] ea; integer d;
            x = rval(($random(seed) & 1) ? 10 : 62); y = rval(($random(seed) & 1) ? 10 : 63);
            if (x[78:64] == 0) x[78:64] = 1;
            ea = x[78:64]; if (ea < 15'd200) ea = 15'd200; x[78:64] = ea; x[63] = 1'b1;
            d = ($random(seed) & 32'h7FFF_FFFF) % 70;
            y[78:64] = ea - d; y[63] = 1'b1;
            v_cw[i] = 16'h037F;
            if (d < 64) v_sc[i] = d; else v_sc[i] = 18'h80 | ((($random(seed) & 32'h7FFF_FFFF) % 32) + 32);
            if (o == 10 && ($random(seed) & 7) == 0) begin y[78:64] = ea + 1; v_sc[i] = 18'h100; end
        end
        if (o == 13) begin                      // CVT: an integer (fmt 0) or a magnitude (fmt 1)
            v_fmt[i] = $random(seed) & 1;
            x[78:64] = v_fmt[i][0] ? (15'd15300 + ($random(seed) & 1023)) : 15'h403E;
            if (($random(seed) & 3) == 0) x[63:0] = x[63:0] >> ($random(seed) & 63);
        end
        if (o == 14) begin                      // FIST: m16 / m32 / m64 / BCD, values near the ranges
            v_fmt[i] = $random(seed) & 3;
            if (($random(seed) & 3) != 0) x[78:64] = 15'd16383 + (($random(seed) & 32'h7FFF_FFFF) % 70) - 4;
        end
        if (o == 15) begin                      // LDF: m32 / m64 bit patterns, with every class
            v_fmt[i] = 1 + ($random(seed) & 1);
            x = { $random(seed), $random(seed), $random(seed) };
            case ($random(seed) & 7)
            0: if (v_fmt[i] == 1) x[30:23] = 0; else x[62:52] = 0;
            1: if (v_fmt[i] == 1) x[30:23] = 8'hFF; else x[62:52] = 11'h7FF;
            2: if (v_fmt[i] == 1) x[30:0] = 0; else x[62:0] = 0;
            3: if (v_fmt[i] == 1) begin x[30:23] = 8'hFF; x[22:0] = 0; end else begin x[62:52] = 11'h7FF; x[51:0] = 0; end
            default: ;
            endcase
        end
        v_op[i] = o; v_a[i] = x; v_b[i] = y;
    end
    repeat (3) @(posedge clk);
    rst_n = 1;
    @(posedge clk);
    // ---- expected results
    for (i = 0; i < n; i = i + 1) begin
        emask[i] = 6'h3F; exp_ccw[i] = 0; exp_cc[i] = 0; exp_q[i] = 0; exp_qr[i] = 0; seen[i] = 0;
        a = v_a[i]; b = v_b[i]; cw = v_cw[i]; fmt = v_fmt[i]; den = v_den[i]; scale = v_sc[i];
        if (v_op[i] <= 10 || v_op[i] == 14) begin
            op = (v_op[i] == 14) ? 4'd7 : v_op[i][3:0];
            if (v_op[i] == 14) fmt = 2'd0;
            @(posedge clk) r_start <= 1;
            @(posedge clk) r_start <= 0;
            while (!r_done) @(posedge clk);
            exp_r[i] = r_r; exp_wr[i] = r_wr; exp_exc[i] = r_exc; exp_c1[i] = r_c1; exp_q[i] = r_q; exp_qr[i] = r_qrnd;
            if (v_op[i] == 14) begin : fist
                reg [79:0] v; reg [127:0] m; reg ok; reg signed [19:0] sh;
                v = r_r;
                ok = r_wr && (v[78:64] != 15'h7FFF);
                m = 0;
                if (ok && v[63:0] != 0) begin
                    sh = 16446 - $signed({ 5'd0, v[78:64] });
                    if (sh < 0) ok = 0; else m = (sh > 127) ? 0 : ({ 64'd0, v[63:0] } >> sh);
                end
                case (v_fmt[i])
                0: ok = ok && (v[79] ? m <= 32768 : m <= 32767);
                1: ok = ok && (v[79] ? m <= 64'h8000_0000 : m <= 64'h7FFF_FFFF);
                2: ok = ok && (v[79] ? m <= 64'h8000_0000_0000_0000 : m <= 64'h7FFF_FFFF_FFFF_FFFF);
                3: ok = ok && m < 64'd1000000000000000000;
                endcase
                exp_wr[i] = ok;
                exp_exc[i] = ok ? { r_exc[5], 5'd0 } : 6'b000001;
                exp_c1[i] = ok ? (r_c1 & r_exc[5]) : 1'b0;
                exp_r[i] = (v_fmt[i] == 3) ? { v[79], 15'd0, m[63:0] } : { v[79], 15'd0, v[79] ? -m[63:0] : m[63:0] };
                // (the sign of a FIST integer is in the two's complement; bits 78:64 / 79 of the result are not compared)
            end
        end else if (v_op[i] == 11 || v_op[i] == 12) begin : cmpk
            reg ie;
            ie = isbad(a) || isbad(b) || ((v_op[i] == 11) ? (isnan(a) || isnan(b)) : (issnan(a) || issnan(b)));
            exp_cc[i] = cmp(a, b);
            exp_ccw[i] = !(ie && !cw[0]) && !(!ie && !isnan(a) && !isnan(b) && (isden(a) || isden(b) || den != 0) && !cw[1]);  exp_wr[i] = 0;  /* (an unmasked IE / DE: no CC) */ exp_c1[i] = 0; exp_r[i] = 0;
            exp_exc[i] = { 4'd0, !ie && !isnan(a) && !isnan(b) && (isden(a) || isden(b) || den != 0), ie };   // (a quiet NaN: nothing raised)
            emask[i] = 6'b000011;
        end else if (v_op[i] == 13) begin
            exp_r[i] = cvt(a, fmt[0]); exp_wr[i] = 1; exp_exc[i] = 0; exp_c1[i] = 0;
        end else begin : ldf
            reg [81:0] c; reg [63:0] mz; reg [6:0] z; reg [63:0] fr;
            fr = (fmt == 1) ? { a[22:0], 41'd0 } : { a[51:0], 12'd0 };
            z = 0; mz = (fmt == 1) ? { 1'b0, a[22:0], 40'd0 } : { 1'b0, a[51:0], 11'd0 };   // (fpu3.v's converter)
            if (mz != 0) while (!mz[63]) begin mz = mz << 1; z = z + 1; end
            c = (fmt == 1) ? sng2ext(a[31:0], z, mz) : dbl2ext(a[63:0], z, mz);
            exp_r[i] = c[79:0];
            if (c[80]) exp_r[i][62] = cw[0];    // an SNaN, quieted when IE is masked
            exp_wr[i] = !(c[80] && !cw[0]) && !(c[81] && !cw[1]);
            exp_exc[i] = { 4'd0, c[81], c[80] }; exp_c1[i] = 0;
        end
    end
    // ---- issue all, whenever rdy (random gaps), and collect
    iss = 0;
    fork
        begin
            for (i = 0; i < n; i = i + 1) begin
                @(posedge clk);
                while (($random(seed) & 3) == 0) @(posedge clk);
                n_v <= 1; n_op <= v_op[i]; n_a <= v_a[i]; n_b <= v_b[i]; n_cw <= v_cw[i][11:0]; n_fmt <= v_fmt[i];
                n_den <= v_den[i]; n_scale <= v_sc[i]; n_tag <= i;
                @(posedge clk); while (!rdy) @(posedge clk);
                n_v <= 0; iss = iss + 1;
            end
        end
        begin
            t = 0;
            while (iss < n || nout < n) begin
                @(posedge clk); #1;
                if (o_v) begin
                    if (seen[o_tag]) begin nfail = nfail + 1; $display("DUP #%0d", o_tag); end
                    seen[o_tag] = 1; check(o_tag); nout = nout + 1; t = 0;
                end else t = t + 1;
                if (t > 3000) begin : stk
                    integer j, c;
                    c = 0;
                    $display("stuck (%0d issued, %0d out)", iss, nout);
                    for (j = 0; j < n; j = j + 1) if (!seen[j] && c < 10) begin c = c + 1; $display("  missing #%0d op %0d", j, v_op[j]); end
                    nfail = nfail + 1; nout = n; iss = n;
                end
            end
        end
    join
    nfail = nfail + npre_bad;
    $display("pre_v: %0d early wake-ups, %0d wrong", npre, npre_bad);
    $display("%0d operations, %0d failures, %0d #57 (UE dropped: rounds up to the smallest normal)", nout, nfail, n57);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end
endmodule
