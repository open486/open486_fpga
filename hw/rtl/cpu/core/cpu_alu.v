// cpu_alu: the integer ALU of our core, combinational.
//
// op: see the localparams. sz: 0 = 8, 1 = 16, 2 = 32 bits (operands are right-aligned and
// the result is masked to the size). flags_in / flags_out are EFLAGS' arithmetic bits
// { OF, SF, ZF, AF, PF, CF } = bits { 11, 7, 6, 4, 2, 0 }; `fmask` says which of them the
// operation writes (the others keep flags_in). Undefined flags are given defined values
// (whatever the formula yields) - the lockstep checker masks them.
// Shifts / rotates take the count in `cnt` (already masked to 5 bits by the caller); a
// count of 0 changes nothing (fmask 0, result = a).
module cpu_alu(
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

localparam [4:0] A_ADD = 5'd0, A_OR = 5'd1, A_ADC = 5'd2, A_SBB = 5'd3, A_AND = 5'd4, A_SUB = 5'd5, A_XOR = 5'd6, A_CMP = 5'd7,
                 A_INC = 5'd8, A_DEC = 5'd9, A_NEG = 5'd10, A_NOT = 5'd11,
                 A_ROL = 5'd12, A_ROR = 5'd13, A_RCL = 5'd14, A_RCR = 5'd15, A_SHL = 5'd16, A_SHR = 5'd17, A_SAR = 5'd18,
                 A_SHLD = 5'd19, A_SHRD = 5'd20,
                 A_DAA = 5'd21, A_DAS = 5'd22, A_AAA = 5'd23, A_AAS = 5'd24,
                 A_BT = 5'd25, A_BTS = 5'd26, A_BTR = 5'd27, A_BTC = 5'd28,
                 A_BSF = 5'd29, A_BSR = 5'd30, A_BSWAP = 5'd31;

wire [5:0]  w   = sz == 2'd0 ? 6'd8 : sz == 2'd1 ? 6'd16 : 6'd32;
wire [31:0] msk = sz == 2'd0 ? 32'hFF : sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF;
wire        cf_in = flags_in[0];
wire        af_in = flags_in[2];
wire [31:0] am = a & msk, bm = b & msk;

function msb(input [31:0] v, input [1:0] s); msb = s == 2'd0 ? v[7] : s == 2'd1 ? v[15] : v[31]; endfunction
function par(input [7:0] v); par = ~^v; endfunction

// result flags { OF, SF, ZF, AF, PF, CF }
function [5:0] fl(input of_, input [31:0] r, input [1:0] s, input af_, input cf_);
    fl = { of_, msb(r, s), (r == 32'd0), af_, par(r[7:0]), cf_ };
endfunction

reg [32:0] sum;
reg [31:0] r;
reg        c, o;
reg [63:0] dbl;
reg [4:0]  n;
reg [5:0]  rc_n;
reg [32:0] rot;
integer    i;
reg [7:0]  al; reg [7:0] ah_add;
reg        af_bcd, cf_bcd;
reg [5:0] kc; reg [8:0] v9; reg [16:0] v17; reg [32:0] v33;

// (area, 5 Dec 2026) one funnel shifter for SHL / SHR / SAR / SHLD / SHRD / ROL / ROR (was six 64-bit barrel
// shifters and a rotator): fo = { fh, flo, 0 } >> fk; fo[32:1] are 32 result bits, fo[0] the last bit shifted out
// to the right. Left shifts by c are right shifts of { x, y } by 32 - c.
reg  [31:0] fh, flo;
reg  [5:0]  fk;
wire [64:0] fx = { fh, flo, 1'b0 } >> fk;
wire [32:0] fo = fx[32:0];
wire        sgn = msb(am, sz);
wire [31:0] rpt = sz == 2'd0 ? {4{am[7:0]}} : sz == 2'd1 ? {2{am[15:0]}} : am;
wire [31:0] v16 = { am[15:0], bm[15:0] };
wire [4:0]  nrot = sz == 2'd0 ? { 2'b00, cnt[2:0] } : sz == 2'd1 ? { 1'b0, cnt[3:0] } : cnt;
always @(*) begin
    fh = 32'd0; flo = 32'd0; fk = 6'd0;
    case(op)
    A_ROL, A_ROR: begin                                 // ROL by m = { x, x } >> 32 - m; ROR by n = ROL by width - n
        fh = rpt; flo = rpt;
        fk = 6'd32 - { 1'b0, op == A_ROL ? nrot : (w[4:0] - nrot) };
    end
    A_SHL: begin fh = am; flo = 32'd0; fk = 6'd32 - { 1'b0, cnt }; end
    A_SHR, A_SAR: begin
        fh = op == A_SAR ? {32{sgn}} : 32'd0;
        flo = (op == A_SAR && sz != 2'd2) ? (am | ({32{sgn}} & ~msk)) : am;
        fk = { 1'b0, cnt };
    end
    A_SHLD: begin
        if(sz == 2'd1) begin fh = v16; flo = 32'd0; end else begin fh = am; flo = bm; end
        fk = 6'd32 - { 1'b0, cnt };
    end
    A_SHRD: begin
        if(sz == 2'd1) begin fh = 32'd0; flo = { bm[15:0], am[15:0] }; end else begin fh = bm; flo = am; end
        fk = { 1'b0, cnt };
    end
    default: ;
    endcase
end
// (area, 5 Dec 2026) one 33-bit adder for ADD / ADC / SUB / SBB / CMP / NEG / INC / DEC (was four): x + y + ci,
// subtraction as x + ~y + 1 - borrow ({ 1, ~y } keeps all 33 sum bits, borrows included, as before)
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
// the bit shifted out at the top by a left shift of count c: x[32 - c]
wire        lc_am  = am[5'd0 - cnt];
wire        lc_v16 = v16[5'd0 - cnt];

always @(*) begin
    result = am; flags_out = flags_in; fmask = 6'b000000;
    sum = 33'd0; r = 32'd0; c = 1'b0; o = 1'b0; dbl = 64'd0; n = 5'd0; rc_n = 6'd0; rot = 33'd0;
    al = 8'd0; ah_add = 8'd0; af_bcd = 1'b0; cf_bcd = 1'b0;
    kc = 6'd0; v9 = 9'd0; v17 = 17'd0; v33 = 33'd0;
    case(op)
    A_ADD, A_ADC: begin
        sum = asum;
        r = sum[31:0] & msk;
        c = sz == 2'd0 ? sum[8] : sz == 2'd1 ? sum[16] : sum[32];
        o = (msb(am, sz) == msb(bm, sz)) && (msb(r, sz) != msb(am, sz));
        result = r; flags_out = fl(o, r, sz, (am[4] ^ bm[4] ^ r[4]), c); fmask = 6'b111111;
    end
    A_SUB, A_SBB, A_CMP, A_NEG: begin
        if(op == A_NEG) begin
            sum = asum;
            r = sum[31:0] & msk;
            c = am != 32'd0;
            o = msb(am, sz) && (msb(r, sz));            // only for the most negative value
            result = r; flags_out = fl(o, r, sz, (am[4] ^ r[4]), c); fmask = 6'b111111;
        end
        else begin
            sum = asum;
            r = sum[31:0] & msk;
            c = sz == 2'd0 ? sum[8] : sz == 2'd1 ? sum[16] : sum[32];
            o = (msb(am, sz) != msb(bm, sz)) && (msb(r, sz) != msb(am, sz));
            result = op == A_CMP ? am : r; flags_out = fl(o, r, sz, (am[4] ^ bm[4] ^ r[4]), c); fmask = 6'b111111;
        end
    end
    A_OR, A_AND, A_XOR: begin
        r = (op == A_OR ? (am | bm) : op == A_AND ? (am & bm) : (am ^ bm)) & msk;
        result = r; flags_out = fl(1'b0, r, sz, 1'b0, 1'b0); fmask = 6'b111111;
    end
    A_INC, A_DEC: begin                                 // CF unchanged
        sum = asum;
        r = sum[31:0] & msk;
        o = op == A_INC ? (r == (msk ^ (msk >> 1)))            // 7F..F -> 80..0
                        : (am == (msk ^ (msk >> 1)));
        result = r; flags_out = fl(o, r, sz, (am[4] ^ r[4]), cf_in); fmask = 6'b111110;
    end
    A_NOT: begin result = ~am & msk; fmask = 6'b000000; end

    A_ROL, A_ROR: if(cnt != 5'd0) begin
        n = sz == 2'd0 ? { 2'b00, cnt[2:0] } : sz == 2'd1 ? { 1'b0, cnt[3:0] } : cnt;   // rotate modulo the width
        // (area, 5 Dec 2026: the funnel, not 32 chained one-bit steps) the operand repeated across 32 bits rotates
        // like the operand itself
        r = fo[32:1] & msk;
        c = op == A_ROL ? r[0] : msb(r, sz);
        o = op == A_ROL ? (msb(r, sz) ^ r[0]) : (msb(r, sz) ^ msb(r << 1, sz));
        result = r; flags_out = { o, flags_in[4:1], c }; fmask = 6'b100001;
    end
    A_RCL, A_RCR: begin
        // count modulo width+1 for 8 / 16 bit (486: count masked to 5 bits first)
        rc_n = sz == 2'd0 ? { 1'b0, cnt } % 6'd9 : sz == 2'd1 ? { 1'b0, cnt } % 6'd17 : { 1'b0, cnt };
        if(rc_n != 6'd0) begin
            // (area, 5 Dec 2026) { CF, operand } rotated left in one step (RCR by k = RCL by width + 1 - k)
            if(sz == 2'd0) begin
                kc = op == A_RCL ? rc_n : 6'd9 - rc_n;
                v9 = { cf_in, am[7:0] };
                v9 = (v9 << kc) | (v9 >> (6'd9 - kc));
                r = { 24'd0, v9[7:0] }; c = v9[8];
            end else if(sz == 2'd1) begin
                kc = op == A_RCL ? rc_n : 6'd17 - rc_n;
                v17 = { cf_in, am[15:0] };
                v17 = (v17 << kc) | (v17 >> (6'd17 - kc));
                r = { 16'd0, v17[15:0] }; c = v17[16];
            end else begin
                kc = op == A_RCL ? rc_n : 6'd33 - rc_n;
                v33 = { cf_in, am };
                v33 = (v33 << kc) | (v33 >> (6'd33 - kc));
                r = v33[31:0]; c = v33[32];
            end
            o = op == A_RCL ? (msb(r, sz) ^ c) : (msb(r, sz) ^ msb(r << 1, sz));
            result = r; flags_out = { o, flags_in[4:1], c }; fmask = 6'b100001;
        end
    end
    A_SHL, A_SHR, A_SAR: if(cnt != 5'd0) begin
        r = fo[32:1] & msk;
        if(op == A_SHL) begin
            c = sz == 2'd0 ? fo[9] : sz == 2'd1 ? fo[17] : lc_am;   // bit 8 / 16 / 32 of the shifted value
            o = msb(r, sz) ^ c;
        end
        else begin
            c = fo[0];                                  // the last bit shifted out
            o = op == A_SHR ? msb(am, sz) : 1'b0;
        end
        result = r; flags_out = fl(o, r, sz, 1'b0, c); fmask = 6'b111111;
    end
    A_SHLD, A_SHRD: if(cnt != 5'd0) begin             // 16- and 32-bit operands
        if(sz == 2'd1) begin
            if(op == A_SHLD) begin r = { 16'd0, fo[32:17] }; c = lc_v16; end
            else             begin r = { 16'd0, fo[16:1] };  c = fo[0]; end
        end
        else begin
            r = fo[32:1];
            c = op == A_SHLD ? lc_am : fo[0];           // (SHLD: bit 32 - cnt of a)
        end
        r = r & msk;
        o = msb(r, sz) ^ msb(am, sz);
        result = r; flags_out = fl(o, r, sz, 1'b0, c); fmask = 6'b111111;
    end

    A_DAA, A_DAS: begin                                 // AL; AF / CF in
        al = am[7:0]; cf_bcd = 1'b0; af_bcd = 1'b0;
        if(al[3:0] > 4'd9 || af_in) begin
            al = op == A_DAA ? al + 8'd6 : al - 8'd6;
            cf_bcd = cf_in || (op == A_DAA ? (am[7:0] > 8'hF9) : (am[7:0] < 8'h06));
            af_bcd = 1'b1;
        end
        else cf_bcd = cf_in;
        if(am[7:0] > 8'h99 || cf_in) begin al = op == A_DAA ? al + 8'h60 : al - 8'h60; cf_bcd = 1'b1; end
        result = { 24'd0, al }; flags_out = fl(1'b0, { 24'd0, al }, 2'd0, af_bcd, cf_bcd); fmask = 6'b111111;
    end
    A_AAA, A_AAS: begin                                 // AX
        if(am[3:0] > 4'd9 || af_in) begin
            // (AX + 106h / AX - 106h: the carry / borrow of AL +- 6 reaches AH, as on a 486 and in QEMU)
            r = op == A_AAA ? { 16'd0, am[15:8] + 8'd1 + { 7'd0, am[7:0] > 8'hF9 }, am[7:0] + 8'd6 }
                            : { 16'd0, am[15:8] - 8'd1 - { 7'd0, am[7:0] < 8'h06 }, am[7:0] - 8'd6 };
            r = { 16'd0, r[15:8], 4'd0, r[3:0] }; af_bcd = 1'b1; cf_bcd = 1'b1;
        end
        else begin r = { 16'd0, am[15:8], 4'd0, am[3:0] }; af_bcd = 1'b0; cf_bcd = 1'b0; end
        result = r; flags_out = fl(1'b0, r & 32'hFF, 2'd0, af_bcd, cf_bcd); fmask = 6'b111111;
    end

    A_BT, A_BTS, A_BTR, A_BTC: begin                    // b = bit number (masked to the size by the caller)
        n = sz == 2'd1 ? { 1'b0, bm[3:0] } : bm[4:0];
        c = am[n];
        r = op == A_BTS ? am | (32'd1 << n) : op == A_BTR ? am & ~(32'd1 << n) : op == A_BTC ? am ^ (32'd1 << n) : am;
        result = r & msk; flags_out = { flags_in[5:1], c }; fmask = 6'b000001;
    end
    A_BSF, A_BSR: begin                                 // ZF = source is 0; result undefined then (keeps a)
        if(bm == 32'd0) begin result = am; flags_out = { flags_in[5], flags_in[4], 1'b1, flags_in[2:0] }; fmask = 6'b001000; end
        else begin
            r = 32'd0;
            if(op == A_BSF) begin for(i = 31; i >= 0; i = i - 1) if(bm[i]) r = i; end
            else            begin for(i = 0; i < 32; i = i + 1) if(bm[i]) r = i; end
            result = r; flags_out = { flags_in[5], flags_in[4], 1'b0, flags_in[2:0] }; fmask = 6'b001000;
        end
    end
    A_BSWAP: begin result = { am[7:0], am[15:8], am[23:16], am[31:24] }; fmask = 6'b000000; end
    default: ;
    endcase
end

wire _unused = &{ 1'b0, w, 1'b0 };
endmodule
