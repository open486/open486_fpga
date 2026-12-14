// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_fetch: the byte ring between F and D1 of core 3 (docs/CORE3_PIPELINE.md section 4; build step 4).
// F (in c3_mem: fetch pointer, BTB / return stack, icache) pushes one fetch-FIFO entry a cycle: the bytes of one
// 16-byte line from a start offset (`off`, `n` bytes) and, when F predicted a jump in that line, `tk` (the entry's
// last byte ends the predicted branch) and the target's EIP. This module copies an entry into a 32-byte ring (one
// entry a cycle, when 16 bytes are free) and keeps per ring byte:
//   mk  "a predicted-taken instruction ends at this byte" (the entry's last byte when tk),
//   st  "this byte is the first one at a predicted target" (the first byte of the entry after a tk one);
// and an 8-entry target queue (the targets' EIPs, with EIP[31:6] + 1 for D1's split EIP register) with two read
// pointers: D1's (it loads its EIP from the head when byte 0 of its window has `st`, and that `st` is cleared) and
// D2's (it puts the head into the predicted instruction's micro-op - PTG - and pops it when the micro-op goes out).
// D1 reads a 12-byte window at the ring's read position with its mk bits and says how many bytes it took
// (`consume`). The byte count is kept one take behind (`cnt_r` before D1's last take `cons_r`): D1's take comes late
// in the cycle (after its length decode), so it goes into a register first; the count D1 and the FIFO see is
// cnt_r - cons_r, two registers' difference. `flush` (a W restart or a front-end restart from D2) empties all.
module c3_fetch(
    input               clk,
    input               rst_n,
    input               flush,              // restart: drop everything (F restarts at the same edge)
    // the fetch FIFO: { kind (0 bytes, 1 limit marker, 2 page marker), tk, target EIP, off, n, line }
    input       [171:0] pf_data,
    input               pf_empty,
    output              pf_accept,
    // D1
    input       [3:0]   consume,            // bytes D1 takes this cycle (0-11)
    output      [95:0]  win,                // the 12 bytes at the read position (byte 0 = win[7:0])
    output      [23:0]  wme,                // (sys100 C5) bytes 3, 1, 0 again, from muxes of their own: the decoder's
                                            // microcode-entry select only (win's bytes have a fan-out of ~100)
    output      [11:0]  wmk,                // ... their mk bits
    output              w0px,               // (85 MHz timing) byte 0 is a prefix byte (26 2E 36 3E 64 65 66 67 F0 F2 F3 0F)
    output              wst,                // byte 0 is a predicted target's first byte (D1 loads its EIP from tq1)
    output      [5:0]   cnt,                // bytes held
    output              tqp,                // (cyc) a predicted jump's target has not started yet
    output              fend,               // no more bytes will come before a restart (limit / fault marker)
    output              fpf,                // (step 3) ... and the marker is the page one: the code translation missed
    output              tqf,                // (step 4) the target queue is full: no bytes come until D1 takes some (D1 may
                                            //  decode with fewer than 12: an instruction ends at the next mark or is a bad one)
    output              mka,                // (cyc) a predicted jump ends in the ring at or after the read position (its
                                            //  target is queued and D1 is not at it): the bytes up to it are complete
    output      [31:0]  tq1_eip,            // D1's target queue head: the EIP
    output      [25:0]  tq1_hi1,            // ... its bits 31:6 + 1
    output      [31:0]  tq2_eip,            // D2's head
    input               tq2_pop             // D2 sent the predicted instruction's micro-op
);
reg  [7:0]  rb [0:31];
reg  [31:0] rm, rs;
// (85 MHz timing) a prefix flag per ring byte, written with the byte (the line's 16 flags computed once, selected like
// the byte): D1's isp is then a 32:1 select of flip-flops instead of the ring's byte select plus the compares
reg  [31:0] rx;
function isprefix(input [7:0] b);
    isprefix = b == 8'h26 || b == 8'h2E || b == 8'h36 || b == 8'h3E || b == 8'h64 || b == 8'h65 ||
               b == 8'h66 || b == 8'h67 || b == 8'hF0 || b == 8'hF2 || b == 8'hF3 || b == 8'h0F;
endfunction
wire [15:0] plx;
reg  [4:0]  wp, rp;
reg  [5:0]  cnt_r;
reg  [3:0]  cons_r;
reg         st_pend;                        // the last entry taken had tk: the next one's first byte gets st
reg  [31:0] tq_e [0:7];
reg  [25:0] tq_h [0:7];
reg  [2:0]  tq_w, tq_r1, tq_r2;
reg  [3:0]  tq_n1, tq_n2;
assign cnt = cnt_r - { 2'b00, cons_r };
wire [1:0]   pk   = pf_data[171:170];
wire         ptk  = pf_data[169];
wire [31:0]  ptg  = pf_data[168:137];
wire [3:0]   poff = pf_data[136:133];
wire [4:0]   pn   = pf_data[132:128];
wire [127:0] pl   = pf_data[127:0];
genvar gb;
generate for(gb = 0; gb < 16; gb = gb + 1) begin : lpx
    assign plx[gb] = isprefix(pl[gb*8 +: 8]);
end endgenerate
assign fend      = ~pf_empty && pk != 2'd0;
assign fpf       = ~pf_empty && pk == 2'd2;
assign pf_accept = ~flush && ~pf_empty && pk == 2'd0 && cnt <= 6'd16 && tq_n1 != 4'd8 && tq_n2 != 4'd8;
wire         tq_push = pf_accept && ptk;
wire         st_clr  = wst && ~flush;       // D1 loads its EIP from tq1 now (and the bit is cleared)

genvar gi;
generate for(gi = 0; gi < 32; gi = gi + 1) begin : ring
    wire [4:0] d  = gi[4:0] - wp;                                   // this byte's place in the entry
    wire [3:0] lo = d[3:0] + poff;                                  // ... in the line
    wire       wr = pf_accept && d < pn;
    always @(posedge clk) if(wr) begin rb[gi] <= pl[{ lo, 3'b000 } +: 8]; rx[gi] <= plx[lo]; end
    always @(posedge clk or negedge rst_n)
        if(!rst_n) begin rm[gi] <= 1'b0; rs[gi] <= 1'b0; end
        else if(wr) begin rm[gi] <= ptk && d == pn - 5'd1; rs[gi] <= st_pend && d == 5'd0; end
        else if(st_clr && gi[4:0] == rp) rs[gi] <= 1'b0;
end endgenerate
generate for(gi = 0; gi < 12; gi = gi + 1) begin : window
    wire [4:0] ra = rp + gi[4:0];
    assign win[gi*8 +: 8] = rb[ra];
    assign wmk[gi] = rm[ra];
end endgenerate
(* keep = "true" *) wire [7:0] wm0 = rb[rp], wm1 = rb[rp + 5'd1], wm3 = rb[rp + 5'd3];
assign wme = { wm3, wm1, wm0 };
// synthesis translate_off
always @(posedge clk) if (rst_n && wme !== { win[31:24], win[15:0] })
    $display("[c3_fetch] ERROR %0t wme %h != window bytes %h", $time, wme, { win[31:24], win[15:0] });
// synthesis translate_on
assign wst = rs[rp] && cnt != 6'd0;
assign w0px = rx[rp];
assign tqf = tq_n1 == 4'd8 || tq_n2 == 4'd8;
assign mka = tq_n1 > 4'd1 || (tq_n1 == 4'd1 && ~rs[rp]);
assign tqp = tq_n1 != 4'd0;                 // (cyc) with an empty ring: a taken jump was read, its target's bytes not yet
assign tq1_eip = tq_e[tq_r1];
assign tq1_hi1 = tq_h[tq_r1];
assign tq2_eip = tq_e[tq_r2];
always @(posedge clk) if(tq_push) begin tq_e[tq_w] <= ptg; tq_h[tq_w] <= ptg[31:6] + 26'd1; end

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin wp <= 5'd0; rp <= 5'd0; cnt_r <= 6'd0; cons_r <= 4'd0; st_pend <= 1'b0;
                     tq_w <= 3'd0; tq_r1 <= 3'd0; tq_r2 <= 3'd0; tq_n1 <= 4'd0; tq_n2 <= 4'd0; end
    else if(flush) begin wp <= 5'd0; rp <= 5'd0; cnt_r <= 6'd0; cons_r <= 4'd0; st_pend <= 1'b0;
                         tq_w <= 3'd0; tq_r1 <= 3'd0; tq_r2 <= 3'd0; tq_n1 <= 4'd0; tq_n2 <= 4'd0; end
    else begin
        if(pf_accept) begin wp <= wp + pn; st_pend <= ptk; end
        rp     <= rp + { 1'b0, consume };
        cnt_r  <= cnt + (pf_accept ? { 1'b0, pn } : 6'd0);
        cons_r <= consume;
        if(tq_push) tq_w <= tq_w + 3'd1;
        if(st_clr)  tq_r1 <= tq_r1 + 3'd1;
        if(tq2_pop) tq_r2 <= tq_r2 + 3'd1;
        tq_n1 <= tq_n1 + { 3'd0, tq_push } - { 3'd0, st_clr };
        tq_n2 <= tq_n2 + { 3'd0, tq_push } - { 3'd0, tq2_pop };
    end
end
// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c3f")) begin
    if(flush) $display("[c3 F] %0t restart", $time);
    if(pf_accept) $display("[c3 F] %0t take %0d bytes at %0d %h tk %b tgt %h (cnt %0d)", $time, pn, poff, pl, ptk, ptg, cnt);
    if(fend) $display("[c3 F] %0t marker %0d", $time, pk);
    if(consume != 4'd0) $display("[c3 F] %0t D1 takes %0d (cnt %0d)%s", $time, consume, cnt, wst ? " at a target" : "");
end
// synthesis translate_on
endmodule
