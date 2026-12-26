// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// c3_slowalu: c3_slow's combinational ALU: only the operations the slow unit gets (c3_decode: RCL / RCR, SHLD / SHRD,
// DAA / DAS / AAA / AAS, BT*, BSF / BSR, BSWAP). Results and flags as cpu_alu's (which core 2 keeps, and which also has the
// fast ALU's operations); ports and op codes as there. One funnel shifter serves the four shifts. BSWAP is the default.
module c3_slowalu(
    input       [4:0]   op,
    input       [1:0]   sz,
    input       [31:0]  a,          // destination / first operand
    input       [31:0]  b,          // source / second operand (SHLD/SHRD: the bits shifted in)
    input       [4:0]   cnt,
    input       [5:0]   flags_in,   // { OF, SF, ZF, AF, PF, CF }
    output reg  [31:0]  result,
    output reg  [5:0]   flags_out,
    output reg  [5:0]   fmask
);
localparam [4:0] A_RCL = 5'd14, A_RCR = 5'd15, A_SHLD = 5'd19, A_SHRD = 5'd20,
                 A_DAA = 5'd21, A_DAS = 5'd22, A_AAA = 5'd23, A_AAS = 5'd24,
                 A_BT = 5'd25, A_BTS = 5'd26, A_BTR = 5'd27, A_BTC = 5'd28, A_BSF = 5'd29, A_BSR = 5'd30;
wire [31:0] msk = sz == 2'd0 ? 32'hFF : sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF;
wire        cf_in = flags_in[0];
wire        af_in = flags_in[2];
wire [31:0] am = a & msk, bm = b & msk;
function msb(input [31:0] v, input [1:0] s); msb = s == 2'd0 ? v[7] : s == 2'd1 ? v[15] : v[31]; endfunction
function [5:0] fl(input of_, input [31:0] r, input [1:0] s, input af_, input cf_);
    fl = { of_, msb(r, s), (r == 32'd0), af_, ~^r[7:0], cf_ };
endfunction

// The funnel: fo = fx >> fk; fo[32:1] the result, fo[0] the bit below it. SHRD by c: { b, a, 0 } >> c (fo[0]: CF);
// SHLD by c: { a, b, 0 } >> 32 - c (CF: a's bit 32 - c). RCL / RCR rotate V = { CF, operand }, n = 9 / 17 / 33 bits:
// { V, V } >> s - 1, s = k to the right or n - k; the bit below the rotated operand is its new CF.
wire        rc   = op == A_RCL || op == A_RCR;
wire        left = op == A_RCL || op == A_SHLD;
wire [4:0]  c9   = cnt % 5'd9, c17 = cnt % 5'd17;       // (count modulo width + 1; 32 bits: as it is)
wire [4:0]  rk   = sz == 2'd0 ? c9 : sz == 2'd1 ? c17 : cnt;
wire [4:0]  rn   = sz == 2'd0 ? 5'd8 : sz == 2'd1 ? 5'd16 : 5'd0;      // n - 1 (32: as 0, modulo 32)
reg  [64:0] fx;
always @(*) begin
    if (rc) case (sz)
        2'd0:    fx = { 47'd0, cf_in, am[7:0], cf_in, am[7:0] };
        2'd1:    fx = { 31'd0, cf_in, am[15:0], cf_in, am[15:0] };
        default: fx = { am, cf_in, am };
    endcase
    else if (sz == 2'd1) fx = (op == A_SHLD) ? { am[15:0], bm[15:0], 33'd0 } : { 32'd0, bm[15:0], am[15:0], 1'b0 };
    else                 fx = (op == A_SHLD) ? { am, bm, 1'b0 } : { bm, am, 1'b0 };
end
wire [4:0]  fk = rc ? (left ? rn - rk : rk - 5'd1) : (left ? 5'd0 - cnt : cnt);
wire [32:0] fo = fx >> fk;                              // (the low 33 bits)
wire [31:0] fr = ((op == A_SHLD || op == A_SHRD) && sz == 2'd1 && left) ? { 16'd0, fo[32:17] } : (fo[32:1] & msk);
wire [31:0] lcv = fx[64:33];
wire        fc = (op == A_SHLD) ? lcv[5'd0 - cnt] : fo[0];

wire [4:0]  bn = sz == 2'd1 ? { 1'b0, bm[3:0] } : bm[4:0];
wire [31:0] bit1 = 32'd1 << bn;
reg  [31:0] r;
reg  [7:0]  al;
reg         af_bcd, cf_bcd;
integer     i;
always @(*) begin
    result = am; flags_out = flags_in; fmask = 6'b000000;
    r = 32'd0; al = am[7:0]; af_bcd = 1'b0; cf_bcd = 1'b0;
    case (op)
    A_RCL, A_RCR: if (rk != 5'd0) begin
        result = fr; flags_out = { msb(fr, sz) ^ (op == A_RCL ? fc : msb(fr << 1, sz)), flags_in[4:1], fc }; fmask = 6'b100001;
    end
    A_SHLD, A_SHRD: if (cnt != 5'd0) begin              // 16- and 32-bit operands
        result = fr; flags_out = fl(msb(fr, sz) ^ msb(am, sz), fr, sz, 1'b0, fc); fmask = 6'b111111;
    end
    A_DAA, A_DAS: begin                                 // AL; AF / CF in
        cf_bcd = cf_in;
        if (al[3:0] > 4'd9 || af_in) begin
            cf_bcd = cf_in || (op == A_DAA ? (am[7:0] > 8'hF9) : (am[7:0] < 8'h06));
            al = op == A_DAA ? al + 8'd6 : al - 8'd6;
            af_bcd = 1'b1;
        end
        if (am[7:0] > 8'h99 || cf_in) begin al = op == A_DAA ? al + 8'h60 : al - 8'h60; cf_bcd = 1'b1; end
        result = { 24'd0, al }; flags_out = fl(1'b0, { 24'd0, al }, 2'd0, af_bcd, cf_bcd); fmask = 6'b111111;
    end
    A_AAA, A_AAS: begin                                 // AX (the carry / borrow of AL +- 6 reaches AH, as on a 486)
        r = { 16'd0, am[15:8], 4'd0, am[3:0] };
        if (am[3:0] > 4'd9 || af_in) begin
            r = op == A_AAA ? { 16'd0, am[15:8] + 8'd1 + { 7'd0, am[7:0] > 8'hF9 }, am[7:0] + 8'd6 }
                            : { 16'd0, am[15:8] - 8'd1 - { 7'd0, am[7:0] < 8'h06 }, am[7:0] - 8'd6 };
            r = { 16'd0, r[15:8], 4'd0, r[3:0] }; af_bcd = 1'b1; cf_bcd = 1'b1;
        end
        result = r; flags_out = fl(1'b0, r & 32'hFF, 2'd0, af_bcd, cf_bcd); fmask = 6'b111111;
    end
    A_BT, A_BTS, A_BTR, A_BTC: begin                    // b = bit number
        r = op == A_BTS ? am | bit1 : op == A_BTR ? am & ~bit1 : op == A_BTC ? am ^ bit1 : am;
        result = r & msk; flags_out = { flags_in[5:1], am[bn] }; fmask = 6'b000001;
    end
    A_BSF, A_BSR: begin                                 // ZF = source is 0; result undefined then (keeps a)
        if (op == A_BSF) begin for (i = 31; i >= 0; i = i - 1) if (bm[i]) r = i; end
        else             begin for (i = 0; i < 32; i = i + 1) if (bm[i]) r = i; end
        if (bm != 32'd0) result = r;
        flags_out = { flags_in[5:4], bm == 32'd0, flags_in[2:0] }; fmask = 6'b001000;
    end
    default: result = { am[7:0], am[15:8], am[23:16], am[31:24] };      // BSWAP
    endcase
end
endmodule
