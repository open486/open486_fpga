// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// PROFILE_WHY (build option, diagnostics): why W does or does not commit, one code for every cycle. The debug monitor's
// profiler samples it with the instruction address (tools/whyprof.py; docs/CPI_PROFILE.md).
// A stage that lets a bubble into the next one tags it with its reason, and the tag moves on with the bubble: when the
// bubble is in W, the cycle is charged to what made it. A stalled W is charged to W's own reason. Nothing here feeds
// the core. The codes are listed in tools/whyprof.py (keep both the same).
module c3_why(
    input               clk, rst_n, flush, fe_rs, halted,
    input               hold_a1, hold_a2, hold_m, hold_e,
    input               a1_v, a2_v, m_v, e_v, w_v,
    input               own_a1, own_a2, own_m, own_e, own_w,
    input               q_any,
    input       [5:0]   fcnt,           // bytes in the fetch ring
    input               mispred,        // E restarts the front end now (a jump that was not predicted right)
    input               e_ldw,          // E waits for its load's data
    input               e_slw,          // E waits for the slow unit (multiply, divide)
    input               m_cf,           // M's load waits for an older store that overlaps it
    input               a1_ph2,         // A1's own second step (16-bit addressing), not a register it waits for
    input               sq_pend,        // the store queue holds an x87 store without its data yet
    input       [1:0]   mst,            // c3_mem: 0 nothing, 1 cached read / engine, 2 uncached read, 3 page walk
    input               cmiss,          // c3_mem: the instruction cache is being filled
    input       [3:0]   wwy,            // c3_commit: W's own reason / what commits
    output reg  [4:0]   why
);
wire [4:0] c_w  = { 1'b0, wwy };        // 0-10, see c3_commit
wire [4:0] c_e  = e_ldw ? (mst == 2'd2 ? 5'd12 : mst != 2'd0 ? 5'd11 : 5'd13) : e_slw ? 5'd14 : 5'd15;
wire [4:0] c_m  = m_cf ? (sq_pend ? 5'd16 : 5'd17) : mst != 2'd0 ? 5'd18 : 5'd19;
wire [4:0] c_a2 = mst != 2'd0 ? 5'd20 : 5'd21;
wire [4:0] c_a1 = a1_ph2 ? 5'd23 : 5'd22;
reg        mp_r, sm, so, sd;            // since a restart by E / by W / by D2 nothing has reached the queue
wire [4:0] c_f  = halted ? 5'd29 : cmiss ? 5'd26 : sm ? 5'd24 : so ? 5'd25 : sd ? 5'd30 : fcnt == 6'd0 ? 5'd27 : 5'd28;
reg  [4:0] t_a1, t_a2, t_m, t_e, t_w;
always @(posedge clk) begin
    mp_r <= mispred;                    // (`flush` is registered: it comes one cycle after E's verdict)
    if(!rst_n)      begin sm <= 1'b0; so <= 1'b1; sd <= 1'b0; end
    else if(flush)  begin sm <= mp_r; so <= ~mp_r; sd <= 1'b0; end
    else if(fe_rs)  sd <= 1'b1;
    else if(q_any)  begin sm <= 1'b0; so <= 1'b0; sd <= 1'b0; end
    if(!rst_n || flush) begin
        t_a1 <= mp_r ? 5'd24 : 5'd25; t_a2 <= mp_r ? 5'd24 : 5'd25; t_m <= mp_r ? 5'd24 : 5'd25;
        t_e  <= mp_r ? 5'd24 : 5'd25; t_w  <= mp_r ? 5'd24 : 5'd25;
    end else begin
        if(~(a1_v && hold_a1)) t_a1 <= c_f;                                     // (used only if A1 stays empty)
        if(~(a2_v && hold_a2)) t_a2 <= a1_v ? c_a1 : t_a1;
        if(~(m_v && hold_m))   t_m  <= a2_v ? c_a2 : t_a2;
        if(~(e_v && hold_e))   t_e  <= m_v  ? c_m  : t_m;
        t_w <= e_v ? c_e : t_e;                                                 // (used only if W is empty then)
    end
    why <= w_v ? c_w : t_w;
end
// synthesis translate_off
// +whyhist: a histogram of every cycle since the last write to port 80h, at each such write (sim/cpi_profile)
integer hist [0:31];
integer k, tot;
reg     on = 1'b0, dump = 1'b0;
initial begin for(k = 0; k < 32; k = k + 1) hist[k] = 0; if($test$plusargs("whyhist")) on = 1'b1; end
always @(posedge clk) if(rst_n && on) begin
    if(dump) begin
        tot = 0; for(k = 0; k < 32; k = k + 1) tot = tot + hist[k];
        $write("[why] cycles %0d", tot);
        for(k = 0; k < 32; k = k + 1) begin if(hist[k] != 0) $write(" %0d:%0d", k, hist[k]); hist[k] = 0; end
        $write("\n");
    end
    hist[why] = hist[why] + 1;
end
// synthesis translate_on
endmodule
