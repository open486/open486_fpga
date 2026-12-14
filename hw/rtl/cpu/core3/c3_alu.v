// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_alu: core 3's one-cycle ALU in E (combinational): ADD OR ADC SBB AND SUB XOR CMP INC DEC NEG NOT and the
// shifts / rotates SHL SHR SAR ROL ROR. The rare functions (RCL / RCR, SHLD / SHRD, BCD, bit tests and scans,
// BSWAP) are the slow unit's (c3_slow, two cycles from registers), so this one stays short.
// Codes, operand alignment and flags as cpu_alu: sz 0 = 8, 1 = 16, 2 = 32 bits; flags { OF, SF, ZF, AF, PF, CF };
// fmask = the flags the operation writes; a shift / rotate by 0 changes nothing.
module c3_alu(
    input       [4:0]   op,
    input       [1:0]   sz,
    input       [31:0]  a,
    input       [31:0]  b,
    input       [4:0]   cnt,
    input       [5:0]   flags_in,
    output reg  [31:0]  result,
    output reg  [5:0]   flags_out,
    output reg  [5:0]   fmask
);
localparam [4:0] A_ADD = 5'd0, A_OR = 5'd1, A_ADC = 5'd2, A_SBB = 5'd3, A_AND = 5'd4, A_SUB = 5'd5, A_XOR = 5'd6, A_CMP = 5'd7,
                 A_INC = 5'd8, A_DEC = 5'd9, A_NEG = 5'd10, A_NOT = 5'd11,
                 A_ROL = 5'd12, A_ROR = 5'd13, A_SHL = 5'd16, A_SHR = 5'd17, A_SAR = 5'd18;

wire [5:0]  w   = sz == 2'd0 ? 6'd8 : sz == 2'd1 ? 6'd16 : 6'd32;
wire [31:0] msk = sz == 2'd0 ? 32'hFF : sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF;
wire        cf_in = flags_in[0];
wire [31:0] am = a & msk, bm = b & msk;
function msb(input [31:0] v, input [1:0] s); msb = s == 2'd0 ? v[7] : s == 2'd1 ? v[15] : v[31]; endfunction
function [5:0] fl(input of_, input [31:0] r, input [1:0] s, input af_, input cf_);
    fl = { of_, msb(r, s), (r == 32'd0), af_, ~^r[7:0], cf_ };
endfunction

// the funnel shifter: fo = { fh, flo, 0 } >> fk; fo[32:1] the result, fo[0] the last bit shifted out to the right
reg  [31:0] fh, flo;
reg  [5:0]  fk;
wire [64:0] fx = { fh, flo, 1'b0 } >> fk;
wire [32:0] fo = fx[32:0];
wire        sgn = msb(am, sz);
wire [31:0] rpt = sz == 2'd0 ? {4{am[7:0]}} : sz == 2'd1 ? {2{am[15:0]}} : am;
wire [4:0]  nrot = sz == 2'd0 ? { 2'b00, cnt[2:0] } : sz == 2'd1 ? { 1'b0, cnt[3:0] } : cnt;
always @(*) begin
    fh = 32'd0; flo = 32'd0; fk = 6'd0;
    case(op)
    A_ROL, A_ROR: begin fh = rpt; flo = rpt; fk = 6'd32 - { 1'b0, op == A_ROL ? nrot : (w[4:0] - nrot) }; end
    A_SHL: begin fh = am; flo = 32'd0; fk = 6'd32 - { 1'b0, cnt }; end
    default: begin                                      // SHR, SAR
        fh = op == A_SAR ? {32{sgn}} : 32'd0;
        flo = (op == A_SAR && sz != 2'd2) ? (am | ({32{sgn}} & ~msk)) : am;
        fk = { 1'b0, cnt };
    end
    endcase
end
// one adder: x + y + ci (subtraction x + ~y + 1 - borrow)
reg  [31:0] ax;
reg  [32:0] ay;
reg         aci;
always @(*) begin
    ax = am; ay = { 1'b0, bm }; aci = 1'b0;
    case(op)
    A_ADD, A_ADC: aci = op == A_ADC && cf_in;
    A_SUB, A_SBB, A_CMP: begin ay = { 1'b1, ~bm }; aci = !(op == A_SBB && cf_in); end
    A_NEG: begin ax = 32'd0; ay = { 1'b1, ~am }; aci = 1'b1; end
    A_INC: begin ay = 33'd0; aci = 1'b1; end
    A_DEC: begin ay = 33'h1_FFFF_FFFF; aci = 1'b0; end
    default: ;
    endcase
end
wire [32:0] asum = { 1'b0, ax } + ay + { 32'd0, aci };
wire        lc_am = am[5'd0 - cnt];

reg [31:0] r;
reg        c, o;
always @(*) begin
    result = am; flags_out = flags_in; fmask = 6'b000000; r = 32'd0; c = 1'b0; o = 1'b0;
    case(op)
    A_ADD, A_ADC: begin
        r = asum[31:0] & msk;
        c = sz == 2'd0 ? asum[8] : sz == 2'd1 ? asum[16] : asum[32];
        o = (msb(am, sz) == msb(bm, sz)) && (msb(r, sz) != msb(am, sz));
        result = r; flags_out = fl(o, r, sz, (am[4] ^ bm[4] ^ r[4]), c); fmask = 6'b111111;
    end
    A_SUB, A_SBB, A_CMP: begin
        r = asum[31:0] & msk;
        c = sz == 2'd0 ? asum[8] : sz == 2'd1 ? asum[16] : asum[32];
        o = (msb(am, sz) != msb(bm, sz)) && (msb(r, sz) != msb(am, sz));
        result = op == A_CMP ? am : r; flags_out = fl(o, r, sz, (am[4] ^ bm[4] ^ r[4]), c); fmask = 6'b111111;
    end
    A_NEG: begin
        r = asum[31:0] & msk;
        result = r; flags_out = fl(msb(am, sz) && msb(r, sz), r, sz, (am[4] ^ r[4]), am != 32'd0); fmask = 6'b111111;
    end
    A_OR, A_AND, A_XOR: begin
        r = (op == A_OR ? (am | bm) : op == A_AND ? (am & bm) : (am ^ bm)) & msk;
        result = r; flags_out = fl(1'b0, r, sz, 1'b0, 1'b0); fmask = 6'b111111;
    end
    A_INC, A_DEC: begin
        r = asum[31:0] & msk;
        o = op == A_INC ? (r == (msk ^ (msk >> 1))) : (am == (msk ^ (msk >> 1)));
        result = r; flags_out = fl(o, r, sz, (am[4] ^ r[4]), cf_in); fmask = 6'b111110;
    end
    A_NOT: result = ~am & msk;
    A_ROL, A_ROR: if(cnt != 5'd0) begin
        r = fo[32:1] & msk;
        c = op == A_ROL ? r[0] : msb(r, sz);
        o = op == A_ROL ? (msb(r, sz) ^ r[0]) : (msb(r, sz) ^ msb(r << 1, sz));
        result = r; flags_out = { o, flags_in[4:1], c }; fmask = 6'b100001;
    end
    A_SHL, A_SHR, A_SAR: if(cnt != 5'd0) begin
        r = fo[32:1] & msk;
        if(op == A_SHL) begin c = sz == 2'd0 ? fo[9] : sz == 2'd1 ? fo[17] : lc_am; o = msb(r, sz) ^ c; end
        else begin c = fo[0]; o = op == A_SHR ? msb(am, sz) : 1'b0; end
        result = r; flags_out = fl(o, r, sz, 1'b0, c); fmask = 6'b111111;
    end
    default: ;
    endcase
end
endmodule
