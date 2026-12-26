// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_slow: core 3's multi-cycle unit in E: the rare ALU functions (cpu_alu: RCL RCR SHLD SHRD DAA DAS AAA AAS BT*
// BSF BSR BSWAP), the multiplier (IMUL / MUL, AAD) and the divider (DIV / IDIV, AAM). E starts it with registered
// operands and holds until `done` (a register); every result is a register, so E's commit path sees no long logic.
//   ALU: operands registered, cpu_alu, result registered: done 2 cycles after start.
//   MUL: operands registered, product (DSP, two register stages), flags registered: done 5 cycles after start.
//   DIV: operands, magnitudes (two cycles: a 64-bit negate in 32-bit halves), one quotient bit a cycle (8 / 16 / 32),
//   signs, overflow: done n + 7.
// lo / hi: the result's low / high part (MUL: product, DIV: quotient / remainder; 8-bit MUL / DIV / AAM / AAD: AX in
// lo). `de`: a divide error (#DE: divisor 0 or quotient overflow) - E raises it.
module c3_slow(
    input               clk,
    input               rst_n,
    input               start,
    input       [1:0]   kind,               // 0 ALU, 1 MUL, 2 DIV
    input       [4:0]   op,                 // ALU: cpu_alu function; MUL: 0 / 1 IMUL (truncated), 2 MUL, 3 IMUL wide, 4 AAD; DIV: 0 DIV, 1 IDIV, 2 AAM
    input       [1:0]   sz,
    input       [31:0]  a, b,
    input       [4:0]   cnt,
    input       [5:0]   fin,                // { OF, SF, ZF, AF, PF, CF }
    input               hi_ld,              // latch the dividend's high half (C_DIVH; also SHLD / SHRD's CL count)
    input               cdh,                // ALU: the count is the latched value's low 5 bits (SHLD / SHRD r/m, r, CL)
    input       [31:0]  hi_in,
    output reg          done,
    output              dnx,                // (cyc) done is 1 in the next cycle
    output      [31:0]  lo,
    output reg  [31:0]  hi,
    output      [5:0]   fl, fm,
    output reg          de
);
localparam [1:0] K_ALU = 2'd0, K_MUL = 2'd1, K_DIV = 2'd2;
function [31:0] sext(input [31:0] v, input [1:0] s);
    sext = s == 2'd0 ? { {24{v[7]}}, v[7:0] } : s == 2'd1 ? { {16{v[15]}}, v[15:0] } : v;
endfunction
function [31:0] zext(input [31:0] v, input [1:0] s);
    zext = s == 2'd0 ? { 24'd0, v[7:0] } : s == 2'd1 ? { 16'd0, v[15:0] } : v;
endfunction
function par(input [7:0] v); par = ~^v; endfunction

reg  [31:0] dh;                         // the dividend's high half (C_DIVH)
reg  [1:0]  r_k, r_sz;
reg  [4:0]  r_op, r_cnt;
reg  [31:0] r_a, r_b;
reg  [5:0]  r_fin;
reg  [3:0]  st;                         // 0 idle; ALU 1, 10; MUL 1-4; DIV 1, 7, 8 setup, 2 overflow, 5 iterate, 6, 9 fix-up
reg  [31:0] n_hi, n_lo, dvs;            // DIV setup: the dividend (2n bits), the divisor (sign-extended)
reg         sn, sd, nz;
reg  [31:0] fq, fr;                     // DIV: quotient / remainder with their signs
reg  [5:0]  it;
// (step 4) the ALU's result has registers of its own (a_lo / a_fl / a_fm: one source, no mux before them); the outputs
// pick them or the multiplier / divider's (m_lo / m_fl / m_fm) by a register (`r_al`: the last operation was an ALU one)
reg  [31:0] a_lo, m_lo;
reg  [5:0]  a_fl, a_fm, m_fl, m_fm;
reg         r_al;
assign lo = r_al ? a_lo : m_lo;
assign fl = r_al ? a_fl : m_fl;
assign fm = r_al ? a_fm : m_fm;

// ALU
wire [31:0] alu_r;
wire [5:0]  alu_f, alu_m;
c3_slowalu alu(.op(r_op), .sz(r_sz), .a(r_a), .b(r_b), .cnt(r_cnt), .flags_in(r_fin), .result(alu_r), .flags_out(alu_f), .fmask(alu_m));

// multiplier: 33 x 33 signed (unsigned MUL: zero-extended operands)
reg  signed [32:0] m_a, m_b;
reg  signed [65:0] p1, p;
// divider
reg  [32:0] dr;                         // partial remainder
reg  [31:0] dl, dq, dd;                 // dividend low bits (next bit at 31), quotient, divisor magnitude
reg         dsq, dsr;                   // quotient / remainder negative (IDIV)
wire [32:0] dt  = { dr[31:0], dl[31] };
wire [33:0] dif = { 1'b0, dt } - { 2'b00, dd };
wire [5:0]  nb  = r_sz == 2'd0 ? 6'd8 : r_sz == 2'd1 ? 6'd16 : 6'd32;

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin st <= 4'd0; done <= 1'b0; de <= 1'b0; end
    else begin
        done <= 1'b0;
        if(start) begin st <= kind == K_MUL ? 4'd2 : 4'd1; de <= 1'b0; end    // (cyc: MUL's operands are prepared at start)
        else case(st)
        4'd1: if(r_k == K_ALU) st <= 4'd10; else st <= r_k == K_MUL ? 4'd2 : 4'd7;
        4'd10: begin st <= 4'd0; done <= 1'b1; end
        4'd7: st <= 4'd8;
        4'd8: st <= 4'd2;
        4'd2: if(r_k == K_MUL) st <= 4'd3; else st <= 4'd5;
        4'd3: st <= 4'd4;
        4'd4: begin st <= 4'd0; done <= 1'b1; end
        4'd5: if(it == 6'd1) st <= 4'd6;
        4'd6: st <= 4'd9;
        4'd9: begin st <= 4'd0; done <= 1'b1; end
        default: st <= 4'd0;
        endcase
        // divide error: unsigned overflow found at setup (high half >= divisor), signed at the end
        if(st == 4'd2 && r_k == K_DIV && dr[31:0] >= { 1'b0, dd }) de <= 1'b1;
        if(st == 4'd6 && r_k == K_DIV && r_op == 5'd1 &&
           (dsq ? (dq > (32'd1 << (nb - 6'd1))) : (dq >= (32'd1 << (nb - 6'd1))))) de <= 1'b1;
    end
end

assign dnx = st == 4'd10 || st == 4'd4 || st == 4'd9;
wire [31:0] ah8 = { 24'd0, r_a[15:8] };
wire [7:0]  aad_s = r_a[7:0] + p[7:0];
wire [31:0] sa = sext(r_a, r_sz), sb = sext(r_b, r_sz);
wire [31:0] xa = sext(a, sz), xb = sext(b, sz);
always @(posedge clk) begin
    if(hi_ld) dh <= hi_in;
    if(start) begin
        r_k <= kind; r_op <= op; r_sz <= sz; r_a <= a; r_b <= b; r_cnt <= cdh ? dh[4:0] : cnt; r_fin <= fin;
        r_al <= kind == K_ALU;
    end
    // ALU result: (sys100 X1) after two clocks (st 1, 10) - build_pc.tcl gives r_* -> a_lo / a_fl / a_fm two clocks, so these
    // registers may be loaded in st 10 only
    if(st == 4'd10) begin a_lo <= alu_r; a_fl <= alu_f; a_fm <= alu_m; end
    // MUL: the operands at start (cyc: was st 1), st 2 product, st 3 product register, st 4 flags
    if(start && kind == K_MUL) begin
        case(op)
        5'd2:    begin m_a <= { 1'b0, zext(a, sz) }; m_b <= { 1'b0, zext(b, sz) }; end
        5'd4:    begin m_a <= { 1'b0, 24'd0, a[15:8] }; m_b <= { 25'd0, b[7:0] }; end        // AAD: AH * imm8
        default: begin m_a <= { xa[31], xa }; m_b <= { xb[31], xb }; end
        endcase
    end
    p1 <= m_a * m_b;
    p  <= p1;
    if(st == 4'd4 && r_k == K_MUL) begin
        m_fm <= 6'b100001; m_fl <= r_fin;
        case(r_op)
        5'd2: begin                                     // MUL: CF = OF = high half non-zero
            m_lo <= r_sz == 2'd0 ? { 16'd0, p[15:0] } : r_sz == 2'd1 ? { 16'd0, p[15:0] } : p[31:0];
            hi <= r_sz == 2'd1 ? { 16'd0, p[31:16] } : p[63:32];
            m_fl[5] <= r_sz == 2'd0 ? |p[15:8] : r_sz == 2'd1 ? |p[31:16] : |p[63:32];
            m_fl[0] <= r_sz == 2'd0 ? |p[15:8] : r_sz == 2'd1 ? |p[31:16] : |p[63:32];
        end
        5'd4: begin                                     // AAD: AL = AL + AH * imm8, AH = 0; SF ZF PF
            m_lo <= { 24'd0, aad_s };
            m_fm <= 6'b111111; m_fl <= { 1'b0, aad_s[7], aad_s == 8'd0, 1'b0, par(aad_s), 1'b0 };    // (OF AF CF undefined)
        end
        default: begin                                  // IMUL: CF = OF = the product does not fit the size (sign-extended)
            m_lo <= r_sz == 2'd0 ? { 16'd0, p[15:0] } : r_sz == 2'd1 ? { 16'd0, p[15:0] } : p[31:0];
            hi <= r_sz == 2'd1 ? { 16'd0, p[31:16] } : p[63:32];
            m_fl[5] <= r_sz == 2'd0 ? ~(&p[15:7] || ~|p[15:7]) : r_sz == 2'd1 ? ~(&p[31:15] || ~|p[31:15]) : ~(&p[63:31] || ~|p[63:31]);
            m_fl[0] <= r_sz == 2'd0 ? ~(&p[15:7] || ~|p[15:7]) : r_sz == 2'd1 ? ~(&p[31:15] || ~|p[31:15]) : ~(&p[63:31] || ~|p[63:31]);
        end
        endcase
    end
    // DIV: st 1 the operands, st 7 the low half's and the divisor's magnitudes, st 8 the high half's and the
    // alignment, st 2 the first compare (overflow), st 5 iterate, st 6 signs, st 9 results
    if(st == 4'd1 && r_k == K_DIV) begin
        if(r_op == 5'd2) begin n_lo <= { 24'd0, r_a[7:0] }; n_hi <= 32'd0; dvs <= { 24'd0, r_b[7:0] }; sn <= 1'b0; sd <= 1'b0; end
        else begin
            n_lo <= r_sz == 2'd0 ? { {16{r_a[15]}}, r_a[15:0] } : r_sz == 2'd1 ? { dh[15:0], r_a[15:0] } : r_a;
            n_hi <= dh;
            dvs  <= r_op == 5'd1 ? sb : zext(r_b, r_sz);
            sn <= r_op == 5'd1 && (r_sz == 2'd0 ? r_a[15] : r_sz == 2'd1 ? dh[15] : dh[31]);
            sd <= r_op == 5'd1 && (r_sz == 2'd0 ? r_b[7] : r_sz == 2'd1 ? r_b[15] : r_b[31]);
        end
    end
    if(st == 4'd7) begin
        nz <= n_lo == 32'd0;
        if(sn) n_lo <= 32'd0 - n_lo;
        dd <= (sd ? 32'd0 - dvs : dvs) & (r_sz == 2'd0 || r_op == 5'd2 ? 32'hFF : r_sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF);
    end
    if(st == 4'd8) begin : dsetup
        reg [31:0] h;
        h = sn ? ~n_hi + { 31'd0, nz } : n_hi;
        dr <= r_sz == 2'd0 || r_op == 5'd2 ? { 25'd0, n_lo[15:8] } : r_sz == 2'd1 ? { 17'd0, n_lo[31:16] } : { 1'b0, h };
        dl <= r_sz == 2'd0 || r_op == 5'd2 ? { n_lo[7:0], 24'd0 } : r_sz == 2'd1 ? { n_lo[15:0], 16'd0 } : n_lo;
        dsq <= sn ^ sd; dsr <= sn; dq <= 32'd0;
        it <= r_op == 5'd2 ? 6'd8 : nb;
    end
    if(st == 4'd5) begin
        if(~dif[33]) dr <= dif[32:0]; else dr <= dt;
        dl <= { dl[30:0], 1'b0 }; dq <= { dq[30:0], ~dif[33] }; it <= it - 6'd1;
    end
    if(st == 4'd6) begin fq <= dsq ? 32'd0 - dq : dq; fr <= dsr ? 32'd0 - dr[31:0] : dr[31:0]; end
    if(st == 4'd9) begin
        m_fm <= 6'b111111; m_fl <= 6'b111110;           // DIV / IDIV: OF SF ZF AF PF set, CF clear (undefined: an Intel 486's
                                                        // values, as core 2 - unchanged flags look like a Cyrix, the 5/2 test)
        if(r_op == 5'd2) begin                          // AAM: AH = quotient, AL = remainder; SF ZF PF of AL
            m_lo <= { 16'd0, dq[7:0], dr[7:0] }; m_fm <= 6'b111111;
            m_fl <= { 1'b0, dr[7], dr[7:0] == 8'd0, 1'b0, par(dr[7:0]), 1'b0 };
        end
        else if(r_sz == 2'd0) m_lo <= { 16'd0, fr[7:0], fq[7:0] };
        else begin m_lo <= fq; hi <= fr; end
    end
end
wire _unused = &{ 1'b0, it[5], 1'b0 };
// synthesis translate_off
// (X1) the two-clock path's rule: the ALU's inputs did not change at the last clock edge before the result is taken
reg [77:0] rx_q;
always @(posedge clk) begin
    rx_q <= { r_op, r_sz, r_a, r_b, r_cnt[0], r_fin };
    if(rst_n && st == 4'd10 && rx_q !== { r_op, r_sz, r_a, r_b, r_cnt[0], r_fin }) $display("[c3] ERROR %0t slow ALU inputs moved", $time);
end
// synthesis translate_on
endmodule
