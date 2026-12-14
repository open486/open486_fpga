// memlat_probe.vh (memlat, simulation only; `include'd by tb_pc_soc.v with MEMLAT): where core 3 waits on memory.
//
// Every CPU cycle (clk_cpu) in which no micro-op leaves W (commit's `cmt` low) is a bubble, charged to one cause:
//   C_SQ   W holds a store and the store queue is full (writes back up)
//   C_D    the memory unit's slow engine is busy (a data access the dcache could not answer: line fill, uncached
//          read, line-crossing access, page walk) - the pipe takes nothing meanwhile
//   C_I    W is empty and the fetcher is filling an icache line
//   C_IO   W waits for an I/O access
//   C_OT   anything else (not memory)
// and within C_SQ / C_D / C_I to the phase of the bus transaction it waits for (P_*) and the region it targets
// (RAM, LFB = the linear framebuffer E0xxxxxx, VGA = A0000-BFFFF, other).
// Counters are cumulative; one line per POST code (port 80h) and one at the end:
//   [ml] post <code> cyc <cycles> <cnt0> <cnt1> ...      (layout: ML_N counters, see report_memlat.py)
// +ml_trace=<file>: one record per bridge read / write (for the prefetch / L2 size estimates).
`define LITE mig
`ifdef LITE_SIM
`include "dfi_mon.vh"
`endif

localparam ML_NC = 5, ML_NR = 4, ML_NP = 20;
localparam C_SQ = 0, C_D = 1, C_I = 2, C_IO = 3, C_OT = 4;
localparam P_ENG = 0, P_QWR = 1, P_QRD = 2, P_FRONT = 3, P_BBUSY = 4, P_OTHM = 5, P_L2 = 6, P_CMDFULL = 7,
           P_WAHEAD = 8, P_XIN = 9, P_SCAN = 10, P_CHIT = 11, P_CCLO = 12, P_CCON = 13, P_CREF = 14, P_XOUT = 15,
           P_DRET = 16, P_BACK = 17, P_VGA = 18, P_WBUS = 19;
// counter layout: [0] cycles, [1] commits, [2..6] bubbles by cause, then cause x region x phase (C_SQ, C_D, C_I),
// then the event counts below
localparam ML_M0 = 7;
localparam ML_EV = ML_M0 + 3 * ML_NR * ML_NP;
localparam E_RD_D = 0, E_RD_I = 1, E_RD_O = 2, E_L2H_D = 3, E_L2H_I = 4, E_L2M_D = 5, E_L2M_I = 6, E_BYP = 7,
           E_WR = 8, E_DDR_WR = 9, E_SC = 10, E_CL_HIT = 11, E_CL_CLO = 12, E_CL_CON = 13, E_REF = 14, E_LAT_SUM = 15,
           E_LAT_N = 16, E_CTRL_SUM = 17, E_DDR_RD = 18, E_WC_MERGE = 19, E_VGA_RD = 20, E_VGA_WR = 21, E_LFB_WR = 22,
           E_LFB_RD = 23, E_L2M_O = 24, E_L2H_O = 25, E_FILL_D = 26, E_FILL_I = 27, E_BUBBLE_SQ_IQ = 28;
localparam ML_NE = 29;
localparam ML_N = ML_EV + ML_NE;
longint ml [0:ML_N-1];
integer mi;
initial for (mi = 0; mi < ML_N; mi = mi + 1) ml[mi] = 0;

function [1:0] ml_region(input [31:0] a);
    if (a[31:17] == 15'h0005) ml_region = 2'd2;                 // A0000-BFFFF: VGA (device port)
    else if (a[31:24] == 8'hE0) ml_region = 2'd1;               // linear framebuffer (DDR3, uncached)
    else if (a[31:27] == 5'd0) ml_region = 2'd0;                // RAM (and the shadowed BIOS)
    else ml_region = 2'd3;
endfunction

// ---- the CPU's bus transaction inside the bridge
reg        ml_inbr = 1'b0;                      // the CPU's current read has been taken by the bridge
reg        ml_l2hit = 1'b0;                     // ... and hit the L2
reg        ml_fromddr = 1'b0;                   // ... and its data came from DDR3
longint    ml_t_acc = 0;
reg [27:0] ml_line_acc;
reg [1:0]  ml_src;                              // 0 D, 1 I, 2 other
// ui side: its own flags, for the push generation ml_gen (set on clk_cpu); the clk_cpu side reads them (the simulator
// orders the two clocks' edges)
integer    ml_gen = 0, ml_ugen = 0;
reg        ml_pushed = 1'b0;
reg        ml_head = 1'b0, ml_acc = 1'b0, ml_dv = 1'b0, ml_wah = 1'b0, ml_ref = 1'b0;
reg [1:0]  ml_cls = 2'd0;
integer    ml_ui_now = 0, ml_ui_acc = 0, ml_ref0 = 0;
longint    ml_u_ctrl = 0, ml_u_sc = 0, ml_u_wr = 0, ml_u_rd = 0;
integer    ml_fd = 0;
initial begin : ml_open
    reg [8*256-1:0] fn;
    if ($value$plusargs("ml_trace=%s", fn)) ml_fd = $fopen(fn, "w");
end

wire ml_cpu_rd  = dut.cpu.mem.b_state == 2'd2 || dut.cpu.mem.b_state == 2'd3;    // B_READ / B_CODE
wire ml_br_take = dut.ddr.state == 4'd0 && dut.ddr.idle_take && !dut.ddr.wc_hit && !dut.ddr.wc_open_new;
wire ml_br_rd   = ml_br_take && dut.ddr.read;
wire ml_br_wr   = dut.ddr.write && !dut.ddr.waitrequest;
wire ml_cur     = ml_pushed && ml_ugen == ml_gen;   // the ui flags are this read's

reg        mu_h, mu_a, mu_d, mu_r, mu_on;
always @(posedge ui_clk) begin
    ml_ui_now <= ml_ui_now + 1;
    mu_on = ml_cur; mu_h = ml_head; mu_a = ml_acc; mu_d = ml_dv; mu_r = ml_ref;
    if (ml_pushed && ml_ugen != ml_gen) begin   // a new read pushed: start over (the same cycle counts)
        ml_ugen <= ml_gen; mu_on = 1'b1; mu_h = 1'b0; mu_a = 1'b0; mu_d = 1'b0; mu_r = 1'b0;
    end
    if (mu_on) begin
        if (!mu_h) begin
            ml_wah <= !dut.ddr.cmd_empty;       // something else at the head (a write): ours is behind it
            if (!dut.ddr.cmd_empty && !dut.ddr.h_we && !dut.ddr.cmd_sent) mu_h = 1'b1;
        end
        if (mu_h && !mu_a && dut.ddr.sys_iss) begin
            mu_a = 1'b1; ml_ui_acc <= ml_ui_now;
`ifdef LITE_SIM
            ml_cls <= dm_class(dut.ddr.h_line); ml_ref0 <= dm_ref;
`endif
        end else if (mu_a && !mu_d && dut.ddr.sys_ret) begin
            mu_d = 1'b1;
            ml_u_ctrl <= ml_u_ctrl + (ml_ui_now - ml_ui_acc);
        end
`ifdef LITE_SIM
        if (mu_a && !mu_d && ml_acc && dm_ref != ml_ref0) mu_r = 1'b1;
`endif
    end
    ml_head <= mu_h; ml_acc <= mu_a; ml_dv <= mu_d; ml_ref <= mu_r;
    if (dut.ddr.sc_ack) ml_u_sc <= ml_u_sc + 1;
    if (dut.ddr.app_en && dut.ddr.app_rdy && dut.ddr.app_cmd == 3'b000) ml_u_wr <= ml_u_wr + 1;
    if (dut.ddr.sys_iss) ml_u_rd <= ml_u_rd + 1;
end

// the phase of the CPU's read on the bus
function [4:0] ml_rdphase(input dummy);
    begin
        if (!ml_inbr) begin
            if (dut.ddr.state != 4'd0) ml_rdphase = P_OTHM;            // the bridge serves someone else's read
            else if (dut.ddr.wpend || dut.ddr.wc_go || dut.ddr.cmd_full) ml_rdphase = P_BBUSY;
            else if (dut.vmux.gnt_b) ml_rdphase = P_OTHM;
            else ml_rdphase = P_FRONT;
        end else if (ml_l2hit) ml_rdphase = dut.ddr.state == 4'd0 ? P_BACK : P_L2;
        else if (dut.ddr.state == 4'd7 && !ml_fromddr) ml_rdphase = P_L2;     // (the hit's data; ml_l2hit comes a cycle later)
        else case (dut.ddr.state)
            4'd8, 4'd9: ml_rdphase = P_L2;                              // lookup (a miss: charged to L2 too)
            4'd4, 4'd5: ml_rdphase = dut.ddr.cmd_full ? P_CMDFULL : P_XIN;
            4'd6: begin
                if (!ml_cur) ml_rdphase = P_XIN;
                else if (!ml_head) ml_rdphase = ml_wah ? P_WAHEAD : P_XIN;
                else if (!ml_acc) ml_rdphase = dut.ddr.grant_sc ? P_SCAN : P_WAHEAD;
                else if (!ml_dv) ml_rdphase = ml_ref ? P_CREF : ml_cls == 2'd0 ? P_CHIT : ml_cls == 2'd1 ? P_CCLO : P_CCON;
                else ml_rdphase = P_XOUT;
            end
            4'd7: ml_rdphase = P_DRET;
            4'd0: ml_rdphase = P_BACK;
            default: ml_rdphase = P_BBUSY;
        endcase
    end
endfunction
// the phase of the bus master's current transaction (for a store stall)
function [4:0] ml_busphase(input dummy);
    begin
        case (dut.cpu.mem.b_state)
            2'd0: ml_busphase = P_ENG;
            2'd1: ml_busphase = ml_region(dut.cpu.mem.avm_address) == 2'd2 ? P_VGA :
                               !dut.avm_waitrequest ? P_WBUS :
                               dut.ddr.state == 4'd0 ? ((dut.ddr.cmd_full || dut.ddr.wc_go) ? P_CMDFULL : dut.vmux.gnt_b ? P_OTHM : P_FRONT) :
                               (dut.ddr.state == 4'd2 || dut.ddr.state == 4'd3) ? P_CMDFULL : P_OTHM;
            default: ml_busphase = ml_region(dut.cpu.mem.avm_address) == 2'd2 ? P_VGA : ml_rdphase(1'b0);
        endcase
    end
endfunction

reg [2:0]  ml_c;
reg [4:0]  ml_p;
reg [1:0]  ml_r;
reg        ml_cpu_rd_d = 1'b0;
always @(posedge clk_cpu) if (dut.cpu_rst_n) begin
    ml[0] = ml[0] + 1;
    // ---- bridge events
    if (ml_br_rd) begin
        if (ml_cpu_rd && !ml_inbr && !dut.vmux.gnt_b) begin
            ml_inbr <= 1'b1; ml_l2hit <= 1'b0; ml_fromddr <= 1'b0; ml_t_acc <= ml[0];
            ml_src <= dut.cpu.mem.b_state == 2'd3 ? 2'd1 : 2'd0;
        end
        ml_line_acc <= dut.ddr.address[31:4];
    end
    if (dut.ddr.l2_hit) begin
        if (ml_inbr && !ml_fromddr) ml_l2hit <= 1'b1;
        ml[ML_EV + (!ml_inbr ? E_L2H_O : ml_src == 2'd1 ? E_L2H_I : E_L2H_D)] = ml[ML_EV + (!ml_inbr ? E_L2H_O : ml_src == 2'd1 ? E_L2H_I : E_L2H_D)] + 1;
    end
    if (dut.ddr.l2_miss)
        ml[ML_EV + (!ml_inbr ? E_L2M_O : ml_src == 2'd1 ? E_L2M_I : E_L2M_D)] = ml[ML_EV + (!ml_inbr ? E_L2M_O : ml_src == 2'd1 ? E_L2M_I : E_L2M_D)] + 1;
    if (ml_br_rd && !(dut.ddr.l2_able)) ml[ML_EV + E_BYP] = ml[ML_EV + E_BYP] + 1;
    if (ml_inbr && dut.ddr.state == 4'd4 && !dut.ddr.cmd_full && !ml_pushed) begin
        ml_pushed <= 1'b1; ml_gen <= ml_gen + 1; ml_fromddr <= 1'b1;
    end
    if (ml_br_wr) begin
        ml[ML_EV + E_WR] = ml[ML_EV + E_WR] + 1;
    end
    // a line write into the command FIFO (after write combining): line, byte mask (1 = not written)
    if (ml_fd != 0 && dut.ddr.cmd_push && !dut.ddr.cmd_full && dut.ddr.cmd_word[168])
        $fwrite(ml_fd, "W %0d %h %h\n", ml[0], dut.ddr.cmd_word[167:144], dut.ddr.cmd_word[15:0]);
    if (dut.ddr.wc_hit && dut.ddr.state == 4'd0) ml[ML_EV + E_WC_MERGE] = ml[ML_EV + E_WC_MERGE] + 1;
    // the CPU's read completes (c3_mem: eb_trig / rc_trig the cycle after its last beat)
    if (ml_cpu_rd_d && !ml_cpu_rd) begin
        if (ml_inbr) begin
            ml[ML_EV + (ml_src == 2'd1 ? E_RD_I : E_RD_D)] = ml[ML_EV + (ml_src == 2'd1 ? E_RD_I : E_RD_D)] + 1;
            if (ml_fromddr) begin
                ml[ML_EV + E_LAT_SUM] = ml[ML_EV + E_LAT_SUM] + (ml[0] - ml_t_acc);
                ml[ML_EV + E_LAT_N] = ml[ML_EV + E_LAT_N] + 1;
`ifdef LITE_SIM
                ml[ML_EV + E_CL_HIT + ml_cls] = ml[ML_EV + E_CL_HIT + ml_cls] + 1;
                if (ml_ref) ml[ML_EV + E_REF] = ml[ML_EV + E_REF] + 1;
`endif
            end
            if (ml_fd != 0) $fwrite(ml_fd, "R %0d %h %s %0d %0d %0d\n", ml_t_acc, ml_line_acc, ml_src == 2'd1 ? "I" : "D",
                                    ml_l2hit ? 1 : ml_fromddr ? 0 : 2, ml[0] - ml_t_acc, ml_cls);
        end else begin
            if (ml_region(dut.cpu.mem.avm_address) == 2'd2) ml[ML_EV + E_VGA_RD] = ml[ML_EV + E_VGA_RD] + 1;
        end
        if (ml_region(dut.cpu.mem.avm_address) == 2'd1) ml[ML_EV + E_LFB_RD] = ml[ML_EV + E_LFB_RD] + 1;
        ml_inbr <= 1'b0; ml_pushed <= 1'b0; ml_l2hit <= 1'b0; ml_fromddr <= 1'b0;
    end
    ml_cpu_rd_d <= ml_cpu_rd;
    if (dut.cpu.mem.b_state == 2'd1 && !dut.avm_waitrequest) begin
        if (ml_region(dut.cpu.mem.avm_address) == 2'd2) ml[ML_EV + E_VGA_WR] = ml[ML_EV + E_VGA_WR] + 1;
        if (ml_region(dut.cpu.mem.avm_address) == 2'd1) ml[ML_EV + E_LFB_WR] = ml[ML_EV + E_LFB_WR] + 1;
    end
    if (dut.cpu.mem.e_st == 4'd3 && dut.cpu.mem.eb_done) ml[ML_EV + E_FILL_D] = ml[ML_EV + E_FILL_D] + 1;
    if (dut.cpu.mem.fill_dn) ml[ML_EV + E_FILL_I] = ml[ML_EV + E_FILL_I] + 1;

    // ---- the bubble's cause and phase
    if (dut.cpu.commit.cmt) ml[1] = ml[1] + 1;
    else begin
        ml_c = C_OT; ml_p = P_ENG; ml_r = 2'd0;
        if (dut.cpu.commit.w_v && dut.cpu.commit.w_st && dut.cpu.commit.sq_n == 3'd4) begin
            ml_c = C_SQ; ml_p = ml_busphase(1'b0); ml_r = ml_region(dut.cpu.mem.avm_address);
            if (dut.cpu.mem.iq_n > 4'd4) ml[ML_EV + E_BUBBLE_SQ_IQ] = ml[ML_EV + E_BUBBLE_SQ_IQ] + 1;
        end else if (dut.cpu.mem.eng) begin
            ml_c = C_D;
            ml_r = ml_region(dut.cpu.mem.e_a);
            if (!(dut.cpu.mem.eb_req && !dut.cpu.mem.eb_trig)) ml_p = P_ENG;
            else if (dut.cpu.mem.b_state == 2'd1) begin ml_p = P_QWR; ml_r = ml_region(dut.cpu.mem.avm_address); end
            else if (dut.cpu.mem.b_state == 2'd3) ml_p = P_QRD;
            else if (dut.cpu.mem.b_state == 2'd2) ml_p = ml_r == 2'd2 ? P_VGA : ml_rdphase(1'b0);
            else ml_p = P_FRONT;                // (B_IDLE with the request pending: the bus master issues it next cycle)
        end else if (!dut.cpu.commit.w_v && dut.cpu.mem.f_st == 2'd1) begin
            ml_c = C_I;
            ml_r = ml_region(dut.cpu.mem.b_rc_addr);
            if (!(dut.cpu.mem.rc_held || dut.cpu.mem.readcode_do) || dut.cpu.mem.rc_trig) ml_p = P_ENG;
            else if (dut.cpu.mem.b_state == 2'd1) begin ml_p = P_QWR; ml_r = ml_region(dut.cpu.mem.avm_address); end
            else if (dut.cpu.mem.b_state == 2'd2) ml_p = P_QRD;
            else if (dut.cpu.mem.b_state == 2'd3) ml_p = ml_rdphase(1'b0);
            else ml_p = P_FRONT;
        end else if (dut.cpu.commit.w_v && dut.cpu.commit.w_io && !dut.cpu.commit.io_dn) ml_c = C_IO;
        ml[2 + ml_c] = ml[2 + ml_c] + 1;
        if (ml_c <= C_I) ml[ML_M0 + (ml_c * ML_NR + ml_r) * ML_NP + ml_p] = ml[ML_M0 + (ml_c * ML_NR + ml_r) * ML_NP + ml_p] + 1;
    end
end

task ml_dump(input [7:0] code);
    integer k;
    begin
        ml[ML_EV + E_CTRL_SUM] = ml_u_ctrl; ml[ML_EV + E_SC] = ml_u_sc; ml[ML_EV + E_DDR_WR] = ml_u_wr; ml[ML_EV + E_DDR_RD] = ml_u_rd;
        $write("[ml] post %02x cyc %0d", code, ml[0]);
        for (k = 0; k < ML_N; k = k + 1) $write(" %0d", ml[k]);
        $write("\n");
`ifdef LITE_SIM
        $display("[ml] dfi act %0d pre %0d prea %0d ref %0d rd %0d wr %0d", dm_act, dm_pre, dm_prea, dm_ref, dm_rd, dm_wr);
`endif
        if (ml_fd != 0) $fwrite(ml_fd, "P %0d %02x\n", ml[0], code);
    end
endtask
// +ml_every=N: also a line every N CPU cycles (code F0: a window of a long run, e.g. a booted program)
longint ml_every = 0;
initial if (!$value$plusargs("ml_every=%d", ml_every)) ml_every = 0;
reg ml_tick = 1'b0;
always @(posedge clk_cpu) ml_tick <= ml_every != 0 && ml[0] != 0 && (ml[0] % ml_every) == 0;
always @(posedge clk) begin
    if (dut.periph.p_write && dut.periph.p_address == 16'h0080) ml_dump(dut.periph.p_writedata);
    else if (ml_tick) ml_dump(8'hF0);
end
final ml_dump(8'hFF);
