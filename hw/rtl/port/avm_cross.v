// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// avm_cross: an Avalon-MM master in one clock domain (s_*, the system clock: a device's bus master) reaching a slave
// in another (m_*, the CPU clock: the memory system) - core 3's "memory system at 75 MHz" (docs/CORE3_BUILD.md).
// Two async FIFOs (async_fifo: gray pointers, 2-flop synchronizers, LUT RAM):
//   command FIFO (s -> m, 2**CA x 71 bits): one entry per read (address, burst 1-4) and per write beat (the first
//       beat of a burst carries the burst count);
//   response FIFO (m -> s, 2**RA x 33 bits): read beats and write acknowledges (one per write beat the slave took).
// Master side:
//   - reads and writes are taken as long as the command FIFO has room and the response FIFO has room for everything
//     they can bring back (read beats + one acknowledge per write beat: `cred`), so reads may be outstanding and the
//     response FIFO never overflows;
//   - writes are posted, except a single-beat write with s_np = 1: its waitrequest stays up until every write sent so
//     far has been taken by the slave (the ISA DMA controller: its transfer - and the device's interrupt after it -
//     must not overtake the data on its way to memory);
//   - s_pend: write beats sent and not yet taken by the slave (the blitter's busy bit; the boot loader's done).
// Slave side: commands pass an output register (m_* are registers); a write burst is started only when all its
// beats are in the FIFO, so its beats reach the slave back to back (the arbiter / memory map expect that).
// Reset: each side its own (synchronous, active high); hold both in reset together.
module avm_cross #(
    parameter CA = 3,                           // command FIFO depth 2**CA (>= 4: a whole write burst)
    parameter RA = 4                            // response FIFO depth 2**RA
)(
    // ---------------------------------------------------------------- master side (s_clk)
    input               s_clk,
    input               s_rst,
    input       [31:0]  s_address,
    input       [3:0]   s_byteenable,
    input       [2:0]   s_burstcount,
    input               s_read,
    input               s_write,
    input       [31:0]  s_writedata,
    input               s_np,                   // a single-beat write: not posted
    output              s_waitrequest,
    output              s_readdatavalid,
    output      [31:0]  s_readdata,
    output              s_pend,

    // ---------------------------------------------------------------- slave side (m_clk)
    input               m_clk,
    input               m_rst,
    output reg  [31:0]  m_address,
    output reg  [3:0]   m_byteenable,
    output reg  [2:0]   m_burstcount,
    output reg          m_read,
    output reg          m_write,
    output reg  [31:0]  m_writedata,
    input               m_waitrequest,
    input               m_readdatavalid,
    input       [31:0]  m_readdata
);
localparam CW = 71, RW = 33;
localparam [RA:0] LIM = (1 << RA) - 2;          // response entries that may be owed (a little below the depth: the
                                                // writer's view of the reader's pointer lags)

wire          cf_full, cf_empty, rf_full, rf_empty;
wire          cf_push, cf_pop, rf_push;
wire [CW-1:0] cf_in, cf_head;
wire [RW-1:0] rf_in, rf_head;
wire [CA:0]   cf_cnt;
async_fifo #(.WIDTH(CW), .ABITS(CA)) cmd_fifo (
    .wr_clk(s_clk), .wr_rst(s_rst), .wr_en(cf_push), .wr_data(cf_in), .full(cf_full), .wr_count(),
    .rd_clk(m_clk), .rd_rst(m_rst), .rd_en(cf_pop),  .rd_data(cf_head), .empty(cf_empty), .rd_count(cf_cnt)
);
async_fifo #(.WIDTH(RW), .ABITS(RA)) rsp_fifo (
    .wr_clk(m_clk), .wr_rst(m_rst), .wr_en(rf_push), .wr_data(rf_in), .full(rf_full), .wr_count(),
    .rd_clk(s_clk), .rd_rst(s_rst), .rd_en(~rf_empty), .rd_data(rf_head), .empty(rf_empty), .rd_count()
);

//==============================================================================================================
// master side
//==============================================================================================================
reg  [RA:0]  cred;                              // response entries owed (read beats + write acknowledges)
reg  [RA:0]  wout;                              // write beats sent, not acknowledged
reg  [2:0]   wleft;                             // beats of the write burst being sent still to come (0: none)
reg          npw;                               // a non-posted write is sent; its master waits for wout == 0
wire [2:0]   sbc    = (s_burstcount == 3'd0) ? 3'd1 : s_burstcount;
wire         wfirst = wleft == 3'd0;
wire [RA:0]  need   = s_read ? { {(RA-2){1'b0}}, sbc } : { {RA{1'b0}}, 1'b1 };
wire         room   = ~cf_full && (cred + need <= LIM);
wire         np_now = s_np && s_write && wfirst && sbc == 3'd1;
wire         rpop   = ~rf_empty;
wire         r_ack  = rf_head[32];
assign cf_push = room && ~npw && (s_read || s_write);
// { first, read, address[31:2], byteenable, burstcount, writedata }
assign cf_in   = { s_read || wfirst, s_read, s_address[31:2], s_byteenable, sbc, s_writedata };
assign s_waitrequest   = ~((cf_push && ~np_now) || (npw && wout == 0));
assign s_readdatavalid = rpop && ~r_ack;
assign s_readdata      = rf_head[31:0];
assign s_pend          = wout != 0;
always @(posedge s_clk) begin
    if(s_rst) begin
        cred <= 0; wout <= 0; wleft <= 3'd0; npw <= 1'b0;
    end
    else begin
        cred <= cred + (cf_push ? need : {(RA+1){1'b0}}) - { {RA{1'b0}}, rpop };
        wout <= wout + { {RA{1'b0}}, cf_push && s_write } - { {RA{1'b0}}, rpop && r_ack };
        if(cf_push && s_write) wleft <= wfirst ? sbc - 3'd1 : wleft - 3'd1;
        if(cf_push && np_now) npw <= 1'b1;
        else if(npw && wout == 0) npw <= 1'b0;
    end
end

//==============================================================================================================
// slave side
//==============================================================================================================
wire         hf  = cf_head[70];
wire         hr  = cf_head[69];
wire [2:0]   hbc = cf_head[34:32];
reg  [2:0]   bleft;                             // beats of the write burst being replayed still in the FIFO
wire         ov    = m_read || m_write;
wire         o_take = ov && ~m_waitrequest;
// the head may go to the output register: a read; a write burst's first beat once all its beats are here; the
// burst's next beats
wire         h_ok  = ~cf_empty && (bleft != 3'd0 || hr || ~hf || cf_cnt >= { {(CA-2){1'b0}}, hbc });
assign cf_pop = h_ok && (~ov || o_take);
reg  [RA:0]  ackc;                              // write acknowledges not yet pushed (read data goes first)
wire [RA:0]  ackc_n = ackc + { {RA{1'b0}}, o_take && m_write };
assign rf_push = m_readdatavalid || ackc_n != 0;
assign rf_in   = m_readdatavalid ? { 1'b0, m_readdata } : { 1'b1, 32'd0 };
always @(posedge m_clk) begin
    if(m_rst) begin
        m_read <= 1'b0; m_write <= 1'b0; m_address <= 32'd0; m_byteenable <= 4'd0; m_burstcount <= 3'd0;
        m_writedata <= 32'd0; bleft <= 3'd0; ackc <= 0;
    end
    else begin
        ackc <= ackc_n - { {RA{1'b0}}, ~m_readdatavalid && ackc_n != 0 };
        if(cf_pop) begin
            m_read <= hr; m_write <= ~hr;
            if(hf) begin m_address <= { cf_head[68:39], 2'b00 }; m_burstcount <= hbc; end
            m_byteenable <= cf_head[38:35]; m_writedata <= cf_head[31:0];
            if(~hr) bleft <= hf ? hbc - 3'd1 : bleft - 3'd1;
        end
        else if(o_take) begin m_read <= 1'b0; m_write <= 1'b0; end
    end
end

// synthesis translate_off
always @(posedge m_clk) if(~m_rst && rf_push && rf_full) $display("[avm_cross] %m %0t: response FIFO overflow", $time);
// synthesis translate_on
endmodule
