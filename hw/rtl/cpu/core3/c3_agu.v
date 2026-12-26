// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_agu: stage A1 of core 3 (docs/CORE3_PIPELINE.md sections 4, 5): the micro-op from the queue; register read;
// the linear address; the early ALU; register steps.
//
// Two forwarded read ports, X (base / early operand 1 / the stepped register) and Y (index / early operand 2). The
// forwarding is decided a cycle ahead (registered): at every edge A1 works out, for the registers its micro-op will
// read in the next cycle, which stage will then hold the youngest writer - A2, M, E or W, their result or their
// register step - from the stages' destination fields and this cycle's go / hold signals; else the value of the
// register file after this edge (`xrf`: the file read with W's write of this edge passed through). In A1's cycle
// an operand is then a one-hot AND-OR of registers (two logic levels) ahead of the adders. A writer whose result
// is not known (computed in E; an IN in W waiting for its port) is "not ok": an address or a register step then
// waits here (own(A1): the AGI wait) - the selects follow the writer down the stages while A1 waits; an early
// result is just not early (E computes it).
// Operands A and B (for E) are read from the register file only: every older writer still in flight commits later,
// and each stage from A2 to E takes W's value when W writes the operand's register (operand refresh).
// Address: X (masked to a selector's table offset with XM) + Y << SC + DISP, as a
// carry-save step and one carry chain. 16-bit address arithmetic (A16) takes a second cycle through the same adder:
// the 16-bit offset (`a1_ea`) + SB. The queue's read folds what D2 leaves as two parts (D2 has no adder on its way
// to the queue): DISP + SB (the segment base; not A16) and a relative branch's NXT + TGT.
// Early results (32-bit only): MOV r, r / imm; ADD OR AND SUB XOR INC DEC with registers / immediates; and the register step of PUSH / POP / CALL / RET / string elements (SPW: X + SPD into register SPR,
// always computed - the micro-op waits for X).
`include "c3_defs.vh"
module c3_agu(
    input               clk,
    input               rst_n,
    input               flush,
    // micro-op queue
    input       [`UW-1:0] q_head,
    input               q_any,
    output              q_pop,
    // stage control
    input               hold_a1, hold_a2, hold_m, hold_e, hold_w,
`ifdef PROFILE_WHY
    output              why_p2,             // (PROFILE_WHY: c3_why)
`endif
    output              own_a1,
    output reg          a1_v,
    // register file, W's writes of this edge, and the forwarding sources (`SW records, c3_defs.vh)
    input       [511:0] gpr,
    input               wr_en,
    input       [3:0]   wr_idx,
    input       [31:0]  wr_val,
    input               sp_en,
    input       [3:0]   sp_idx,
    input       [31:0]  sp_val,
    input       [`SW-1:0] s_a2, s_m, s_e, s_w,
    // to A2
    output reg  [`UW-1:0] a1_u,
    output      [31:0]  o_lin,
    output      [31:0]  o_res,
    output              o_rok,
    output      [31:0]  o_spv,
    output      [31:0]  o_va,
    output      [31:0]  o_vb
);
reg         a1_ph;                      // A16: the offset is computed (a1_ea)
reg  [15:0] a1_ea;
reg  [8:0]  xs, ys, xa, xae, ya;        // forwarding selects: X (raw); address X bits 15:3 / the others; address Y
reg  [31:0] xrf, yrf;
reg         xea;                        // address X: a1_ea (A16's second step)
reg  [31:0] a1_d;                       // the address's constant: DISP (+ SB), or SB in A16's second step                   // the register file's values (after the last edge's writes)
reg  [1:0]  ek;                         // early ALU: the other results' kind (0 MOV, 1 OR, 2 AND, 3 XOR)
reg         eadd_k, es;                 // ... an add / subtract; a subtract
reg  [31:0] ei;                         // ... the immediate (inverted for a subtract)
wire [31:0] rf [0:15];
genvar g;
generate for(g = 0; g < 16; g = g + 1) begin : rfr assign rf[g] = gpr[g*32 +: 32]; end endgenerate

//==============================================================================================================
// operands: one-hot AND-OR of registers
//==============================================================================================================
wire [31:0] v0 = s_a2[`S_RES], v1 = s_a2[`S_SPV], v2 = s_m[`S_RES], v3 = s_m[`S_SPV];
wire [31:0] v4 = s_e[`S_RES],  v5 = s_e[`S_SPV],  v6 = s_w[`S_RES], v7 = s_w[`S_SPV];
wire [8:0]  okv = { 1'b1, 1'b1, s_w[`S_OK], 1'b1, s_e[`S_OK], 1'b1, s_m[`S_OK], 1'b1, s_a2[`S_OK] };
wire        xok = |(xs & okv), yok = |(ys & okv);
wire [31:0] X, Y, axm, axe, AYr;
c3_ao aox(.s(xs), .v0(v0), .v1(v1), .v2(v2), .v3(v3), .v4(v4), .v5(v5), .v6(v6), .v7(v7), .r(xrf), .e(1'b0), .ev(32'd0), .o(X));
c3_ao aoy(.s(ys), .v0(v0), .v1(v1), .v2(v2), .v3(v3), .v4(v4), .v5(v5), .v6(v6), .v7(v7), .r(yrf), .e(1'b0), .ev(32'd0), .o(Y));
c3_ao aom(.s(xa), .v0(v0), .v1(v1), .v2(v2), .v3(v3), .v4(v4), .v5(v5), .v6(v6), .v7(v7), .r(xrf), .e(xea), .ev({ 16'd0, a1_ea }), .o(axm));
c3_ao aoe(.s(xae), .v0(v0), .v1(v1), .v2(v2), .v3(v3), .v4(v4), .v5(v5), .v6(v6), .v7(v7), .r(xrf), .e(xea), .ev({ 16'd0, a1_ea }), .o(axe));
c3_ao aoa(.s(ya), .v0(v0), .v1(v1), .v2(v2), .v3(v3), .v4(v4), .v5(v5), .v6(v6), .v7(v7), .r(yrf), .e(1'b0), .ev(32'd0), .o(AYr));
wire [31:0] AX  = { axe[31:16], axm[15:3], axe[2:0] };
wire [31:0] AY;                         // AYr << SC: one LUT6 a bit (4 data + 2 select)
c3_scl scl(.v(AYr), .sc(a1_u[`U_SC]), .o(AY));

wire        mem   = a1_u[`U_MEM] != `M_NONE;
wire        agu   = mem || a1_u[`U_CLS] == `C_LEA || a1_u[`U_CLS] == `C_INVLPG;     // (C_INVLPG: step 3)
wire        xv    = a1_u[`U_XV], yv = a1_u[`U_YV];
wire        needx = xv && (agu || a1_u[`U_SPW]) && ~a1_ph;
wire        needy = yv && agu && ~a1_ph;
wire        a16m  = a1_u[`U_A16] && mem;
wire        xyok  = (~needx || xok) && (~needy || yok);
`ifdef PROFILE_WHY
assign why_p2 = xyok;
`endif
assign own_a1 = a1_v && (~xyok || (a16m && ~a1_ph));

// address: AX + AY + D (carry-save, one carry chain); phase 2 of A16: a1_ea + SB
wire [31:0] D    = a1_d;
wire [31:0] sum0;
c3_add3 add3(.a(AX), .b(AY), .d(D), .s(sum0));
assign o_lin = sum0;

// early ALU
// (decoded at the queue read: ek kind, es subtract, ei the immediate - inverted for a subtract; the add's result
// and the others' meet in one LUT after the carry chain)
wire [31:0] eb   = a1_u[`U_EYI] ? a1_u[`U_IMM] : Y;
wire [31:0] eadd = X + (a1_u[`U_EYI] ? ei : es ? ~Y : Y) + { 31'd0, es };
reg  [31:0] eoth;
always @(*) case(ek)
    2'd1:    eoth = X | eb;
    2'd2:    eoth = X & eb;
    2'd3:    eoth = X ^ eb;
    default: eoth = a1_u[`U_EYI] ? a1_u[`U_IMM] : yv ? Y : X;      // (cyc: Y - XCHG r32, r32)
endcase
assign o_res = eadd_k ? eadd : eoth;
assign o_rok = a1_u[`U_ERL] && (~xv || xok) && (~yv || a1_u[`U_EYI] || yok);
// register step (A16: a 16-bit stack / address size - the register wraps, the upper half stays)
// (one adder: a bit between the halves blocks the carry for A16, and the upper half adds 0 - no mux after the sum)
wire [17:0] spd  = a1_u[`U_SPD];
wire [15:0] sph  = a1_u[`U_A16] ? 16'd0 : { {14{spd[17]}}, spd[17:16] };
wire [32:0] spn  = { X[31:16], ~a1_u[`U_A16], X[15:0] } + { sph, 1'b0, spd[15:0] };
assign o_spv = { spn[32:17], spn[15:0] };

// operands for E: the register file, or W's value when W writes the register now
function [32:0] wv(input [3:0] rr);
    reg hr, hs;
    begin
        hr = s_w[`S_V] && s_w[`S_WR] && s_w[`S_RD] == rr;
        hs = s_w[`S_V] && s_w[`S_SPW] && s_w[`S_SPR] == rr;
        wv = { hr || hs, hr ? s_w[`S_RES] : s_w[`S_SPV] };
    end
endfunction
wire [32:0] aw = wv(a1_u[`U_RA]), bw = wv(a1_u[`U_RB]);
assign o_va = aw[32] ? aw[31:0] : rf[a1_u[`U_RA]];
assign o_vb = bw[32] ? bw[31:0] : rf[a1_u[`U_RB]];

//==============================================================================================================
// the next cycle's forwarding selects
//==============================================================================================================
assign q_pop = q_any && (~a1_v || ~hold_a1) && ~flush;
// The holds are the late signals here (the hold chain runs from W back to A1): everything else is matched from
// registers for both micro-ops A1 can hold next (its own while it waits, or the queue's head), and the holds pick.
// Next cycle, stage k holds the micro-op of stage k - 1 if that one goes, or its own if it waits (never both: a
// waiting valid stage makes the one behind it wait).
// a stage's writer fields: { valid, wr, rd, spw, spr }
function [10:0] wf(input [`SW-1:0] s); wf = { s[`S_V], s[`S_WR], s[`S_RD], s[`S_SPW], s[`S_SPR] }; endfunction
wire [10:0] f_a1 = { a1_v, a1_u[`U_WR], a1_u[`U_RD], a1_u[`U_SPW], a1_u[`U_SPR] };
wire [10:0] w_a2 = wf(s_a2), w_m = wf(s_m), w_e = wf(s_e), w_w = wf(s_w);
// { result, step } match of register rr in a stage's writer fields (the result wins: a write of RD = SPR)
function [1:0] mt(input [10:0] f, input [3:0] rr);
    reg hr;
    begin hr = f[10] && f[9] && f[8:5] == rr; mt = { hr, ~hr && f[10] && f[4] && f[3:0] == rr }; end
endfunction
// one-hot select over { a2 res, a2 step, m res, m step, e res, e step, w res, w step, register file }
function [8:0] pri(input [1:0] ma, input [1:0] mm, input [1:0] me, input [1:0] mw);
    pri = |ma ? { 7'd0, ma[0], ma[1] } : |mm ? { 5'd0, mm[0], mm[1], 2'd0 } : |me ? { 3'd0, me[0], me[1], 4'd0 } :
          |mw ? { 1'b0, mw[0], mw[1], 6'd0 } : 9'h100;
endfunction
// next-cycle select for register rr; own = A1 keeps its micro-op (then A1 does not move into A2)
function [8:0] fsel(input [3:0] rr, input own);
    reg [1:0] h1, h2, hm, he, hw;
    begin
        h1 = mt(f_a1, rr); h2 = mt(w_a2, rr); hm = mt(w_m, rr); he = mt(w_e, rr); hw = mt(w_w, rr);
        fsel = pri((own ? 2'd0 : h1) | (hold_a2 ? h2 : 2'd0), (hold_a2 ? 2'd0 : h2) | (hold_m ? hm : 2'd0),
                   (hold_m ? 2'd0 : hm) | (hold_e ? he : 2'd0), (hold_e ? 2'd0 : he) | (hold_w ? hw : 2'd0));
    end
endfunction
// the register file after this edge (W's writes passed through)
function [31:0] wt(input [3:0] rr, input [31:0] v);
    wt = (wr_en && wr_idx == rr) ? wr_val : (sp_en && sp_idx == rr) ? sp_val : v;
endfunction
wire        keep = a1_v && hold_a1;                 // A1 keeps its micro-op (else it takes the queue's head)
wire [3:0]  qrx = q_head[`U_RX], qry = q_head[`U_RY], arx = a1_u[`U_RX], ary = a1_u[`U_RY];
wire [8:0]  sxq = fsel(qrx, 1'b0), syq = fsel(qry, 1'b0), sxa = fsel(arx, 1'b1), sya = fsel(ary, 1'b1);
wire        aph = a1_ph || (a16m && xyok);            // (kept: A1's next phase)
always @(posedge clk) begin
    xs  <= keep ? sxa : sxq;
    ys  <= keep ? sya : syq;
    xa  <= keep ? ((a1_u[`U_XV] && ~aph) ? sxa : 9'd0) : (q_head[`U_XV] ? sxq : 9'd0);
    xae <= keep ? ((a1_u[`U_XV] && ~aph && ~a1_u[`U_XM]) ? sxa : 9'd0) : ((q_head[`U_XV] && ~q_head[`U_XM]) ? sxq : 9'd0);
    ya  <= keep ? ((a1_u[`U_YV] && ~aph) ? sya : 9'd0) : (q_head[`U_YV] ? syq : 9'd0);
    xea <= keep && aph;
    xrf <= keep ? wt(arx, xrf) : wt(qrx, rf[qrx]);
    yrf <= keep ? wt(ary, yrf) : wt(qry, rf[qry]);
end

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin a1_v <= 1'b0; a1_ph <= 1'b0; end
    else if(flush) begin a1_v <= 1'b0; a1_ph <= 1'b0; end
    else if(q_pop) begin a1_v <= 1'b1; a1_ph <= 1'b0; end
    else begin
        if(~hold_a1) a1_v <= 1'b0;
        if(a1_v && a16m && ~a1_ph && xyok) a1_ph <= 1'b1;
    end
end
(* keep = "true" *) wire [31:0] q_disp = q_head[`U_DISP] + (q_head[`U_A16] ? 32'd0 : q_head[`U_SB]);   // (kept: the pop mux after the adder)
wire [31:0] q_tsum = q_head[`U_NXT] + q_head[`U_TGT];
wire [31:0] q_tgt  = q_head[`U_CLS] == `C_FARJ ? q_head[`U_TGT] : q_head[`U_T16] ? { 16'd0, q_tsum[15:0] } : q_tsum;
wire [5:0]  qc     = q_head[`U_CLS];
wire [4:0]  qo     = q_head[`U_OP];
always @(posedge clk) begin
    if(q_pop) begin
        a1_u <= q_head; a1_u[`U_DISP] <= q_disp; a1_u[`U_TGT] <= q_tgt;
        eadd_k <= qc != `C_MOV && qo != `A_OR && qo != `A_AND && qo != `A_XOR;
        ek <= qc == `C_MOV ? 2'd0 : qo == `A_OR ? 2'd1 : qo == `A_AND ? 2'd2 : 2'd3;
        es <= qc != `C_MOV && (qo == `A_SUB || qo == `A_DEC);
        ei <= qc == `C_LEA ? q_head[`U_DISP] : (qc != `C_MOV && (qo == `A_SUB || qo == `A_DEC)) ? ~q_head[`U_IMM] : q_head[`U_IMM];   // (cyc: LEA)
    end
    if(a1_v && a16m && ~a1_ph) a1_ea <= sum0[15:0];
    if(q_pop) a1_d <= q_disp; else if(a1_v && a16m && ~a1_ph && xyok) a1_d <= a1_u[`U_SB];
end
// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c3a") && a1_v)
    $display("[c3 A1] %0t eip %h ph %b hold %b keep %b rx %0d xs %b xa %b xea %b xrf %h X %h AX %h D %h lin %h qpop %b", $time,
             a1_u[`U_NXT] - { 28'd0, a1_u[`U_ILEN] }, a1_ph, hold_a1, keep, a1_u[`U_RX], xs, xa, xea, xrf, X, AX, D, sum0, q_pop);
// synthesis translate_on
endmodule

// A1's operand AND-OR: a one-hot select of the forwarding sources, as a two-level tree (three kept groups of three
// AND pairs, one LUT each; their OR, with an extra source e / ev).
module c3_ao(
    input       [8:0]   s,
    input       [31:0]  v0, v1, v2, v3, v4, v5, v6, v7, r,
    input               e,
    input       [31:0]  ev,
    output      [31:0]  o
);
(* keep = "true" *) wire [31:0] g0 = ({32{s[0]}} & v0) | ({32{s[1]}} & v1) | ({32{s[2]}} & v2);
(* keep = "true" *) wire [31:0] g1 = ({32{s[3]}} & v3) | ({32{s[4]}} & v4) | ({32{s[5]}} & v5);
(* keep = "true" *) wire [31:0] g2 = ({32{s[6]}} & v6) | ({32{s[7]}} & v7) | ({32{s[8]}} & r);
assign o = g0 | g1 | g2 | ({32{e}} & ev);
endmodule

// A three-input adder as one carry chain: bit i's propagate is (a ^ b ^ d)[i] ^ majority(a, b, d)[i - 1] - one LUT6 of
// the six inputs - and its generate input the first part (the carry-save step folded into the chain's LUTs).
// Synthesis: CARRY4 primitives (so the LUTs stay that shape); simulation: the sum.
module c3_add3(
    input       [31:0]  a, b, d,
    output      [31:0]  s
);
`ifdef SYNTHESIS
wire [31:0] x  = a ^ b ^ d;
wire [31:0] mj = (a & b) | (a & d) | (b & d);
wire [31:0] p  = x ^ { mj[30:0], 1'b0 };
wire [32:0] co;
assign co[0] = 1'b0;
genvar k;
generate for(k = 0; k < 8; k = k + 1) begin : ch
    wire [3:0] c4;
    CARRY4 c(.CO(c4), .O(s[k*4 +: 4]), .CI(k == 0 ? 1'b0 : co[k*4]), .CYINIT(1'b0), .DI(x[k*4 +: 4]), .S(p[k*4 +: 4]));
    assign co[k*4+4] = c4[3];
end endgenerate
`else
assign s = a + b + d;
`endif
endmodule

// v << sc (0-3): a 4:1 mux a bit, as one LUT6 each in synthesis (Vivado otherwise splits it in two levels).
module c3_scl(
    input       [31:0]  v,
    input       [1:0]   sc,
    output      [31:0]  o
);
wire [34:0] w = { v, 3'b000 };          // w[i + 3] = v[i]
genvar k;
generate for(k = 0; k < 32; k = k + 1) begin : b
`ifdef SYNTHESIS
    (* DONT_TOUCH = "yes" *) LUT6 #(.INIT(64'hFF00_F0F0_CCCC_AAAA)) l(.O(o[k]), .I0(w[k+3]), .I1(w[k+2]), .I2(w[k+1]), .I3(w[k]),
                                                                        .I4(sc[0]), .I5(sc[1]));
`else
    assign o[k] = sc == 2'd0 ? w[k+3] : sc == 2'd1 ? w[k+2] : sc == 2'd2 ? w[k+1] : w[k];
`endif
end endgenerate
endmodule
