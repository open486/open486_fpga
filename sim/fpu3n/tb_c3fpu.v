// tb_c3fpu: the whole CPU <-> FPU queue protocol - c3_fpu (W's side: CF writes, START / DATA / ABORT, rewinds, the
// drain to MARK, store-queue fills, FWAIT / FNSTSW AX / #MF) + c3_fpx + fpu3n - under random W timing, faults and
// store-queue drain. The testbench is W and the store queue:
//   * W takes micro-ops from E (e_go, the same cycle W's micro-op commits or later) and commits them when nothing
//     holds it (c3_fpu's fp_hold, a full store queue, a random walk / port delay, an integer load waiting for the
//     queue's pending entries - Quake's `imul eax,[ebp+4]` behind FSTP m32);
//   * faults, from a stream of their own (+fseed): #PF on a store piece (after the queue drained, as W's walk) - the
//     START already sent, so c3_fpu ABORTs - with the handler's retry; a load piece's walk restart (undo) or #PF;
//     #NM before an instruction (a C_EXC micro-op that faults at once); with +gp also faults that do not wait for the
//     queue on the first piece (E's #GP: no START yet) - on a later piece W holds it until the queue is empty (c3_commit
//     w_xwt), +gpnow faults at once (the rule's absence: older pending pieces dropped with the ABORT); with +burst a retry faults
//     again half the time, its handler short (ABORTs back to back while the FPU is still behind: several MARKs due);
//   * the store queue: 4 entries, pending ones (x87 pieces) filled by fp_fill in order, the head written out at a
//     random rate once filled; integer stores between them.
// The program (+pseed) is the x87 mix of tb_fpx plus FNSAVE ... FRSTOR (an IRQ handler's: FRSTOR's data is what the
// queue's fills gave FNSAVE), FLDCW (sometimes unmasking: #MF with CR0.NE, handler FNCLEX), FNSTSW AX, FWAIT.
// Faults do not change what the program stores: every fill (instruction, piece, data, skip) and every FNSTSW AX value is
// logged to +log=FILE, and the log must equal the one of a run without faults (+noflt) and any other timing (+tseed,
// +jseed with C3_JITTER) - a store piece lost, duplicated or shifted shows there; a hang stops the run (watchdog).
//   iverilog -g2012 -s tb_c3fpu -I hw/rtl/cpu/core3 -I hw/rtl/fpu3 -DFPU3N [-DC3_JITTER] sim/fpu3n/tb_c3fpu.v
//            hw/rtl/cpu/core3/c3_fpu.v hw/rtl/fpu3/fpu3n*.v hw/rtl/fpu/fpu_decode.v
//   vvp tb +pseed=1 +tseed=1 +fseed=1 [+jseed=N] +n=5000 +log=a.log      (tools/core3/c3fpu_sweep.sh runs seeds)
`timescale 1ns/1ps
`include "c3_defs.vh"
module tb_c3fpu;
reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

// ---------------------------------------------------------------- the DUT
reg              e_go = 0;
reg  [`UW-1:0]   e_u = 0;
reg  [31:0]      e_lin = 0;
reg              wv = 0;
reg  [`UW-1:0]   wu = 0;
reg  [63:0]      wld = 0;
reg  [31:0]      cr0 = 32'h0000_0011;
wire             fp_hold, fp_mf, fp_ld, fp_skip, fp_fill, fp_fskip, fp_axp, w_sdok, irq13;
wire [31:0]      fp_d, fp_fdat;
wire             sq_pend;
wire             w_flt, undo, cmt;
c3_fpu dut(.clk(clk), .rst_n(rst_n), .clk_fpu(clk), .e_go(e_go), .e_u(e_u), .e_lin(e_lin),
           .w_v(wv), .w_u(wu), .w_ld(wld), .cmt(cmt), .undo(undo), .w_flt(w_flt), .cr0(cr0), .vm(1'b0),
           .cs_sel(16'h0008), .cs_base(32'd0),
           .fp_hold(fp_hold), .fp_mf(fp_mf), .fp_ld(fp_ld), .fp_d(fp_d), .fp_skip(fp_skip), .fp_axp(fp_axp), .w_sdok(w_sdok),
           .fp_fill(fp_fill), .fp_fskip(fp_fskip), .fp_fdat(fp_fdat), .sq_pend(sq_pend), .irq13(irq13));

integer pseed = 1, tseed = 1, fseed = 1, nins = 5000, noflt = 0, gp = 0, gpnow = 0, quake = 0, burst = 0;
integer t1, t2, f1;
integer cyc = 0, last_prog = 0;
integer cur_i = 0, cur_k = 0;
integer lf;
reg [8*256-1:0] lname;
always @(posedge clk) cyc <= cyc + 1;

// ---------------------------------------------------------------- the store queue (4 entries, in order)
reg        q_p [0:3];               // pending (x87: data from the FPU)
reg        q_s [0:3];               // filled with SKIP
reg [31:0] q_d [0:3];
reg [31:0] q_id [0:3];              // instruction number << 8 | piece (x87), or ~0 (integer)
reg        q_sv [0:3];              // the piece belongs to an FNSAVE (its data goes to the save image)
integer    sq_n = 0;
reg [31:0] sv_img [0:31];
reg        sv_on = 0;               // the instruction in W is an FNSAVE
integer    n_fill = 0, n_ax = 0, n_pf = 0, n_rs = 0, n_nm = 0, n_mf = 0, n_gp = 0, n_dep = 0, n_ist = 0;
function anyp(input dummy); integer j; begin anyp = 0; for (j = 0; j < 4; j = j + 1) if (j < sq_n && q_p[j]) anyp = 1; end endfunction
reg sq_pend_r = 0;
assign sq_pend = sq_pend_r;
wire       w_st = wv && wu[`U_MEM] == `M_ST;
wire       w_fp = wv && wu[`U_CLS] == `C_FPU;

// W's plan for its micro-op (set with e_go)
reg [2:0]  pl;                      // 0 none, 1 #PF after the queue drained, 2 a load walk restart (undo, queue drained),
                                    // 3 a fault at once (#NM / #GP), 4 an integer load that waits for no pending entry
reg [2:0]  n_pl = 0;
integer    rdy = 0, n_rdy = 0;      // W's micro-op may go on from this cycle
wire       qdry  = sq_n == 0;
wire       flt_now = wv && ((pl == 3'd1 && qdry && cyc >= rdy) || pl == 3'd3);
wire       rs_now  = wv && pl == 3'd2 && qdry && cyc >= rdy;
assign     w_flt = flt_now || fp_mf;                        // (c3_commit: fp_mf is one of W's faults)
assign     undo  = rs_now || w_flt;
wire       hold_tb = wv && (cyc < rdy || (w_st && sq_n == 4) || (pl == 3'd4 && sq_pend) || pl == 3'd1 || pl == 3'd2);
assign     cmt   = wv && ~hold_tb && ~fp_hold && ~undo;

// the store queue's cycle (fills: the oldest pending entry; the head written out once filled; W's push at the end)
reg [31:0] ax_v, w_id = 0, w_ii = 0;
reg        w_sv = 0;
always @(posedge clk) if (rst_n) begin : sqc
    integer j, fi, at;
    reg pop;
    if (fp_fill) begin
        fi = -1;
        for (j = 3; j >= 0; j = j - 1) if (j < sq_n && q_p[j]) fi = j;
        if (fi < 0) begin $display("ERROR %0t fill with no pending entry", $time); $finish; end
        q_p[fi] = 0; q_s[fi] = fp_fskip; q_d[fi] = fp_fdat;
        $fdisplay(lf, "fill %0d.%0d %h%s", q_id[fi] >> 8, q_id[fi] & 255, fp_fdat, fp_fskip ? " skip" : "");
        if (q_sv[fi]) sv_img[q_id[fi] & 31] = fp_fskip ? 32'd0 : fp_fdat;
        n_fill = n_fill + 1; last_prog = cyc;
    end
    pop = sq_n != 0 && !q_p[0] && !(fp_fill && fi == 0) && (($random(t2) & 3) != 0);
    if (pop) begin
        for (j = 0; j < 3; j = j + 1) begin q_p[j] = q_p[j+1]; q_s[j] = q_s[j+1]; q_d[j] = q_d[j+1]; q_id[j] = q_id[j+1]; q_sv[j] = q_sv[j+1]; end
        sq_n = sq_n - 1;
    end
    if (cmt && w_st) begin
        at = sq_n;
        if (at > 3) begin $display("ERROR %0t store queue overflow", $time); $finish; end
        q_p[at] = w_fp; q_s[at] = 0; q_d[at] = 0; q_sv[at] = w_fp && w_sv;
        q_id[at] = w_fp ? w_id : 32'hFFFF_FFFF;
        sq_n = sq_n + 1;
        if (!w_fp) n_ist = n_ist + 1;
    end
    sq_pend_r <= anyp(0);
    if (cmt || undo) last_prog = cyc;
    if (fp_ld) ax_v = fp_d;
    if (cmt && w_fp && wu[`U_IMM] & 32'h8000) begin $fdisplay(lf, "ax %0d %h", w_ii, ax_v[15:0]); n_ax = n_ax + 1; end
end
// W
always @(posedge clk) begin
    if (e_go) begin wv <= 1; wu <= e_u; pl <= n_pl; rdy <= n_rdy; w_id <= { cur_i[23:0], 8'd0 } | cur_k; w_sv <= sv_on; w_ii <= cur_i; end
    else if (cmt || undo) wv <= 0;
end

// ---------------------------------------------------------------- micro-ops
reg  [10:0]  g_op;
wire [4:0]   g_n;
wire [26:0]  g_wm;
wire         g_ld, g_st, g_ctl, g_ax;
fpu_decode gdec(.opcode(g_op), .op16(1'b0), .n(g_n), .word_mask(g_wm), .load(g_ld), .store(g_st), .ctrl(g_ctl), .ax(g_ax));
function [`UW-1:0] fpu_uop(input [10:0] o, input integer k, input integer n, input wm, input ld, input st, input ctl, input ax);
    reg [`UW-1:0] u; reg mem, wild;
    begin
        u = 0; mem = o[7:6] != 2'b11 && n != 0;
        wild = mem && ((o[10:8] == 3'd1 && (o[5:3] == 3'd4 || o[5:3] == 3'd5)) || (o[10:8] == 3'd5 && o[5:3] == 3'd4));
        u[`U_CLS] = `C_FPU; u[`U_LAST] = !mem || k == n - 1;
        u[`U_IMM] = { 11'd0, st, mem && wm, wild, 1'b0, ~ctl, ax, mem && st, mem && ld, k == 0, 1'b0, o };
        if (mem) begin u[`U_MEM] = st ? `M_ST : `M_LD; u[`U_MLEN] = wm ? 4'd2 : 4'd4; end
        u[`U_NXT] = 32'h0001_0000 + cur_i * 8; u[`U_ILEN] = 4'd3; u[`U_PM] = 1'b1;
        fpu_uop = u;
    end
endfunction
function [`UW-1:0] int_uop(input integer kind);     // 0 a plain micro-op, 1 a load, 2 a store, 3 #NM (C_EXC)
    reg [`UW-1:0] u;
    begin
        u = 0; u[`U_CLS] = kind == 3 ? `C_EXC : `C_ALU; u[`U_LAST] = 1'b1;
        if (kind == 1) begin u[`U_MEM] = `M_LD; u[`U_MLEN] = 4'd4; end
        if (kind == 2) begin u[`U_MEM] = `M_ST; u[`U_MLEN] = 4'd4; end
        if (kind == 3) u[`U_IMM] = 32'd7;
        u[`U_NXT] = 32'h0001_0000 + cur_i * 8; u[`U_ILEN] = 4'd2; u[`U_PM] = 1'b1;
        int_uop = u;
    end
endfunction

function [`UW-1:0] fwait_uop(input dummy);
    reg [`UW-1:0] u;
    begin u = 0; u[`U_CLS] = `C_FPU; u[`U_IMM] = 32'h0002_0000; u[`U_LAST] = 1'b1; u[`U_NXT] = 32'h0001_0000 + cur_i * 8;
          u[`U_ILEN] = 4'd1; u[`U_PM] = 1'b1; fwait_uop = u; end
endfunction

// ---------------------------------------------------------------- W's driver
task tgap(input integer mx); integer g; begin g = ($random(t1) & 255) % (mx + 1); repeat (g) @(negedge clk); end endtask
// put a micro-op into W at this negedge (W empty or committing, nothing undone)
task put(input [`UW-1:0] u, input [2:0] p, input [63:0] d, input integer dl);
    begin
        e_go = 1; e_u = u; n_pl = p; n_rdy = cyc + 1 + dl; e_lin = 32'h0004_0000 + cur_i * 16;
        @(posedge clk); #1; e_go = 0; wld = d;
    end
endtask
// wait until W's micro-op leaves: 1 committed, 2 undone (at that negedge)
task leave(output integer r); integer w; begin
    w = 0; r = 0;
    while (r == 0) begin
        @(negedge clk);
        if (undo) r = 2; else if (cmt) r = 1;
        w = w + 1;
    end
end endtask
// a slot for the next micro-op: at once (the cycle the last one committed) or a few cycles later
task slot(input integer r); begin if (r == 2 || ($random(t1) & 1)) begin @(negedge clk); tgap(3); end end endtask

// operand data (program stream)
function [31:0] r32(input integer kind); reg [31:0] r; begin
    r = $random(pseed);
    case (kind)
    0: r32 = { r[31], 8'd96 + { 2'd0, r[29:24] }, r[22:0] };
    1: r32 = { r[31], 8'd127 + { 4'd0, r[27:24] }, r[22:0] };
    2: r32 = (r[3:0] == 0) ? 32'h0 : (r[3:0] == 1) ? 32'h7F80_0000 : (r[3:0] == 2) ? 32'h7FC0_0000 :
             (r[3:0] == 3) ? { 9'd0, r[22:0] } : { r[31], 8'd1 + { 1'b0, r[30:24] }, r[22:0] };
    default: r32 = { {16{r[15]}}, r[15:0] };
    endcase
end endfunction
function [63:0] r64(input integer kind); reg [31:0] a, b; begin
    a = $random(pseed); b = $random(pseed);
    case (kind)
    0: r64 = { a[31], 11'd1008 + { 5'd0, a[29:24] }, a[19:0], b };
    1: r64 = { a[31], 11'd1023 + { 7'd0, a[27:24] }, a[19:0], b };
    default: r64 = (a[3:0] == 0) ? 64'h0 : (a[3:0] == 1) ? 64'h7FF0_0000_0000_0000 : { a[31], 11'd1 + { 1'b0, a[30:21] }, a[19:0], b };
    endcase
end endfunction

reg [31:0] pd [0:31];
integer    rr;
// one x87 instruction, with its faults and retries; FRSTOR (rst) takes the save image
task x87(input [10:0] o, input rst);
    integer n, k, nmu, done, ftry, fk, fkind;
    reg [63:0] d64; reg wm, ld, st, ctl, ax; reg [4:0] nn;
    begin
        g_op = o; #0.1; n = g_n; ld = g_ld; st = g_st; ctl = g_ctl; ax = g_ax;
        nmu = (o[7:6] != 2'b11 && n != 0) ? n : 1;
        // load data (the program's)
        d64 = (o[10:8] == 3'd4 || (o[10:8] == 3'd5 && o[5:3] == 3'd0)) ? r64($random(pseed) & 3) : 64'd0;
        for (k = 0; k < n; k = k + 1) begin
            if (rst) pd[k] = sv_img[k];
            else if (o[10:8] == 3'd4 || (o[10:8] == 3'd5 && o[5:3] == 3'd0)) pd[k] = k ? d64[63:32] : d64[31:0];
            else if (o[10:8] == 3'd1 && o[5:3] == 3'd5)
                pd[k] = (($random(pseed) & 15) == 0) ? 32'h0360 + ($random(pseed) & 32'h0C1F) : 32'h037F | (($random(pseed) & 3) << 10);
            else if (o[10:8] == 3'd3 || o[10:8] == 3'd2 || o[10:8] == 3'd6 || o[10:8] == 3'd7) pd[k] = r32(3);
            else pd[k] = r32($random(pseed) & 3);
        end
        sv_on = o == { 3'd5, 8'h30 };
        if ($test$plusargs("tr")) $display("[tb] %0t i %0d op %h n %0d", $time, cur_i, o, n);
        // the faults this instruction meets (fault stream; none in +noflt): a piece and a kind
        ftry = 0;
        done = 0;
        while (!done) begin
            fk = -1; fkind = 0;
            if (!noflt && ftry < 3 && (($random(f1) & 7) == 0 || (burst && ftry != 0 && ($random(f1) & 1)))) begin
                fk = ($random(f1) & 31) % nmu;
                if (($random(f1) & 7) == 0) fkind = 3;                                  // #NM before it
                else if (gp && ($random(f1) & 3) == 0) fkind = 2;                       // #GP (no queue wait)
                else if (ld && nmu > 0 && o[7:6] != 2'b11) fkind = ($random(f1) & 1) ? 4 : 1;   // walk restart / #PF
                else if (st && o[7:6] != 2'b11) fkind = 1;                              // #PF on a store piece
            end
            if (fkind == 3) begin                                                        // #NM: C_EXC faults in W
                put(int_uop(3), 3'd3, 0, 0); leave(rr); n_nm = n_nm + 1; ftry = ftry + 1;
                @(negedge clk); tgap(40); fkind = 0; fk = -1;
            end
            cur_k = 0;
            for (k = 0; k < nmu && !done; k = k + 1) begin
                cur_k = k;
                put(fpu_uop(o, k, n, g_wm_at(o, k), ld, st, ctl, ax),
                    (k == fk) ? (fkind == 1 ? 3'd1 : fkind == 4 ? 3'd2 : fkind == 2 ? ((k == 0 || gpnow) ? 3'd3 : 3'd1) : 3'd0) : 3'd0,
                    { 32'd0, ld ? pd[k] : 32'd0 }, (($random(t1) & 7) == 0) ? ($random(t1) & 63) : 0);
                leave(rr);
                if (rr == 2) begin
                    if (fp_mf) begin                                                     // #MF: the handler's FNCLEX, then again
                        n_mf = n_mf + 1;
                        @(negedge clk); tgap(20);
                        x87({ 3'd3, 8'hE2 }, 0);
                        sv_on = o == { 3'd5, 8'h30 };
                    end else begin
                        if (k == fk && fkind == 1) n_pf = n_pf + 1;
                        else if (k == fk && fkind == 4) n_rs = n_rs + 1;
                        else n_gp = n_gp + 1;
                        ftry = ftry + 1;
                        @(negedge clk); tgap((fkind == 4 || burst) ? 4 : 60);
                    end
                    k = nmu + 1;                                                         // (retry from piece 0)
                end
                else if (k == nmu - 1) done = 1;
                else slot(rr);
            end
        end
        sv_on = 0;
        cur_i = cur_i + 1;
    end
endtask
function g_wm_at(input [10:0] o, input integer k); begin g_op = o; g_wm_at = g_wm[k]; end endfunction

// the program's integer work around the x87: plain micro-ops, stores, a load that waits for the pending entries
task ints; integer m, j, r; begin
    m = $random(pseed) & 3;
    for (j = 0; j < m; j = j + 1) begin
        r = $random(pseed) & 7;
        put(int_uop(r < 3 ? 2 : r < 5 ? 1 : 0), r == 5 || r == 6 ? 3'd4 : 3'd0, 0, 0);
        if (r == 5 || r == 6) n_dep = n_dep + 1;
        leave(rr); cur_i = cur_i + 1; slot(rr);
    end
end endtask

// ---------------------------------------------------------------- instruction mix (tb_fpx's, plus FNSAVE / FRSTOR, FWAIT, FNSTSW AX)
integer sel, depth = 0, i, ne = 0;
reg [10:0] op;
reg [2:0]  ri;
task pick; begin
    sel = $random(pseed) & 63;
    ri = 3'd1 + ($random(pseed) % 3 + 3) % 3;
    if (quake && sel < 40) begin
        case (sel % 8)
        0: op = { 3'd1, 8'h00 }; 1: op = { 3'd0, 8'h08 }; 2: op = { 3'd0, 8'hC9 }; 3: op = { 3'd1, 8'h18 };
        4: op = { 3'd1, 8'h00 }; 5: op = { 3'd1, 8'h18 }; 6: op = { 3'd3, 8'h00 }; default: op = { 3'd1, 8'h10 };
        endcase
    end else case (sel % 32)
        0: op = { 3'd1, 8'h00 };  1: op = { 3'd5, 8'h00 };  2: op = { 3'd3, 8'h00 };  3: op = { 3'd7, 8'h00 };
        4: op = { 3'd1, 8'h10 };  5: op = { 3'd1, 8'h18 };  6: op = { 3'd5, 8'h10 };  7: op = { 3'd5, 8'h18 };
        8: op = { 3'd0, 8'h08 };  9: op = { 3'd0, 8'h00 };  10: op = { 3'd4, 8'h20 }; 11: op = { 3'd4, 8'h08 };
        12: op = { 3'd0, 8'hC8 } | ri; 13: op = { 3'd0, 8'hC0 } | ri; 14: op = { 3'd1, 8'hC8 } | ri; 15: op = { 3'd1, 8'hC0 } | ri;
        16: op = { 3'd6, 8'hC8 } | ri; 17: op = { 3'd6, 8'hC0 } | ri; 18: op = { 3'd5, 8'hD8 } | ri; 19: op = { 3'd0, 8'h10 };
        20: op = { 3'd1, 8'hE0 }; 21: op = { 3'd1, 8'hE8 }; 22: op = { 3'd1, 8'hEE }; 23: op = { 3'd7, 8'hE0 };
        24: op = { 3'd1, 8'hFA }; 25: op = { 3'd3, 8'h18 }; 26: op = { 3'd1, 8'h38 }; 27: op = { 3'd5, 8'h38 };
        28: op = { 3'd1, 8'h28 }; 29: op = { 3'd3, 8'hE2 }; 30: op = { 3'd7, 8'h18 }; default: op = { 3'd2, 8'h08 };
    endcase
end endtask
function integer eff(input [10:0] o);
    if (o[7:6] != 2'b11)
        eff = ((o[10:8] == 3'd1 || o[10:8] == 3'd5 || o[10:8] == 3'd3 || o[10:8] == 3'd7) && o[5:3] == 3'd0) ? 1 :
              ((o[10:8] == 3'd1 || o[10:8] == 3'd5 || o[10:8] == 3'd3 || o[10:8] == 3'd7) && o[5:3] == 3'd3) ? -1 :
              (o[10:8] == 3'd0 && o[5:3] == 3'd3) ? -1 : 0;
    else
        eff = (o[10:8] == 3'd1 && (o[7:3] == 5'b11000 || o[7:0] == 8'hE8 || o[7:0] == 8'hEE)) ? 1 :
              (o[10:8] == 3'd6 || (o[10:8] == 3'd5 && o[7:3] == 5'b11011)) ? -1 : 0;
endfunction

always @(posedge clk) if (rst_n && $test$plusargs("tr")) begin
    if (dut.fpx.go_st) $display("[fpx] %0t START %h dv %b d %h", $time, dut.fpx.h[15:5], dut.fpx.h[2], dut.fpx.h[127:96]);
    if (dut.fpx.go_in) $display("[fpx] %0t din %h", $time, dut.fpx.h[127:96]);
    if (dut.fpx.go_ab) $display("[fpx] %0t ABORT", $time);
    if (dut.fpx.rf_we) $display("[fpx] %0t RF %0d %h", $time, dut.fpx.rf_wd[33:32], dut.fpx.rf_wd[31:0]);
    if (dut.push) $display("[cpu] %0t push st %b ab %b dv %b op %h d %h", $time, dut.e_st, dut.pushA, dut.pushL && dut.ldp, dut.im[10:0], dut.e_dat);
end
task dump; begin
    $display("  W: v %b cls %0d imm %h pl %0d rdy %0d (cyc %0d) hold_tb %b fp_hold %b | sq n %0d pend %b%b%b%b",
             wv, wu[`U_CLS], wu[`U_IMM], pl, rdy, cyc, hold_tb, fp_hold, sq_n, q_p[0], q_p[1], q_p[2], q_p[3]);
    $display("  c3_fpu: wp %0d cp %0d sent %0d open %b snt %b dcnt %0d rp %0d rf_wp %0d lag %0d wildp %b go_r %b hr %b",
             dut.wp, dut.cp, dut.sent, dut.open, dut.snt, dut.dcnt, dut.rp, dut.rf_wp, dut.lag, dut.wildp, dut.go_r, dut.hr);
    $display("  fpx: st %0d k %0d r_n %0d h_v %b h %h busy %b idle %b cf_rp %0d started %0d",
             dut.fpx.st, dut.fpx.k, dut.fpx.r_n, dut.fpx.h_v, dut.fpx.h[15:0], dut.fpx.busy, dut.fpx.idle, dut.fpx.cf_rp, dut.fpx.started);
    $display("  ctl: a_v %b a_op %h a_nin %0d a_n %0d sbusy %b outing %b nout %0d o_n %0d s_v %b rd_v %b is_v %b tbusy %b tdead %b pend %h acc_hold %b cbusy %b ser_wait %b",
             dut.fpx.fpu_inst.ctl.a_v, dut.fpx.fpu_inst.ctl.a_op, dut.fpx.fpu_inst.ctl.a_nin, dut.fpx.fpu_inst.ctl.a_n, dut.fpx.fpu_inst.ctl.sbusy,
             dut.fpx.fpu_inst.ctl.outing, dut.fpx.fpu_inst.ctl.nout, dut.fpx.fpu_inst.ctl.o_n, dut.fpx.fpu_inst.ctl.s_v,
             dut.fpx.fpu_inst.ctl.rd_v, dut.fpx.fpu_inst.ctl.is_v, dut.fpx.fpu_inst.ctl.tbusy, dut.fpx.fpu_inst.ctl.tdead,
             dut.fpx.fpu_inst.ctl.pend, dut.fpx.fpu_inst.ctl.acc_hold, dut.fpx.fpu_inst.ctl.cbusy, dut.fpx.fpu_inst.ctl.ser_wait);
end endtask
always @(posedge clk) if (rst_n && cyc - last_prog > 20000) begin
    $display("ERROR %0t HANG: nothing committed, undone or filled for 20000 cycles (instruction %0d)", $time, cur_i);
    dump; $finish;
end

initial begin
    if (!$value$plusargs("pseed=%d", pseed)) pseed = 1;
    if (!$value$plusargs("tseed=%d", tseed)) tseed = 1;
    if (!$value$plusargs("fseed=%d", fseed)) fseed = 1;
    if (!$value$plusargs("n=%d", nins)) nins = 5000;
    if (!$value$plusargs("log=%s", lname)) lname = "c3fpu.log";
    noflt = $test$plusargs("noflt"); gp = $test$plusargs("gp"); quake = $test$plusargs("quake"); burst = $test$plusargs("burst"); gpnow = $test$plusargs("gpnow");
    t1 = tseed * 7 + 1; t2 = tseed * 13 + 2; f1 = fseed * 11 + 5;
    ne = $random(pseed) & 1;
    cr0 = ne ? 32'h0000_0031 : 32'h0000_0011;
    lf = $fopen(lname, "w");
    $fdisplay(lf, "pseed %0d ne %0d", pseed, ne);
    repeat (4) @(posedge clk); rst_n = 1; repeat (4) @(posedge clk);
    @(negedge clk);
    for (i = 0; i < nins; i = i + 1) begin
        if (($random(pseed) & 127) == 0 && depth <= 8) begin                    // an IRQ handler's FNSAVE ... FRSTOR
            x87({ 3'd5, 8'h30 }, 0); slot(rr);
            ints;
            put(int_uop(1), 3'd4, 0, 0); leave(rr); cur_i = cur_i + 1; slot(rr);   // (FRSTOR reads the image: the fills first)
            x87({ 3'd5, 8'h20 }, 1); slot(rr);
        end
        pick;
        if (depth + eff(op) > 8 || depth + eff(op) < 0 || (depth < 4 && op[7:6] == 2'b11 && op[10:8] != 3'd1)) begin
            if (depth >= 6) op = { 3'd5, 8'hD8 }; else op = { 3'd1, 8'hE8 };
        end
        depth = depth + eff(op);
        x87(op, 0);
        slot(rr);
        if (($random(pseed) & 15) == 0) begin                                    // FWAIT
            put(fwait_uop(0), 3'd0, 0, 0); leave(rr);
            if (rr == 2) begin n_mf = n_mf + 1; @(negedge clk); tgap(20); x87({ 3'd3, 8'hE2 }, 0); end
            cur_i = cur_i + 1;
            slot(rr);
        end
        ints;
        if (i % 2000 == 1999) $display("[tb_c3fpu] %0d instructions, %0d cycles", i + 1, cyc);
    end
    // (the last commit's push lands at the next edge; then everything sent must come back)
    repeat (4) @(negedge clk);
    while (sq_n != 0 || dut.dcnt != 0 || dut.rp != dut.rf_wp || dut.cp != dut.fpx.cf_rp || dut.fpx.h_v || !dut.fpx.idle) @(negedge clk);
    $fdisplay(lf, "end");
    $fclose(lf);
    $display("[tb_c3fpu] PASS %0d instructions, %0d fills, %0d AX, faults: %0d #PF %0d walk %0d #NM %0d #MF %0d #GP; %0d waits on pending, %0d integer stores, %0d cycles (NE %0d)",
             nins, n_fill, n_ax, n_pf, n_rs, n_nm, n_mf, n_gp, n_dep, n_ist, cyc, ne);
    $finish;
end
endmodule
