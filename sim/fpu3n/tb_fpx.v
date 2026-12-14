// tb_fpx: c3_fpx + fpu3n under random CF / RF / snapshot timing (the Quake hard stall hunt).
// The testbench is c3_fpu's CPU side: it writes x87 instructions into CF (START with the first load piece, DATA pieces,
// commit pointer moves, rewinds of uncommitted entries, ABORT + retry of a store), drains RF at random, acknowledges
// snapshots at random, and waits like FWAIT / FNSTSW AX (snapshot count == instructions sent) at random points.
// Checks: no hang (watchdog: work outstanding and no progress), RF entry kinds in the order the stream implies (a store
// n pieces / skips, an ABORT a MARK). Logs every RF entry and every FNSTSW AX value to +log=<file>: the log depends on
// the program (+pseed) only, not on the timing (+tseed) nor on the fpx mode - compare logs across runs.
//   iverilog -g2012 -s tb_fpx -I hw/rtl/cpu/core3 -I hw/rtl/fpu3 -DFPU3N [-DC3_FPCLK] sim/fpu3n/tb_fpx.v
//            hw/rtl/cpu/core3/c3_fpu.v hw/rtl/fpu3/fpu3n*.v hw/rtl/fpu/fpu_decode.v
//   vvp tb +pseed=1 +tseed=1 +n=20000 +log=a.log
// +quake: Quake's two stall sequences dominate the mix (FILD m32 / FST m32 / FXCH / FMUL m32; FSTP m32 / FLD m32 / FMUL m32)
`timescale 1ns/1ps
`include "c3_defs.vh"
module tb_fpx;
reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

function [5:0] b2g(input [5:0] b); b2g = b ^ (b >> 1); endfunction

reg  [127:0] cf_mem [0:31];
reg  [5:0]   wp = 0, cp = 0, rp = 0;
wire [5:0]   cf_rp, cf_rpg, rf_wpg, rf_wpb;
wire [33:0]  rf_q;
reg          sn_ack = 0;
wire         sn_req, ferr;
wire [22:0]  sn_d;
c3_fpx fpx(.clk_fpu(clk), .rst_n(rst_n), .cf_wpg(b2g(cp)), .cf_wpb(cp), .cf_q(cf_mem[cf_rp[4:0]]), .cf_rp(cf_rp), .cf_rpg(cf_rpg),
           .rf_rpg(b2g(rp)), .rf_ra(rp[4:0]), .rf_q(rf_q), .rf_wpg(rf_wpg), .rf_wpb(rf_wpb),
           .sn_ack(sn_ack), .sn_req(sn_req), .sn_d(sn_d), .ferr(ferr));

// the generator's decode
reg  [10:0]  g_op;
wire [4:0]   g_n;
wire [26:0]  g_wm;
wire         g_ld, g_st, g_ctl, g_ax;
fpu_decode gdec(.opcode(g_op), .op16(1'b0), .n(g_n), .word_mask(g_wm), .load(g_ld), .store(g_st), .ctrl(g_ctl), .ax(g_ax));

integer pseed = 1, tseed = 1, nins = 20000, quake = 0, norew = 0, noab = 0, waitall = 0;
integer t1, t2, t3, t4;             // timing streams (producer, RF reader, snapshot, waits)
integer lf;
reg [8*256-1:0] lname;
integer cyc = 0, last_prog = 0;
integer sent = 0;                   // STARTs + ABORTs committed
integer n_rf = 0, n_st = 0, n_ab = 0, n_wait = 0, n_rew = 0, n_ld = 0;
reg [15:0] s_sw;                    // the last snapshot taken
reg [5:0]  s_cnt = 0;
integer    lag = 0;               // (as c3_fpu) sent - the snapshot's count: exact at a snapshot, saturating at 64
reg        hung = 0;
integer    n_stale = 0;

// expected RF kinds, in order: 0 piece-or-skip, 3 MARK
reg [1:0]  ex_k [0:4095];
integer    ex_w = 0, ex_r = 0;

always @(posedge clk) cyc <= cyc + 1;

// ---------------------------------------------------------------- RF reader
always @(posedge clk) if (rst_n) begin
    if (rp != rf_wpb && ($random(t2) & 3) != 0) begin
        if (ex_r == ex_w) begin $display("ERROR %0t RF entry kind %0d %h with nothing expected", $time, rf_q[33:32], rf_q[31:0]); $finish; end
        if ((ex_k[ex_r[11:0]] == 2'd3) != (rf_q[33:32] == 2'd3) || rf_q[33:32] == 2'd2) begin
            $display("ERROR %0t RF entry kind %0d, expected %s (entry %0d)", $time, rf_q[33:32], ex_k[ex_r[11:0]] == 2'd3 ? "MARK" : "a piece", ex_r);
            $finish;
        end
        $fdisplay(lf, "rf %0d %h", rf_q[33:32], rf_q[31:0]);
        ex_r <= ex_r + 1;
        rp <= rp + 6'd1; n_rf <= n_rf + 1; last_prog <= cyc;
    end
end
// ---------------------------------------------------------------- snapshot acknowledge (direct: the next cycle, as c3_fpu)
always @(posedge clk) if (rst_n) begin
`ifdef C3_FPX_DIRECT
    if (sn_req != sn_ack) begin sn_ack <= ~sn_ack; s_sw <= sn_d[16:1]; s_cnt <= sn_d[22:17]; lag <= (sent - sn_d[22:17]) & 63; end
`else
    if (sn_req != sn_ack && ($random(t3) & 1)) begin sn_ack <= ~sn_ack; s_sw <= sn_d[16:1]; s_cnt <= sn_d[22:17]; lag <= (sent - sn_d[22:17]) & 63; end
`endif
end
always @(posedge clk) if (fpx.take || fpx.rf_we) last_prog <= cyc;
always @(posedge clk) if (rst_n && $test$plusargs("slog")) begin
    if (fpx.go_st) $fdisplay(lf, "s %h %b %h", fpx.h[15:5], fpx.h[2], fpx.h[127:96]);
    if (fpx.go_in) $fdisplay(lf, "s din %h", fpx.h[127:96]);
    if (fpx.go_ab) $fdisplay(lf, "s abort");
end

// ---------------------------------------------------------------- the producer
task tick; begin @(posedge clk); #1; end endtask
task gap(input integer mx); integer g; begin g = $random(t1) & 255; g = g % (mx + 1); repeat (g) tick; end endtask
task room; begin while ((wp - cf_rp) > 6'd27) tick; end endtask
task push(input [127:0] e); begin room; cf_mem[wp[4:0]] = e; wp = wp + 6'd1; end endtask
task commit; begin cp = wp; tick; end endtask
// an FWAIT / FNSTSW AX: until the snapshot counts every instruction sent
task wait_caught(input do_log); integer w; begin
    w = 0;
    while (lag != 0 || sn_req != sn_ack) begin tick; w = w + 1;
        if (w > 200000) begin $display("ERROR %0t HANG waiting for the snapshot (sent %0d, snapshot %0d)", $time, sent, s_cnt); dump; $finish; end
    end
    if (do_log) $fdisplay(lf, "ax %0d %h", i, s_sw);
    if (fpx.started != sent[5:0] || !fpx.idle) begin
        n_stale = n_stale + 1;
        if (n_stale <= 5) $display("[tb_fpx] STALE %0t i %0d: waited %0d cycles, snapshot count %0d = sent %0d (mod 64), but fpx started %0d, idle %b",
                                   $time, i, w, s_cnt, sent, fpx.started, fpx.idle);
    end
    n_wait = n_wait + 1;
end endtask

function [127:0] ent(input [10:0] op, input st, input ab, input dv, input [31:0] d);
    ent = { d, 32'h0001_2000, 16'h0008, 32'h0000_1000, op, 1'b1, 1'b0, dv, ab, st };
endfunction

// operand data
function [31:0] r32(input integer kind); reg [31:0] r; begin
    r = $random(pseed);
    case (kind)
    0: r32 = { r[31], 8'd96 + { 2'd0, r[29:24] }, r[22:0] };                 // normal, |x| ~ 2^-31 .. 2^32
    1: r32 = { r[31], 8'd127 + { 4'd0, r[27:24] }, r[22:0] };                // 1 .. 2^16
    2: r32 = (r[3:0] == 0) ? 32'h0 : (r[3:0] == 1) ? 32'h7F80_0000 : (r[3:0] == 2) ? 32'h7FC0_0000 :
             (r[3:0] == 3) ? { 9'd0, r[22:0] } : { r[31], 8'd1 + { 1'b0, r[30:24] }, r[22:0] };   // specials, wide
    default: r32 = { {16{r[15]}}, r[15:0] };                                 // a small integer
    endcase
end endfunction
function [63:0] r64(input integer kind); reg [31:0] a, b; begin
    a = $random(pseed); b = $random(pseed);
    case (kind)
    0: r64 = { a[31], 11'd1008 + { 5'd0, a[29:24] }, a[19:0], b };
    1: r64 = { a[31], 11'd1023 + { 7'd0, a[27:24] }, a[19:0], b };
    default: r64 = (a[3:0] == 0) ? 64'h0 : (a[3:0] == 1) ? 64'h7FF0_0000_0000_0000 :
                   { a[31], 11'd1 + { 1'b0, a[30:21] }, a[19:0], b };
    endcase
end endfunction

integer depth = 0;                  // the x87 stack depth the program believes
integer i, k, sel, pk;
reg [63:0] d64;
reg [10:0] op;
reg [2:0]  ri;
reg [31:0] pd [0:31];
task send(input [10:0] o); integer nn, rw; reg [31:0] p0; begin
    g_op = o; #0.1;
    nn = g_n;
    if (g_ld) begin
        // pieces commit one a cycle (W), the last one makes the instruction visible; sometimes W undoes it first
        rw = (($random(t1) & 63) == 0) && !norew;
        d64 = (o[10:8] == 3'd4 || (o[10:8] == 3'd5 && o[5:3] == 3'd0)) ? r64($random(pseed) & 3) : 64'd0;
        for (k = 0; k < nn; k = k + 1) begin
            if (o[10:8] == 3'd4 || (o[10:8] == 3'd5 && o[5:3] == 3'd0)) pd[k] = k ? d64[63:32] : d64[31:0];
            else if (o[10:8] == 3'd1 && o[5:3] == 3'd5) pd[k] = (($random(pseed) & 7) == 0) ? 32'h0360 + ($random(pseed) & 32'h0C1F) : 32'h037F | (($random(pseed) & 3) << 10);
            else if (o[10:8] == 3'd3 || o[10:8] == 3'd2 || o[10:8] == 3'd6 || o[10:8] == 3'd7) pd[k] = r32(3);
            else pd[k] = r32($random(pseed) & 3);
        end
        for (pk = 0; pk < (rw ? 2 : 1); pk = pk + 1) begin
            for (k = 0; k < nn; k = k + 1) begin
                push(ent(o, k == 0, 1'b0, 1'b1, pd[k]));
                if (k != nn - 1) begin tick; gap(1); end
            end
            if (pk == 0 && rw) begin wp = cp; n_rew = n_rew + 1; tick; gap(8); end
        end
        commit; sent = sent + 1; if (lag < 64) lag = lag + 1; n_ld = n_ld + 1;
    end
    else if (g_st) begin
        push(ent(o, 1'b1, 1'b0, 1'b0, 32'd0)); commit; sent = sent + 1; if (lag < 64) lag = lag + 1;
        for (k = 0; k < nn; k = k + 1) begin ex_k[ex_w[11:0]] = 2'd0; ex_w = ex_w + 1; end
        if ((($random(pseed) & 31) == 0) && !noab) begin   // a store piece faults: ABORT, then the handler's retry
            gap(40);
            push(ent(11'd0, 1'b0, 1'b1, 1'b0, 32'd0)); commit; sent = sent + 1; if (lag < 64) lag = lag + 1; n_ab = n_ab + 1;
            ex_k[ex_w[11:0]] = 2'd3; ex_w = ex_w + 1;
            gap(60);
            push(ent(o, 1'b1, 1'b0, 1'b0, 32'd0)); commit; sent = sent + 1; if (lag < 64) lag = lag + 1;
            for (k = 0; k < nn; k = k + 1) begin ex_k[ex_w[11:0]] = 2'd0; ex_w = ex_w + 1; end
        end
        n_st = n_st + 1;
    end
    else begin
        push(ent(o, 1'b1, 1'b0, 1'b0, 32'd0)); commit; sent = sent + 1; if (lag < 64) lag = lag + 1;
    end
end endtask

// pick an instruction (program stream: pseed only)
task pick; begin
    sel = $random(pseed) & 63;
    ri = 3'd1 + ($random(pseed) % 3 + 3) % 3;
    if (quake && sel < 40) begin
        case (sel % 8)
        0: op = { 3'd3, 8'h00 };                                    // FILD m32
        1: op = { 3'd1, 8'h10 };                                    // FST m32
        2: op = { 3'd1, 8'hC8 } | ri;                               // FXCH st(i)
        3: op = { 3'd0, 8'h08 };                                    // FMUL m32
        4: op = { 3'd1, 8'h18 };                                    // FSTP m32
        5: op = { 3'd1, 8'h00 };                                    // FLD m32
        6: op = { 3'd0, 8'h00 };                                    // FADD m32
        default: op = { 3'd5, 8'h18 };                              // FSTP m64
        endcase
    end else case (sel % 32)
        0: op = { 3'd1, 8'h00 };  1: op = { 3'd5, 8'h00 };  2: op = { 3'd3, 8'h00 };  3: op = { 3'd7, 8'h00 };
        4: op = { 3'd1, 8'h10 };  5: op = { 3'd1, 8'h18 };  6: op = { 3'd5, 8'h10 };  7: op = { 3'd5, 8'h18 };
        8: op = { 3'd0, 8'h08 };  9: op = { 3'd0, 8'h00 };  10: op = { 3'd4, 8'h20 }; 11: op = { 3'd4, 8'h08 };
        12: op = { 3'd0, 8'hC8 } | ri; 13: op = { 3'd0, 8'hC0 } | ri; 14: op = { 3'd1, 8'hC8 } | ri; 15: op = { 3'd1, 8'hC0 } | ri;
        16: op = { 3'd6, 8'hC8 } | ri; 17: op = { 3'd6, 8'hC0 } | ri; 18: op = { 3'd5, 8'hD8 } | ri; 19: op = { 3'd0, 8'h10 };
        20: op = { 3'd1, 8'hE0 }; 21: op = { 3'd1, 8'hE8 }; 22: op = { 3'd1, 8'hEE }; 23: op = { 3'd0, 8'h30 };
        24: op = { 3'd1, 8'hFA }; 25: op = { 3'd3, 8'h18 }; 26: op = { 3'd1, 8'h38 }; 27: op = { 3'd5, 8'h38 };
        28: op = { 3'd1, 8'h28 }; 29: op = { 3'd3, 8'hE2 }; 30: op = { 3'd7, 8'h18 }; default: op = { 3'd2, 8'h08 };
    endcase
end endtask
// the stack effect of op (+1 push, -1 pop, 0)
function integer eff(input [10:0] o);
    if (o[7:6] != 2'b11)
        eff = ((o[10:8] == 3'd1 || o[10:8] == 3'd5 || o[10:8] == 3'd3 || o[10:8] == 3'd7) && o[5:3] == 3'd0) ? 1 :
              ((o[10:8] == 3'd1 || o[10:8] == 3'd5 || o[10:8] == 3'd3 || o[10:8] == 3'd7) && o[5:3] == 3'd3) ? -1 :
              (o[10:8] == 3'd0 && o[5:3] == 3'd3) ? -1 : 0;
    else
        eff = (o[10:8] == 3'd1 && (o[7:3] == 5'b11000 || o[7:0] == 8'hE8 || o[7:0] == 8'hEE)) ? 1 :
              (o[10:8] == 3'd6 || (o[10:8] == 3'd5 && o[7:3] == 5'b11011)) ? -1 : 0;
endfunction

task dump; begin
    $display("  fpx: st %0d k %0d r_n %0d h_v %b h %h busy %b idle %b quiet %b cf_rp %0d cp %0d wp %0d rf_wp %0d rp %0d sn_req %b sn_ack %b started %0d sent %0d",
             fpx.st, fpx.k, fpx.r_n, fpx.h_v, fpx.h[15:0], fpx.busy, fpx.idle, fpx.quiet, cf_rp, cp, wp, rf_wpb, rp, sn_req, sn_ack, fpx.started, sent);
    $display("  ctl: a_v %b a_op %h a_nin %0d a_n %0d sbusy %b outing %b nout %0d o_n %0d out_skip %b s_v %b s_pc %0d rd_v %b is_v %b tbusy %b tdead %b pend %h acc_hold %b cbusy %b ser_wait %b cw %h",
             fpx.fpu_inst.ctl.a_v, fpx.fpu_inst.ctl.a_op, fpx.fpu_inst.ctl.a_nin, fpx.fpu_inst.ctl.a_n, fpx.fpu_inst.ctl.sbusy,
             fpx.fpu_inst.ctl.outing, fpx.fpu_inst.ctl.nout, fpx.fpu_inst.ctl.o_n, fpx.fpu_inst.ctl.out_skip, fpx.fpu_inst.ctl.s_v,
             fpx.fpu_inst.ctl.s_pc, fpx.fpu_inst.ctl.rd_v, fpx.fpu_inst.ctl.is_v, fpx.fpu_inst.ctl.tbusy, fpx.fpu_inst.ctl.tdead,
             fpx.fpu_inst.ctl.pend, fpx.fpu_inst.ctl.acc_hold, fpx.fpu_inst.ctl.cbusy, fpx.fpu_inst.ctl.ser_wait, fpx.fpu_inst.ctl.cw);
    $display("  hz: drn %b late %b reg %b tag %b out %b pipe %b idle %b; RF expected %0d read %0d", fpx.fpu_inst.ctl.hz_drn,
             fpx.fpu_inst.ctl.hz_late, fpx.fpu_inst.ctl.hz_reg, fpx.fpu_inst.ctl.hz_tag, fpx.fpu_inst.ctl.hz_out,
             fpx.fpu_inst.ctl.hz_pipe, fpx.fpu_inst.ctl.hz_idle, ex_w, ex_r);
end endtask

// watchdog
always @(posedge clk) if (rst_n && !hung && cyc - last_prog > 20000 && (cp != cf_rp || ex_r != ex_w || !fpx.idle)) begin
    hung = 1;
    $display("ERROR %0t HANG: no CF take / RF write / RF read for 20000 cycles", $time);
    dump; $finish;
end

initial begin
    if (!$value$plusargs("pseed=%d", pseed)) pseed = 1;
    if (!$value$plusargs("tseed=%d", tseed)) tseed = 1;
    if (!$value$plusargs("n=%d", nins)) nins = 20000;
    if (!$value$plusargs("log=%s", lname)) lname = "fpx.log";
    quake = $test$plusargs("quake"); norew = $test$plusargs("norew"); noab = $test$plusargs("noab"); waitall = $test$plusargs("waitall");
    t1 = tseed * 7 + 1; t2 = tseed * 13 + 2; t3 = tseed * 17 + 3; t4 = tseed * 19 + 4;
    lf = $fopen(lname, "w");
    repeat (4) @(posedge clk); rst_n = 1; repeat (4) @(posedge clk); #1;
    for (i = 0; i < nins; i = i + 1) begin
        pick;
        // keep the stack in range (1 .. 7 before an instruction that needs ST(i), < 8 before a push)
        if (depth + eff(op) > 8 || depth + eff(op) < 0 || (depth < 4 && op[7:6] == 2'b11 && op[10:8] != 3'd1)) begin
            if (depth >= 6) op = { 3'd5, 8'hD8 };                      // FSTP st(0)
            else op = { 3'd1, 8'hE8 };                                 // FLD1
        end
        if (op == { 3'd1, 8'hFA } || op == { 3'd0, 8'h30 }) begin end
        depth = depth + eff(op);
        if ($test$plusargs("tr") && i >= 2050 && i <= 2071) $display("[tb] %0t i %0d op %h", $time, i, op);
        send(op);
        if (waitall) begin wait_caught(0); $fdisplay(lf, "i %0d op %h sw %h", i, op, s_sw); end
        if (op == { 3'd0, 8'h10 } || (($random(t4) & 63) == 0)) begin  // FCOM m32 / random: FNSTSW AX (a wait)
            wait_caught(op == { 3'd0, 8'h10 });
            if (op == { 3'd0, 8'h10 } && s_sw[7]) begin send({ 3'd3, 8'hE2 }); end       // ES: the IRQ 13 handler's FNCLEX
        end
        gap((($random(t1) & 15) == 0) ? 30 : 2);
        if (i % 5000 == 4999) $display("[tb_fpx] %0d instructions, %0d cycles", i + 1, cyc);
    end
    wait_caught(1);
    while (ex_r != ex_w) tick;
    $fdisplay(lf, "end sw %h", s_sw);
    $fclose(lf);
    if (n_stale) $display("[tb_fpx] ERROR %0d waits passed on a stale snapshot", n_stale);
    $display("[tb_fpx] PASS %0d instructions (%0d loads, %0d stores, %0d aborts, %0d rewinds, %0d waits), %0d RF entries, %0d cycles%s",
             nins, n_ld, n_st, n_ab, n_rew, n_wait, n_rf, cyc,
`ifdef C3_FPX_DIRECT
             " (direct)"
`else
             " (registered)"
`endif
             );
    $finish;
end
endmodule
