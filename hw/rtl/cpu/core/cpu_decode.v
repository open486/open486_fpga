// cpu_decode: x86 instruction decoder (486 instruction set), combinational.
//
// From up to 16 instruction bytes (byte 0 in [7:0]) it finds the prefixes, the one- or
// two-byte opcode, ModR/M, SIB, displacement and immediate(s), and the total length - all
// at once, with no cycle per prefix. `need` is the number of bytes the instruction needs;
// `ready` says they are all in the window (`avail` bytes valid). An instruction longer
// than 15 bytes is #UD... strictly #GP on a 486; `too_long` reports it.
//
// Operand / address size: default from the code segment (`code32`), toggled by 66h / 67h.
module cpu_decode #(
    parameter NOPFX = 0                 // 1: no prefixes (the caller knows there are none): positions fixed, no prefix scan
)(
    input       [127:0] win,            // byte i in [8i+7:8i]
    input       [4:0]   avail,          // valid bytes in win (0..16)
    input               code32,         // CS.D
    output              ready,
    output      [4:0]   need,           // total length (1..15, or 16 if too long)
    output              too_long,
    // prefixes
    output              p_opsize, p_adsize, p_lock, p_rep, p_repne,
    output              p_seg_valid,
    output      [2:0]   p_seg,          // ES CS SS DS FS GS = 0..5
    output      [3:0]   n_prefix,
    // opcode
    output              two_byte,       // 0Fh escape
    output      [7:0]   opcode,
    output              has_modrm,
    output      [7:0]   modrm,
    output      [1:0]   mod,
    output      [2:0]   rf,             // ModR/M reg field
    output      [2:0]   rm,
    output              has_sib,
    output      [7:0]   sib,
    output      [31:0]  disp,           // sign-extended
    output      [31:0]  imm,            // first immediate (zero-extended; sign-extend by the user where the opcode says)
    output      [15:0]  imm2,           // second immediate: ENTER's imm8 / far pointer's selector
    output      [2:0]   imm_len,        // bytes of the first immediate
    output              op32,           // 32-bit operand size
    output              ad32            // 32-bit address size
);

//------------------------------------------------------------------------------ prefixes
function [7:0] B(input [4:0] i); B = win[8*i +: 8]; endfunction
function is_prefix(input [7:0] b);
    is_prefix = b == 8'h66 || b == 8'h67 || b == 8'hF0 || b == 8'hF2 || b == 8'hF3 ||
                b == 8'h26 || b == 8'h2E || b == 8'h36 || b == 8'h3E || b == 8'h64 || b == 8'h65;
endfunction

// count leading prefix bytes (at most 15 checked; more is "too long")
// (T59) in parallel: pm[k] = bytes 0..k are all prefixes; np = the number of leading prefixes (a priority encode of
// pm), each prefix flag from the bytes pm covers - was a serial count, then the flags of the bytes below that count
// (the front of every decoder path, 58.8 MHz). The serial form stays below as a simulation check.
reg [3:0] np;
reg       pre_end;
integer   k;
reg [14:0] pp, pm;
`ifndef SYNTHESIS
reg [3:0] np_s; reg pre_end_s;
`endif
always @(*) begin
    for(k = 0; k < 15; k = k + 1) pp[k] = (NOPFX == 0) && is_prefix(B(k[4:0]));
    pm[0] = pp[0];
    for(k = 1; k < 15; k = k + 1) pm[k] = pm[k-1] && pp[k];
    pre_end = !pm[14];
    np = 4'd0;
    for(k = 0; k < 15; k = k + 1) if(pm[k]) np = k[3:0] + 4'd1;
`ifndef SYNTHESIS
    // the serial form (before T59), compared in the same block
    np_s = 4'd0; pre_end_s = 1'b0;
    if(NOPFX != 0) pre_end_s = 1'b1;
    else for(k = 0; k < 15; k = k + 1)
        if(!pre_end_s && is_prefix(B(k[4:0]))) np_s = np_s + 4'd1; else pre_end_s = 1'b1;
    if(np_s !== np || pre_end_s !== pre_end) $display("cpu_decode: ERROR: prefix count %0d/%b, serial %0d/%b", np, pre_end, np_s, pre_end_s);
`endif
end
assign n_prefix = np;

reg ps_op, ps_ad, ps_lock, ps_rep, ps_repne, ps_sv; reg [2:0] ps_seg;
always @(*) begin
    ps_op = 0; ps_ad = 0; ps_lock = 0; ps_rep = 0; ps_repne = 0; ps_sv = 0; ps_seg = 3'd3;
    for(k = 0; k < 15; k = k + 1) if(pm[k]) begin
        case(B(k[4:0]))
        8'h66: ps_op = 1;
        8'h67: ps_ad = 1;
        8'hF0: ps_lock = 1;
        8'hF2: begin ps_repne = 1; ps_rep = 0; end         // the last of F2 / F3 counts
        8'hF3: begin ps_rep = 1; ps_repne = 0; end
        8'h26: begin ps_sv = 1; ps_seg = 3'd0; end         // the last segment prefix counts
        8'h2E: begin ps_sv = 1; ps_seg = 3'd1; end
        8'h36: begin ps_sv = 1; ps_seg = 3'd2; end
        8'h3E: begin ps_sv = 1; ps_seg = 3'd3; end
        8'h64: begin ps_sv = 1; ps_seg = 3'd4; end
        default: begin ps_sv = 1; ps_seg = 3'd5; end
        endcase
    end
end
assign p_opsize = ps_op; assign p_adsize = ps_ad; assign p_lock = ps_lock; assign p_rep = ps_rep;
assign p_repne = ps_repne; assign p_seg_valid = ps_sv; assign p_seg = ps_seg;
assign op32 = code32 ^ ps_op;
assign ad32 = code32 ^ ps_ad;

//------------------------------------------------------------------------------ opcode
wire [4:0] o0 = { 1'b0, np };
assign two_byte = B(o0) == 8'h0F;
wire [4:0] om = two_byte ? o0 + 5'd2 : o0 + 5'd1;        // where ModR/M would be
assign opcode = two_byte ? B(o0 + 5'd1) : B(o0);
wire [7:0] op = opcode;

// ModR/M presence
function mr1(input [7:0] o);        // one-byte map
    casez(o)
    8'b00???0??: mr1 = 1'b1;        // 00-03 08-0B 10-13 ... 38-3B (ALU r/m)
    8'h62, 8'h63, 8'h69, 8'h6B, 8'hC0, 8'hC1, 8'hC4, 8'hC5, 8'hC6, 8'hC7,
    8'hD0, 8'hD1, 8'hD2, 8'hD3, 8'hF6, 8'hF7, 8'hFE, 8'hFF: mr1 = 1'b1;
    8'b1000????: mr1 = 1'b1;        // 80-8F
    8'b11011???: mr1 = 1'b1;        // D8-DF (x87)
    default: mr1 = 1'b0;
    endcase
endfunction
function mr2(input [7:0] o);        // two-byte map
    casez(o)
    8'h00, 8'h01, 8'h02, 8'h03, 8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h26,
    8'hA3, 8'hA4, 8'hA5, 8'hAB, 8'hAC, 8'hAD, 8'hAF, 8'hB0, 8'hB1, 8'hB2, 8'hB3, 8'hB4, 8'hB5,
    8'hB6, 8'hB7, 8'hBA, 8'hBB, 8'hBC, 8'hBD, 8'hBE, 8'hBF, 8'hC0, 8'hC1: mr2 = 1'b1;
    8'b1001????: mr2 = 1'b1;        // 90-9F SETcc
    default: mr2 = 1'b0;
    endcase
endfunction
assign has_modrm = two_byte ? mr2(op) : mr1(op);
assign modrm = B(om);
assign mod = modrm[7:6];
assign rf  = modrm[5:3];
assign rm  = modrm[2:0];

// SIB and displacement
assign has_sib = has_modrm && ad32 && mod != 2'b11 && rm == 3'b100;
assign sib = B(om + 5'd1);
wire [4:0] dpos = om + 5'd1 + { 4'd0, has_sib };
reg  [2:0] dlen;
always @(*) begin
    dlen = 3'd0;
    if(has_modrm && mod != 2'b11) begin
        if(ad32) begin
            if(mod == 2'b01) dlen = 3'd1;
            else if(mod == 2'b10) dlen = 3'd4;
            else if(rm == 3'b101 || (has_sib && sib[2:0] == 3'b101)) dlen = 3'd4;
        end
        else begin
            if(mod == 2'b01) dlen = 3'd1;
            else if(mod == 2'b10) dlen = 3'd2;
            else if(rm == 3'b110) dlen = 3'd2;
        end
    end
end
// moffs forms (A0-A3): an address-size displacement without ModR/M
wire       moffs = ~two_byte && op[7:2] == 6'b101000;
wire [2:0] dl = moffs ? (ad32 ? 3'd4 : 3'd2) : dlen;
wire [4:0] mlen = has_modrm ? 5'd1 + { 4'd0, has_sib } : 5'd0;
wire [4:0] dstart = has_modrm ? dpos : om;               // (moffs: right after the opcode)
wire [7:0] db0 = B(dstart), db1 = B(dstart + 5'd1), db2 = B(dstart + 5'd2), db3 = B(dstart + 5'd3);
assign disp = (dl == 3'd1) ? { {24{db0[7]}}, db0 } :
              (dl == 3'd2) ? { {16{db1[7]}}, db1, db0 } :
              (dl == 3'd4) ? { db3, db2, db1, db0 } : 32'd0;

// immediates
wire [2:0] v = op32 ? 3'd4 : 3'd2;          // operand-size immediate
reg  [2:0] il; reg [2:0] il2;
always @(*) begin
    il = 3'd0; il2 = 3'd0;
    if(~two_byte) begin
        casez(op)
        8'b00???100, 8'h6A, 8'h6B, 8'h80, 8'h82, 8'h83, 8'hA8, 8'b10110???, 8'hC0, 8'hC1, 8'hC6,
        8'hCD, 8'hD4, 8'hD5, 8'b111000??, 8'hE4, 8'hE5, 8'hE6, 8'hE7, 8'hEB, 8'b0111????: il = 3'd1;
        8'b00???101, 8'h68, 8'h69, 8'h81, 8'hA9, 8'b10111???, 8'hC7, 8'hE8, 8'hE9: il = v;
        8'hC2, 8'hCA: il = 3'd2;
        8'hC8: begin il = 3'd2; il2 = 3'd1; end                 // ENTER imm16, imm8
        8'h9A, 8'hEA: begin il = v; il2 = 3'd2; end             // far pointer: offset, selector
        8'hF6: il = (rf == 3'd0 || rf == 3'd1) ? 3'd1 : 3'd0;
        8'hF7: il = (rf == 3'd0 || rf == 3'd1) ? v : 3'd0;
        default: il = 3'd0;
        endcase
    end
    else begin
        casez(op)
        8'b1000????: il = v;                                    // Jcc rel16/32
        8'hA4, 8'hAC, 8'hBA: il = 3'd1;
        default: il = 3'd0;
        endcase
    end
end
assign imm_len = il;
wire [4:0] ipos = dstart + { 2'd0, dl };
assign imm = (il == 3'd1) ? { 24'd0, B(ipos) } :
             (il == 3'd2) ? { 16'd0, B(ipos + 5'd1), B(ipos) } :
             (il == 3'd4) ? { B(ipos + 5'd3), B(ipos + 5'd2), B(ipos + 5'd1), B(ipos) } : 32'd0;
// (T55) the second immediate belongs to three one-byte opcodes without ModR/M or displacement (ENTER, far JMP / CALL
// ptr): it starts right after the first, at om + il - not through ipos (ModR/M, SIB, displacement length: the whole
// length decode in front of the byte select, -0.48 ns at 55 MHz into d_imm2 / n_imm2)
wire       op_enter = ~two_byte && op == 8'hC8;
wire       op_far   = ~two_byte && (op == 8'h9A || op == 8'hEA);
wire [4:0] i2pos    = op_enter ? om + 5'd2 : om + { 2'd0, v };
assign imm2 = op_enter ? { 8'd0, B(i2pos) } : op_far ? { B(i2pos + 5'd1), B(i2pos) } : 16'd0;

wire [5:0] total = { 1'b0, om } + { 1'b0, mlen } + { 3'd0, dl } + { 3'd0, il } + { 3'd0, il2 };
assign too_long = ~pre_end || total > 6'd15;
assign need     = too_long ? 5'd16 : total[4:0];
assign ready    = avail >= need;                     // (too long: need = 16, a full window)

endmodule
