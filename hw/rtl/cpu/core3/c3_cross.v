// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_cross: the clock crossing between the CPU clock (clk_cpu, 75 MHz) and the PC system's devices (clk, 58.8 MHz)
// (docs/CORE3_PIPELINE.md section 9; docs/CORE3_BUILD.md "Step 6" and "Memory system at 75 MHz"). Since bus75 the
// memory system (arbiter, mem_map, DDR3 bridge + L2), the PIC and the blitter are on clk_cpu too; what crosses here is
//   - mem_map's device port (c_* memory side): our VGA's window A0000-BFFFF and the hardware cursor's registers
//     (E0FFFxxx writes) - any master's accesses there (CPU, blitter, ISA DMA);
//   - the CPU's I/O master (c_io_*) for every port not on clk_cpu (pc_soc keeps 20h / A0h (PIC) and 2A0h-2BFh
//     (blitter) on its side).
//
//   command FIFO (clk_cpu -> clk, async_fifo, 8 x 109 bits, LUT RAM): one entry per transaction, in order:
//       memory read { address, burst 1-4 }, memory write { address, 1-2 beats with their byte enables and data },
//       I/O read, I/O write
//   response FIFO (clk -> clk_cpu, 16 x 34 bits): memory read beats, I/O read data, I/O write done
//
// One ordered channel for everything, so the devices see the accesses in the order they were made: a write still in
// the FIFO is on the device bus before a later I/O access (the core starts I/O once its write buffer is empty, and a
// write leaves the write buffer when the arbiter / mem_map / this FIFO took it). The system side runs one
// transaction at a time.
//   Memory writes are posted (taken as soon as the FIFO has room); a burst of 3-4 beats goes as single writes, each
//   to its own address. Reads are taken at once and answered by the response FIFO (readdatavalid per beat); a read is
//   put on the device bus only when the response FIFO has room for its beats.
//   I/O writes are not posted: waitrequest stays up until the system side has seen the device take the write.
//   I/O reads: taken at once, data from the response FIFO.
// (Until bus75 the PIC was on clk and its interrupt handshake crossed here too, with a vector hold in the PIC.)
//
// Reset: s_rst_n (the system's CPU reset, synchronous to clk) resets the system side and, through a synchronizer
// (asynchronous assert, synchronous release on clk_cpu), the CPU side and the CPU domain (c_rst_n): both FIFO sides
// are in reset together and the CPU side leaves it last.
module c3_cross #(
    parameter CA = 3,                           // command FIFO depth 2**CA
    parameter RA = 4                            // response FIFO depth 2**RA
)(
    // ---------------------------------------------------------------- CPU side (clk_cpu)
    input               clk_cpu,
    output              c_rst_n,                // the core's reset (clk_cpu domain)
    input       [31:0]  c_address,
    input       [31:0]  c_writedata,
    input       [3:0]   c_byteenable,
    input       [2:0]   c_burstcount,
    input               c_write,
    input               c_read,
    output              c_waitrequest,
    output reg          c_readdatavalid,
    output reg  [31:0]  c_readdata,
    input       [15:0]  c_io_address,
    input       [3:0]   c_io_byteenable,
    input               c_io_read,
    input               c_io_write,
    input       [31:0]  c_io_writedata,
    output              c_io_waitrequest,
    output reg          c_io_readdatavalid,
    output reg  [31:0]  c_io_readdata,

    // ---------------------------------------------------------------- system side (clk)
    input               clk,
    input               s_rst_n,
    output reg  [31:0]  avm_address,
    output reg  [31:0]  avm_writedata,
    output reg  [3:0]   avm_byteenable,
    output reg  [2:0]   avm_burstcount,
    output reg          avm_write,
    output reg          avm_read,
    input               avm_waitrequest,
    input               avm_readdatavalid,
    input       [31:0]  avm_readdata,
    output reg  [15:0]  io_address,
    output reg  [3:0]   io_byteenable,
    output reg          io_read,
    output reg          io_write,
    output reg  [31:0]  io_writedata,
    input               io_waitrequest,
    input               io_readdatavalid,
    input       [31:0]  io_readdata
);
localparam CW = 109, RW = 34;
localparam [1:0] K_MRD = 2'd0, K_MWR = 2'd1, K_IORD = 2'd2, K_IOWR = 2'd3;
localparam [1:0] R_MEM = 2'd0, R_IORD = 2'd1, R_IOWR = 2'd2;

//==============================================================================================================
// reset
//==============================================================================================================
(* ASYNC_REG = "TRUE" *) reg [2:0] crs;
always @(posedge clk_cpu or negedge s_rst_n)
    if(!s_rst_n) crs <= 3'b000;
    else         crs <= { crs[1:0], 1'b1 };
assign c_rst_n = crs[2];
wire c_rst = ~crs[2];
wire s_rst = ~s_rst_n;

//==============================================================================================================
// FIFOs
//==============================================================================================================
wire          cf_full, cf_empty, rf_full, rf_empty;
wire          cf_push, rf_push;
reg           cf_pop;
wire [CW-1:0] cf_in, cf_head;
wire [RW-1:0] rf_in, rf_head;
wire [RA:0]   rf_cnt;
async_fifo #(.WIDTH(CW), .ABITS(CA)) cmd_fifo (
    .wr_clk(clk_cpu), .wr_rst(c_rst), .wr_en(cf_push), .wr_data(cf_in), .full(cf_full), .wr_count(),
    .rd_clk(clk),     .rd_rst(s_rst), .rd_en(cf_pop),  .rd_data(cf_head), .empty(cf_empty)
);
async_fifo #(.WIDTH(RW), .ABITS(RA)) rsp_fifo (
    .wr_clk(clk),     .wr_rst(s_rst), .wr_en(rf_push), .wr_data(rf_in), .full(rf_full), .wr_count(rf_cnt),
    .rd_clk(clk_cpu), .rd_rst(c_rst), .rd_en(~rf_empty), .rd_data(rf_head), .empty(rf_empty)
);

//==============================================================================================================
// CPU side
//==============================================================================================================
reg          wb1;                               // a 2-beat write's first beat is held (st_*)
reg  [2:0]   wl;                                // a 3-4 beat write: beats still to come (each sent as a single write)
reg  [31:0]  wn;                                // ... the next beat's address
reg  [31:0]  st_a, st_d;
reg  [3:0]   st_be;
reg          io_ws;                             // an I/O write is in the FIFO, its completion not back yet
reg          io_wack;                           // ... back (one cycle: the core's waitrequest low)
wire         can     = ~cf_full;
wire         m_wr_go = c_write && can;          // a write beat taken
wire         m_rd_go = c_read && ~c_write && can;
wire         io_rd_go = c_io_read && ~c_read && ~c_write && can;
wire         io_wr_go = c_io_write && ~io_ws && ~c_read && ~c_write && can;
wire         m_wr_push = m_wr_go && (wb1 || wl != 3'd0 || c_burstcount != 3'd2);
assign c_waitrequest    = ~can;
assign c_io_waitrequest = c_io_write ? ~io_wack : ~io_rd_go;
assign cf_push = m_wr_push || m_rd_go || io_rd_go || io_wr_go;
// { kind, address, burst, be0, d0, be1, d1 }
assign cf_in = m_wr_go   ? (wb1 ? { K_MWR, st_a, 3'd2, st_be, st_d, c_byteenable, c_writedata }
                                : { K_MWR, (wl != 3'd0) ? wn : c_address, 3'd1, c_byteenable, c_writedata, 4'd0, 32'd0 }) :
               m_rd_go   ? { K_MRD, c_address, c_burstcount, c_byteenable, 32'd0, 4'd0, 32'd0 } :
               io_rd_go  ? { K_IORD, 16'd0, c_io_address, 3'd1, c_io_byteenable, 32'd0, 4'd0, 32'd0 } :
                           { K_IOWR, 16'd0, c_io_address, 3'd1, c_io_byteenable, c_io_writedata, 4'd0, 32'd0 };
wire [1:0]   rk = rf_head[33:32];
wire [31:0]  rd = rf_head[31:0];
always @(posedge clk_cpu) begin
    if(c_rst) begin
        wb1 <= 1'b0; wl <= 3'd0; wn <= 32'd0; io_ws <= 1'b0; io_wack <= 1'b0;
        c_readdatavalid <= 1'b0; c_io_readdatavalid <= 1'b0;
        c_readdata <= 32'd0; c_io_readdata <= 32'd0; st_a <= 32'd0; st_d <= 32'd0; st_be <= 4'd0;
    end
    else begin
        if(m_wr_go && ~wb1 && wl == 3'd0 && c_burstcount == 3'd2) begin wb1 <= 1'b1; st_a <= c_address; st_d <= c_writedata; st_be <= c_byteenable; end
        else if(m_wr_push) wb1 <= 1'b0;
        // (bus75: the memory side is now the memory map's device port, which also carries the blitter's and DMA's
        //  accesses: a burst of 3-4 write beats goes as single writes, each to its own address)
        if(m_wr_go && ~wb1 && wl == 3'd0 && c_burstcount > 3'd2) begin wl <= c_burstcount - 3'd1; wn <= c_address + 32'd4; end
        else if(m_wr_go && wl != 3'd0) begin wl <= wl - 3'd1; wn <= wn + 32'd4; end
        if(io_wr_go) io_ws <= 1'b1;
        else if(io_wack) io_ws <= 1'b0;
        c_readdatavalid    <= ~rf_empty && rk == R_MEM;
        c_io_readdatavalid <= ~rf_empty && rk == R_IORD;
        io_wack            <= ~rf_empty && rk == R_IOWR;
        c_readdata    <= rd;
        c_io_readdata <= rd;
    end
end

//==============================================================================================================
// system side: one transaction at a time
//==============================================================================================================
wire [1:0]   hk   = cf_head[108:107];
wire [31:0]  ha   = cf_head[106:75];
wire [2:0]   hbc  = cf_head[74:72];
wire [3:0]   hbe0 = cf_head[71:68];
wire [31:0]  hd0  = cf_head[67:36];
wire [3:0]   hbe1 = cf_head[35:32];
wire [31:0]  hd1  = cf_head[31:0];
localparam [2:0] S_IDLE = 3'd0, S_MRD = 3'd1, S_MWR = 3'd2, S_IORD = 3'd3, S_IOWR = 3'd4, S_RSP = 3'd5;
reg  [2:0]   st;
reg  [2:0]   beats;
reg          two;
reg  [31:0]  d1r, iord;
reg  [3:0]   be1r;
reg  [1:0]   rsp_k;
assign rf_push = (st == S_MRD && avm_readdatavalid) || (st == S_RSP && ~rf_full);
assign rf_in   = st == S_MRD ? { R_MEM, avm_readdata } : { rsp_k, iord };
// a read goes out only when its beats (and two more entries) fit in the response FIFO
wire         rd_room = rf_cnt <= (1 << RA) - 6;
always @(posedge clk) begin
    if(s_rst) begin
        st <= S_IDLE; cf_pop <= 1'b0; beats <= 3'd0; two <= 1'b0;
        d1r <= 32'd0; be1r <= 4'd0; iord <= 32'd0; rsp_k <= 2'd0;
        avm_address <= 32'd0; avm_writedata <= 32'd0; avm_byteenable <= 4'd0; avm_burstcount <= 3'd0; avm_write <= 1'b0; avm_read <= 1'b0;
        io_address <= 16'd0; io_byteenable <= 4'd0; io_read <= 1'b0; io_write <= 1'b0; io_writedata <= 32'd0;
    end
    else begin
        cf_pop   <= 1'b0;
        case(st)
        S_IDLE: if(~cf_pop && ~cf_empty) begin  // (the cycle after a pop the FIFO's head is the next entry)
            case(hk)
            K_MRD: if(rd_room) begin
                avm_address <= ha; avm_burstcount <= hbc; avm_byteenable <= hbe0; avm_read <= 1'b1;
                beats <= hbc; cf_pop <= 1'b1; st <= S_MRD;
            end
            K_MWR: begin
                avm_address <= ha; avm_burstcount <= hbc; avm_byteenable <= hbe0; avm_writedata <= hd0; avm_write <= 1'b1;
                two <= hbc == 3'd2; be1r <= hbe1; d1r <= hd1; cf_pop <= 1'b1; st <= S_MWR;
            end
            K_IORD: begin
                io_address <= ha[15:0]; io_byteenable <= hbe0; io_read <= 1'b1; cf_pop <= 1'b1; st <= S_IORD;
            end
            default: begin                      // K_IOWR
                io_address <= ha[15:0]; io_byteenable <= hbe0; io_writedata <= hd0; io_write <= 1'b1;
                cf_pop <= 1'b1; st <= S_IOWR;
            end
            endcase
        end
        S_MRD: begin
            if(~avm_waitrequest) avm_read <= 1'b0;
            if(avm_readdatavalid) begin
                beats <= beats - 3'd1;
                if(beats == 3'd1) st <= S_IDLE;
            end
        end
        S_MWR: if(~avm_waitrequest) begin
            if(two) begin avm_writedata <= d1r; avm_byteenable <= be1r; two <= 1'b0; end
            else begin avm_write <= 1'b0; st <= S_IDLE; end
        end
        S_IORD: begin                           // (as cpu_io: the read ends at its data; waitrequest only drops it)
            if(io_readdatavalid) begin
                io_read <= 1'b0; iord <= io_readdata; rsp_k <= R_IORD; st <= S_RSP;
            end
            else if(~io_waitrequest) io_read <= 1'b0;
        end
        S_IOWR: if(~io_waitrequest) begin
            io_write <= 1'b0; rsp_k <= R_IOWR; st <= S_RSP;
        end
        default: if(~rf_full) st <= S_IDLE;     // S_RSP
        endcase
    end
end
endmodule
