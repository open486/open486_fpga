// BIOS diagnostics to the UART.
//
//   writes to 0xE9               debug console bytes (our Windows display driver's log),
//                                sent as they are
//                                (the CPU is held while the FIFO is full, so none are lost)
//   writes to 0x80               POST code, sent as "[xx]"
//   writes to 0x64 / 0x92        8042 command byte "{xx}" / system control port A "<xx>"
//   writes to 0x60 / 0x1F7       8042 data byte "(xx)" / IDE command "|xx|"
//   io_trace (SW2): every I/O access as "Wpppp=dd " / "Rpppp=dd " (lowest enabled byte;
//                                an access identical to the last one logged is skipped;
//                                not the IDE data port 0x1F0, the debug ports or 0x80),
//                                dropped while the UART is still busy with the last one
//                                (0xFE to 0x64 and bit 0 of 0x92 are the reset requests)
//   every HB_CYCLES              "\r\n@aaaaaaaa pp WF WR RF RR ST RD ID IO L2 IP IQ IV\r\n": the last CPU
//                                memory-read address and the last POST code (to locate a
//                                hang), then bus statistics for the period, 8 hex digits each:
//                                  WF / WR  write beats accepted: framebuffer (0xE0000000+) / other
//                                  RF       read requests accepted: framebuffer
//                                  RR       read requests accepted (not the framebuffer)
//                                  ST       cycles a request waited (waitrequest)
//                                  RD       cycles waiting for read data after the request
//                                  ID       cycles with no memory request and no read pending
//                                  IO       cycles an I/O access was in progress
//                                  L2       the last instruction address of DPL-3 code (V86 /
//                                           ring 3: VM, DOS, BIOS code; the L2 cache is off)
//                                  IP       linear address of the instruction at that moment
//                                  IQ       hardware interrupts the CPU accepted
//                                  IV       vector of the last one (low byte)
//                                (tools/busstat.py turns these into a table)
//   PROFILE_WHY (build option, with PROFILE and SYS1CLK) the same line with two more hex digits: core 3's reason code
//                                for that cycle (c3_why.v; tools/whyprof.py, docs/CPI_PROFILE.md)
//   PROFILE (build option)       every PROF_CYCLES (2 ms) the instruction's linear address as "%aaaaaaaa\n"
//                                (sampling profiler, ~500 samples / s; tools/profile.py makes the histogram);
//                                lowest priority: a sample is dropped while other output is being sent
//
// DBGMON_LITE (build option): port E9h, the POST codes, the 8042 / port 92 / IDE command bytes, the snapshot text and
// PROFILE only - no heartbeat line (its bus counters and sampled addresses), no I/O trace. Its output is the same
// byte for byte, in the same clocks, as the full monitor's with the trace off and before the first heartbeat
// (sim/debug_monitor/tb_dbgmon_eq.v, LITE=1). The memory / IP / VIDEO_DBG inputs are then unused, and the taps
// that feed them in pc_soc.v are optimized away. (sys100 spec S1: ~0.8k FFs of room at 100 MHz)
//
// Output is a byte stream (out_valid/out_data/out_ready) that the console mux sends
// to the UART when the console port is idle.
module debug_monitor #(
    parameter HB_CYCLES = 50000000,
    parameter PROF_CYCLES = 100000
)(
    input               clk,
    input               rst_n,

    // CPU I/O bus (snooped; an accepted write is io_write && !io_waitrequest)
    input       [15:0]  io_address,
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    input               io_waitrequest,
    input               io_readdatavalid,
    input       [31:0]  io_readdata,
    input               io_trace,               // log every I/O access
    output              dbg_stall,              // hold a port E9h write while the FIFO is full

    // CPU memory bus (snooped)
    input       [31:0]  mem_address,
    input               mem_read,
    input               mem_write,
    input       [2:0]   mem_burstcount,
    input               mem_readdatavalid,
    input               mem_waitrequest,
    input               l2_hit,                 // pulse: a read was an L2 hit
`ifdef PROFILE_WHY
    input       [4:0]   why,                    // CPU: c3_why's code for this cycle
`endif
    input       [31:0]  linear_ip,              // CPU: CS base + EIP
    input               user_code,              // CPU: the code segment has DPL 3 (V86 / ring 3)
    input               irq_done,               // CPU accepted a hardware interrupt
    input       [7:0]   irq_vector,
    input       [31:0]  vdbg_a,                 // VIDEO_DBG: shown instead of ID
    input       [23:0]  vdbg_b,                 // VIDEO_DBG: shown in IV's upper 24 bits

    // another text source (dbg_snap.v): sent ahead of everything but a message in progress
    input               snap_valid,
    input       [7:0]   snap_data,
    output              snap_ready,

    output              out_valid,
    output      [7:0]   out_data,
    input               out_ready
);

// ---------------------------------------------------------------- FIFO (64 bytes)
reg [7:0] fifo [0:63];
reg [5:0] f_wr, f_rd;
reg [6:0] f_cnt;
wire      f_full  = f_cnt[6];
wire      f_empty = (f_cnt == 7'd0);
reg       push;
reg [7:0] push_data;
wire      pop = out_ready && !f_empty;

assign out_valid = !f_empty;
assign out_data  = fifo[f_rd];

always @(posedge clk) begin
    if (!rst_n) begin
        f_wr <= 6'd0; f_rd <= 6'd0; f_cnt <= 7'd0;
    end else begin
        if (push && !f_full) begin fifo[f_wr] <= push_data; f_wr <= f_wr + 6'd1; end
        if (pop) f_rd <= f_rd + 6'd1;
        f_cnt <= f_cnt + ((push && !f_full) ? 7'd1 : 7'd0) - (pop ? 7'd1 : 7'd0);
    end
end

// (85 MHz) the snooped bus one clock late: everything but the debug port's own handshake (sel_dbg / dbg_stall /
// dbg_accept) sees q_*, so the I/O bus's waitrequest mux (VGA, memory arbiter) ends at these registers
reg  [15:0] q_io_address;
reg  [3:0]  q_io_byteenable;
reg         q_io_read, q_io_write, q_io_waitrequest, q_io_readdatavalid;
reg  [31:0] q_io_writedata, q_io_readdata;
always @(posedge clk) begin
    q_io_address <= io_address; q_io_byteenable <= io_byteenable; q_io_read <= io_read && rst_n;
    q_io_write <= io_write && rst_n; q_io_waitrequest <= io_waitrequest; q_io_readdatavalid <= io_readdatavalid && rst_n;
    q_io_writedata <= io_writedata; q_io_readdata <= io_readdata;
end

// ---------------------------------------------------------------- snoops
wire sel_dbg  = io_address == 16'h00E8 && io_byteenable[1];                  // port E9h
wire sel_post = q_io_address == 16'h0080 && q_io_byteenable[0];
wire sel_kbc  = q_io_address == 16'h0064 && q_io_byteenable[0];
wire sel_p92  = q_io_address == 16'h0090 && q_io_byteenable[2];
wire sel_kbd  = q_io_address == 16'h0060 && q_io_byteenable[0];
wire sel_ide  = q_io_address == 16'h01F4 && q_io_byteenable[3];

// Room for a debug byte plus a pending message; held writes wait here.
// (also while a debug byte is still waiting for the sequencer: a second one would overwrite it)
assign dbg_stall = io_write && sel_dbg && (f_cnt > 7'd40 || pend_chr);

wire dbg_accept  = io_write && sel_dbg && !dbg_stall;     // (port E9h: the bus's waitrequest there is dbg_stall)
wire post_accept = q_io_write && sel_post && !q_io_waitrequest;
wire kbc_accept  = q_io_write && (sel_kbc || sel_p92 || sel_kbd || sel_ide) && !q_io_waitrequest;

wire [7:0] dbg_byte = io_writedata[15:8];

reg        pend_chr, pend_post, pend_kbc;
reg [7:0]  chr, post, kbc;
reg [1:0]  kbc_kind;
`ifndef DBGMON_LITE
reg [31:0] last_read;
reg [7:0]  last_post;
reg [26:0] hb_cnt;                              // (HB_CYCLES up to 2^27: 134 MHz)
reg        pend_hb;
// I/O trace
reg        pend_io, io_w, io_rwait;
reg [1:0]  io_lo_r;
reg [15:0] io_port;
// the last access logged: an access identical to it (direction, port, value) is not logged
// again (status polling, delay loops of port reads, repeated EOIs)
reg        tr_w;
reg [15:0] tr_port;
reg [7:0]  tr_byte;
reg [7:0]  io_byte;
wire       io_acc = (q_io_read || q_io_write) && !q_io_waitrequest;
wire [1:0] io_lo  = q_io_byteenable[0] ? 2'd0 : q_io_byteenable[1] ? 2'd1 : q_io_byteenable[2] ? 2'd2 : 2'd3;
wire [15:0] io_addr_b = q_io_address + { 14'd0, io_lo };
wire [7:0] io_lane = q_io_writedata[io_lo*8 +: 8];
`ifdef TRACE_FIFO
// TRACE_FIFO: a lossless trace of the DMA (00-0F, page 80-8F), Sound Blaster (220-22F, not the
// 22C status polls) and PIC mask (21, A1) ports through a 512-entry record queue
// TRACE_DMA_ALL: both DMA controllers (00-0F, C0-DF), the pages, the EISA-style extended DMA ports (4xx) and the card,
// not the PIC masks (Windows NT's Standard PC HAL rewrites them at every IRQL change: they would fill the queue)
`ifdef TRACE_DMA_ALL
wire       tq_port = io_addr_b[15:4] == 12'h000 || io_addr_b[15:4] == 12'h008 || io_addr_b[15:4] == 12'h022 ||
                     io_addr_b[15:5] == 11'h006 || io_addr_b[15:8] == 8'h04;
`else
wire       tq_port = io_addr_b[15:4] == 12'h000 || io_addr_b[15:4] == 12'h008 || io_addr_b[15:4] == 12'h022 ||
                     io_addr_b == 16'h0021 || io_addr_b == 16'h00A1;
`endif
reg [56:0] tq [0:511];                                  // { W, port, value, linear IP } ("W22c0f@c0001234 ")
reg [31:0] tq_ip;                                       // the IP of a read in flight
reg [8:0]  tq_wr, tq_rd;
wire       tq_empty = tq_wr == tq_rd;
`endif
wire       io_skip = q_io_address == 16'h01F0 || q_io_address == 16'h00E8 ||
                     q_io_address == 16'h0080 || q_io_address == 16'h8888;                                    // 0 {64} 1 <92> 2 (60) 3 |1F7|
`endif // !DBGMON_LITE

// ---------------------------------------------------------------- message sequencer
function [7:0] hex(input [3:0] v);
    hex = (v < 4'd10) ? (8'h30 + v) : (8'h57 + v);    // '0'-'9', 'a'-'f'
endfunction

`ifndef DBGMON_LITE
// ---------------------------------------------------------------- bus statistics
reg [31:0] c_wf, c_wr, c_rf, c_rr, c_st, c_rd, c_id, c_io, c_l2;   // counting
reg [31:0] s_ip;                                        // sampled instruction address
// the last instruction address below 0xC0000000 (outside the Windows VMM / VxDs: VM code -
// V86 or the system VM - even when it runs only one instruction between traps)
reg [31:0] last_uip;
always @(posedge clk) if (user_code) last_uip <= linear_ip;
reg [31:0] c_iq, s_iq, s_iv;
reg [7:0]  last_iv;
reg [31:0] s_wf, s_wr, s_rf, s_rr, s_st, s_rd, s_id, s_io, s_l2;   // last period (being printed)
reg        io_pend;                                     // I/O read accepted, data not back yet
reg [31:0] s_read;
reg [7:0]  s_post;
reg [2:0]  rd_left;                                     // read beats still to come
wire       is_fb   = mem_address[31:24] == 8'hE0;
wire       w_acc   = mem_write && !mem_waitrequest;
wire       r_acc   = mem_read  && !mem_waitrequest;
wire       hb_tick = (hb_cnt == HB_CYCLES - 1);

always @(posedge clk) begin
    if (!rst_n) begin
        c_wf <= 0; c_wr <= 0; c_rf <= 0; c_rr <= 0; c_st <= 0; c_rd <= 0; c_id <= 0; c_io <= 0; c_l2 <= 0;
        rd_left <= 3'd0; io_pend <= 1'b0; c_iq <= 0; last_iv <= 8'd0;
    end else begin
        if (r_acc)                  rd_left <= (mem_burstcount == 3'd0) ? 3'd1 : mem_burstcount;
        else if (mem_readdatavalid && rd_left != 3'd0) rd_left <= rd_left - 3'd1;
        if (q_io_read && !q_io_waitrequest) io_pend <= 1'b1;
        else if (q_io_readdatavalid)      io_pend <= 1'b0;
        if (hb_tick) begin
            s_wf <= c_wf; s_wr <= c_wr; s_rf <= c_rf; s_rr <= c_rr; s_st <= c_st; s_rd <= c_rd; s_id <= c_id; s_io <= c_io; s_l2 <= last_uip; s_ip <= linear_ip;
            s_iq <= c_iq; s_iv <= { 24'd0, last_iv }; c_iq <= 0;
`ifdef VIDEO_DBG
 `define HB_EXTRA
`endif
`ifdef IRQ_DBG
 `define HB_EXTRA
`endif
`ifdef PIC_DBG
 `define HB_EXTRA
`endif
`ifdef HB_EXTRA
            // VIDEO_DBG / IRQ_DBG (pc_soc: vdbg_a / vdbg_b)
            // VIDEO_DBG: ID = { times the ASVGA mode stopped being valid, ASVGA start offset };
            // IV = { words skipped, words dropped (FIFO full), ASVGA register writes, vector }
            // (running counts, 8 bits each)
            s_id <= vdbg_a; s_iv <= { vdbg_b, last_iv };
`endif
            s_read <= last_read; s_post <= last_post;
            c_wf <= 0; c_wr <= 0; c_rf <= 0; c_rr <= 0; c_st <= 0; c_rd <= 0; c_id <= 0; c_io <= 0; c_l2 <= 0;
        end else begin
            if (w_acc &&  is_fb) c_wf <= c_wf + 1;
            if (w_acc && !is_fb) c_wr <= c_wr + 1;
            if (r_acc &&  is_fb) c_rf <= c_rf + 1;
            if (r_acc && !is_fb) c_rr <= c_rr + 1;
            if ((mem_read || mem_write) && mem_waitrequest) c_st <= c_st + 1;
            if (rd_left != 3'd0) c_rd <= c_rd + 1;
            if (!mem_read && !mem_write && rd_left == 3'd0) c_id <= c_id + 1;
            if (q_io_read || q_io_write || io_pend) c_io <= c_io + 1;
            if (l2_hit) c_l2 <= c_l2 + 1;
            if (irq_done) begin c_iq <= c_iq + 1; last_iv <= irq_vector; end
        end
    end
end

// heartbeat line, character i (length HB_LEN)
localparam HB_LEN = 124;
// hb_f / hb_j: the field (0..11) and the character in it (0..8) for i >= 14, counted along
// with m_i (instead of (i - 14) / 9 and % 9: too deep for one cycle)
reg [3:0] hb_f, hb_j;
function [7:0] hb_char(input [6:0] i, input [3:0] f, input [3:0] j);
    reg [31:0] v;
    begin
        if (i == 0) hb_char = 8'h0D;
        else if (i == 1) hb_char = 8'h0A;
        else if (i == 2) hb_char = "@";
        else if (i < 11) hb_char = hex(s_read[31 - 4*(i - 3) -: 4]);
        else if (i == 11) hb_char = " ";
        else if (i == 12) hb_char = hex(s_post[7:4]);
        else if (i == 13) hb_char = hex(s_post[3:0]);
        else if (i < 122) begin
            case (f)
                0: v = s_wf; 1: v = s_wr; 2: v = s_rf; 3: v = s_rr;
                4: v = s_st; 5: v = s_rd; 6: v = s_id; 7: v = s_io; 8: v = s_l2; 9: v = s_ip;
                10: v = s_iq; default: v = s_iv;
            endcase
            hb_char = (j == 0) ? " " : hex(v[31 - 4*(j - 1) -: 4]);
        end
        else if (i == 122) hb_char = 8'h0D;
        else hb_char = 8'h0A;
    end
endfunction
`endif // !DBGMON_LITE

reg [7:0] msg [0:15];                          // (16: ASVGA_LOG lines)
reg [6:0] m_len, m_i;
`ifndef DBGMON_LITE
reg       m_hb;                                         // sending the heartbeat line
`endif
wire      busy = (m_i < m_len);
assign    snap_ready = !busy && snap_valid;
`ifdef ASVGA_LOG
reg        pend_dl;
reg [15:0] dl_idx;
reg [7:0]  dl_lo;
reg [3:0]  dl_i;
reg [15:0] dl_v;
reg [31:0] dl_ip;
wire       dl_wacc = q_io_write && !q_io_waitrequest;
`endif

// (`M_HB0: "not the heartbeat line" in a message branch; nothing in DBGMON_LITE)
`ifdef DBGMON_LITE
`define M_HB0
`else
`define M_HB0 m_hb <= 1'b0;
`endif

`ifdef PROFILE
reg [17:0] pf_cnt;
reg        pend_pf;
reg [31:0] pf_ip;
`ifdef PROFILE_WHY
reg [4:0]  pf_why;
`endif
always @(posedge clk) begin
    if (!rst_n) begin pf_cnt <= 18'd0; end
    else if (pf_cnt == PROF_CYCLES - 1) begin
        pf_cnt <= 18'd0; pf_ip <= linear_ip;
`ifdef PROFILE_WHY
        pf_why <= why;
`endif
    end
    else pf_cnt <= pf_cnt + 18'd1;
end
wire pf_tick = pf_cnt == 18'd0;
`endif

always @(posedge clk) begin
    if (!rst_n) begin
`ifdef PROFILE
        pend_pf <= 1'b0;
`endif
        pend_chr <= 1'b0; pend_post <= 1'b0; pend_kbc <= 1'b0;
`ifndef DBGMON_LITE
        pend_hb <= 1'b0; pend_io <= 1'b0;
`endif
`ifdef ASVGA_LOG
        pend_dl <= 1'b0; dl_idx <= 16'd0; dl_lo <= 8'd0;
`endif
`ifndef DBGMON_LITE
        io_rwait <= 1'b0; tr_w <= 1'b0; tr_port <= 16'hFFFF; tr_byte <= 8'h00;
`ifdef TRACE_FIFO
        tq_wr <= 9'd0; tq_rd <= 9'd0;
`endif
        m_hb <= 1'b0;
        hb_cnt <= 27'd0; last_read <= 32'd0; last_post <= 8'd0;
`endif
        m_len <= 7'd0; m_i <= 7'd0; push <= 1'b0;
    end else begin
`ifndef DBGMON_LITE
        if (mem_read && !mem_waitrequest) last_read <= mem_address;
`endif

        if (dbg_accept)  begin pend_chr  <= 1'b1; chr  <= dbg_byte; end
`ifdef DBGMON_LITE
`elsif TRACE_FIFO
        if (io_acc && io_trace && tq_port && !io_rwait) begin
            if (q_io_write) begin
                if (!(tr_w && tr_port == io_addr_b && tr_byte == io_lane) && (tq_wr + 9'd1) != tq_rd) begin
                    tq[tq_wr] <= { 1'b1, io_addr_b, io_lane, linear_ip }; tq_wr <= tq_wr + 9'd1;
                    tr_w <= 1'b1; tr_port <= io_addr_b; tr_byte <= io_lane;
                end
            end else begin io_rwait <= 1'b1; io_port <= io_addr_b; io_lo_r <= io_lo; tq_ip <= linear_ip; end
        end
        if (io_rwait && q_io_readdatavalid) begin : trq
            reg [7:0] v;
            v = q_io_readdata[io_lo_r*8 +: 8];
            io_rwait <= 1'b0;
            if (io_port != 16'h022C && !(!tr_w && tr_port == io_port && tr_byte == v) && (tq_wr + 9'd1) != tq_rd) begin
                tq[tq_wr] <= { 1'b0, io_port, v, tq_ip }; tq_wr <= tq_wr + 9'd1;
                tr_w <= 1'b0; tr_port <= io_port; tr_byte <= v;
            end
        end
`else
        if (io_acc && io_trace && !io_skip && !pend_io && !busy && !io_rwait) begin
            io_w <= q_io_write; io_port <= io_addr_b; io_byte <= io_lane; io_lo_r <= io_lo;
            if (q_io_write) begin
                if (!(tr_w && tr_port == io_addr_b && tr_byte == io_lane)) begin
                    pend_io <= 1'b1; tr_w <= 1'b1; tr_port <= io_addr_b; tr_byte <= io_lane;
                end
            end else io_rwait <= 1'b1;          // the data comes with q_io_readdatavalid
        end
        if (io_rwait && q_io_readdatavalid) begin : trd
            reg [7:0] v;
            v = q_io_readdata[io_lo_r*8 +: 8];
            io_rwait <= 1'b0;
            io_byte  <= v;
            if (!(!tr_w && tr_port == io_port && tr_byte == v)) begin
                pend_io <= 1'b1; tr_w <= 1'b0; tr_port <= io_port; tr_byte <= v;
            end
        end
`endif
        if (kbc_accept) begin
            pend_kbc <= 1'b1;
            kbc_kind <= sel_p92 ? 2'd1 : sel_kbd ? 2'd2 : sel_ide ? 2'd3 : 2'd0;
            kbc <= sel_p92 ? q_io_writedata[23:16] : sel_ide ? q_io_writedata[31:24] : q_io_writedata[7:0];
        end
`ifdef ASVGA_LOG
        // ASVGA_LOG: writes to the ASVGA registers that move or size the picture (1-4 XRES YRES BPP ENABLE, 6-9
        // VIRT_WIDTH VIRT_HEIGHT X_OFFSET Y_OFFSET), decoded as asvga.v does (index at 1CEh, data low byte at 1CFh,
        // the write happens with the high byte at 1D0h): "Di=vvvv@iiiiiiii" with the CPU's linear IP
        if (dl_wacc && q_io_address == 16'h01CC) begin
            if (q_io_byteenable[3:2] == 2'b11)      dl_idx <= q_io_writedata[31:16];
            else if (q_io_byteenable[3:2] == 2'b01) dl_idx[7:0] <= q_io_writedata[23:16];
            else if (q_io_byteenable[3:2] == 2'b10) dl_lo <= q_io_writedata[31:24];
        end
        if (dl_wacc && q_io_address == 16'h01D0 && q_io_byteenable[0] &&
            ((dl_idx >= 16'd1 && dl_idx <= 16'd4) || (dl_idx >= 16'd6 && dl_idx <= 16'd9))) begin
            pend_dl <= 1'b1; dl_i <= dl_idx[3:0]; dl_v <= { q_io_writedata[7:0], dl_lo }; dl_ip <= linear_ip;
        end
`endif
        if (post_accept) begin pend_post <= 1'b1; post <= q_io_writedata[7:0]; end
`ifndef DBGMON_LITE
        if (post_accept) last_post <= q_io_writedata[7:0];
        if (hb_tick) begin hb_cnt <= 27'd0; pend_hb <= 1'b1; end
        else hb_cnt <= hb_cnt + 27'd1;
`endif
`ifdef PROFILE
        if (pf_tick) pend_pf <= 1'b1;
`endif

        push <= 1'b0;
        if (busy) begin
            if (!f_full && !push) begin
`ifdef DBGMON_LITE
                push <= 1'b1; push_data <= msg[m_i[3:0]]; m_i <= m_i + 7'd1;
`else
                push <= 1'b1; push_data <= m_hb ? hb_char(m_i, hb_f, hb_j) : msg[m_i[3:0]]; m_i <= m_i + 7'd1;
                if (m_i >= 7'd14) begin
                    if (hb_j == 4'd8) begin hb_j <= 4'd0; hb_f <= hb_f + 4'd1; end
                    else hb_j <= hb_j + 4'd1;
                end
`endif
            end
        end else if (snap_valid) begin
            msg[0] <= snap_data; m_len <= 7'd1; m_i <= 7'd0; `M_HB0
        end else if (pend_chr && !dbg_accept) begin
            pend_chr <= 1'b0;
            msg[0] <= chr; m_len <= 7'd1; m_i <= 7'd0; `M_HB0
`ifndef DBGMON_LITE
        end else if (pend_hb) begin
            pend_hb <= 1'b0;
            m_len <= HB_LEN; m_i <= 7'd0; m_hb <= 1'b1; hb_f <= 4'd0; hb_j <= 4'd0;
`ifdef TRACE_FIFO
        end else if (!tq_empty) begin : tqo
            reg [56:0] e;
            e = tq[tq_rd];
            tq_rd <= tq_rd + 9'd1;
            // "Wppp" (traced ports are below 1000h) "vv@iiiiiiii "
            msg[0] <= e[56] ? "W" : "R";
            msg[1] <= hex(e[51:48]); msg[2] <= hex(e[47:44]); msg[3] <= hex(e[43:40]);
            msg[4] <= hex(e[39:36]); msg[5] <= hex(e[35:32]); msg[6] <= "@";
            msg[7] <= hex(e[31:28]); msg[8] <= hex(e[27:24]); msg[9] <= hex(e[23:20]); msg[10] <= hex(e[19:16]);
            msg[11] <= hex(e[15:12]); msg[12] <= hex(e[11:8]); msg[13] <= hex(e[7:4]); msg[14] <= hex(e[3:0]); msg[15] <= " ";
            m_len <= 7'd16;
            m_i <= 7'd0; m_hb <= 1'b0;
`endif
`endif // !DBGMON_LITE
`ifdef ASVGA_LOG
        end else if (pend_dl) begin
            pend_dl <= 1'b0;
            msg[0] <= "D"; msg[1] <= hex(dl_i); msg[2] <= "=";
            msg[3] <= hex(dl_v[15:12]); msg[4] <= hex(dl_v[11:8]); msg[5] <= hex(dl_v[7:4]); msg[6] <= hex(dl_v[3:0]);
            msg[7] <= "@";
            msg[8] <= hex(dl_ip[31:28]); msg[9] <= hex(dl_ip[27:24]); msg[10] <= hex(dl_ip[23:20]); msg[11] <= hex(dl_ip[19:16]);
            msg[12] <= hex(dl_ip[15:12]); msg[13] <= hex(dl_ip[11:8]); msg[14] <= hex(dl_ip[7:4]); msg[15] <= hex(dl_ip[3:0]);
            m_len <= 7'd16; m_i <= 7'd0; `M_HB0
`endif
`ifndef DBGMON_LITE
        end else if (pend_io && !io_acc) begin
            pend_io <= 1'b0;
            msg[0] <= io_w ? "W" : "R";
            msg[1] <= hex(io_port[15:12]); msg[2] <= hex(io_port[11:8]);
            msg[3] <= hex(io_port[7:4]);   msg[4] <= hex(io_port[3:0]);
            msg[5] <= "="; msg[6] <= hex(io_byte[7:4]); msg[7] <= hex(io_byte[3:0]); msg[8] <= " ";
            m_len <= 7'd9;
            m_i <= 7'd0; m_hb <= 1'b0;
`endif // !DBGMON_LITE
        end else if (pend_kbc && !kbc_accept) begin
            pend_kbc <= 1'b0;
            case (kbc_kind)
                2'd0: begin msg[0] <= "{"; msg[3] <= "}"; end
                2'd1: begin msg[0] <= "<"; msg[3] <= ">"; end
                2'd2: begin msg[0] <= "("; msg[3] <= ")"; end
                default: begin msg[0] <= "|"; msg[3] <= "|"; end
            endcase
            msg[1] <= hex(kbc[7:4]); msg[2] <= hex(kbc[3:0]);
            m_len <= 7'd4; m_i <= 7'd0; `M_HB0
        end else if (pend_post && !post_accept) begin
            pend_post <= 1'b0;
            msg[0] <= "["; msg[1] <= hex(post[7:4]); msg[2] <= hex(post[3:0]); msg[3] <= "]";
            m_len <= 7'd4; m_i <= 7'd0; `M_HB0
`ifdef PROFILE
        end else if (pend_pf && !pf_tick) begin
            pend_pf <= 1'b0;
            msg[0] <= "%";
            msg[1] <= hex(pf_ip[31:28]); msg[2] <= hex(pf_ip[27:24]); msg[3] <= hex(pf_ip[23:20]); msg[4] <= hex(pf_ip[19:16]);
            msg[5] <= hex(pf_ip[15:12]); msg[6] <= hex(pf_ip[11:8]); msg[7] <= hex(pf_ip[7:4]); msg[8] <= hex(pf_ip[3:0]);
`ifdef PROFILE_WHY
            msg[9] <= hex({ 3'd0, pf_why[4] }); msg[10] <= hex(pf_why[3:0]); msg[11] <= 8'h0A;
            m_len <= 7'd12;
`else
            msg[9] <= 8'h0A;
            m_len <= 7'd10;
`endif
            m_i <= 7'd0; `M_HB0
`endif
        end
    end
end

`undef M_HB0
endmodule
