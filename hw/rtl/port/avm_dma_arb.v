// Memory arbiter in front of mem_map: the CPU's Avalon master (bursts), the ISA DMA
// controller's byte master (dma8237: one read or write at a time, ISA address in bits
// 23:0) and its word master for the 16-bit channels (dma8237).
// A DMA master gets the bus only when the CPU has no request and no read data
// outstanding, and keeps it until its transfer completes (DMA is rare and slow: a sound
// sample every few microseconds), so no master sees another's responses.
module avm_dma_arb (
    input               clk,
    input               rst_n,

    // CPU
    input       [31:0]  cpu_address,
    input       [3:0]   cpu_byteenable,
    input       [2:0]   cpu_burstcount,
    input               cpu_read,
    input               cpu_write,
    input       [31:0]  cpu_writedata,
    output              cpu_waitrequest,
    output              cpu_readdatavalid,
    output      [31:0]  cpu_readdata,

    // byte DMA (dma8237)
    input       [31:0]  dma_address,
    input               dma_read,
    input               dma_write,
    input       [7:0]   dma_writedata,
    output              dma_waitrequest,
    output reg          dma_readdatavalid,
    output reg  [7:0]   dma_readdata,

    // word DMA (dma16: even byte address)
    input       [31:0]  dw_address,
    input               dw_read,
    input               dw_write,
    input       [15:0]  dw_writedata,
    output              dw_waitrequest,
    output reg          dw_readdatavalid,
    output reg  [15:0]  dw_readdata,

    // debug snapshot reader (dbg_snap.v: 32-bit reads, physical address)
    input       [31:0]  dg_address,
    input               dg_read,
    output              dg_waitrequest,
    output reg          dg_readdatavalid,
    output reg  [31:0]  dg_readdata,

    // 2D blitter (blt2d.v: a full master like the CPU - bursts, reads outstanding)
    input       [31:0]  bt_address,
    input       [3:0]   bt_byteenable,
    input       [2:0]   bt_burstcount,
    input               bt_read,
    input               bt_write,
    input       [31:0]  bt_writedata,
    output              bt_waitrequest,
    output              bt_readdatavalid,

    // to mem_map
    output      [31:0]  bus_address,
    output      [3:0]   bus_byteenable,
    output      [2:0]   bus_burstcount,
    output              bus_read,
    output              bus_write,
    output      [31:0]  bus_writedata,
    input               bus_waitrequest,
    input               bus_readdatavalid,
    input       [31:0]  bus_readdata
);

reg  [3:0] cpu_out;                             // CPU read beats outstanding
reg  [2:0] own;                                 // 0 CPU, 1 byte DMA, 2 word DMA, 3 debug reader, 4 blitter
reg  [3:0] bt_out;                              // blitter read beats outstanding
reg  [5:0] bt_n;                                // blitter beats since it got the bus (it yields after 64)
reg        issued;                              // the DMA request was accepted (read: data pending)

wire       cpu_idle = !cpu_read && !cpu_write && cpu_out == 4'd0;
wire [1:0] blane    = dma_address[1:0];
wire       whalf    = dw_address[1];
wire       d_read   = (own == 3'd1) ? dma_read  : (own == 3'd2) ? dw_read  : dg_read;
wire       d_write  = (own == 3'd1) ? dma_write : (own == 3'd2) ? dw_write : 1'b0;
wire       bt_own   = own == 3'd4;
wire       bt_req   = bt_read || bt_write;
wire       bt_yield = bt_n == 6'd63 && others;                     // 64 beats done and someone else waits
wire       bt_beat  = bt_own && bt_req && !bt_yield && !bus_waitrequest;   // a blitter command accepted
wire       others   = cpu_read || cpu_write || dma_read || dma_write || dw_read || dw_write || dg_read;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        cpu_out <= 4'd0; own <= 3'd0; issued <= 1'b0; bt_out <= 4'd0; bt_n <= 6'd0;
        dma_readdatavalid <= 1'b0; dma_readdata <= 8'd0; dw_readdatavalid <= 1'b0; dw_readdata <= 16'd0;
        dg_readdatavalid <= 1'b0; dg_readdata <= 32'd0;
    end else begin
        dma_readdatavalid <= 1'b0; dw_readdatavalid <= 1'b0; dg_readdatavalid <= 1'b0;
        cpu_out <= cpu_out + ((own == 3'd0 && cpu_read && !bus_waitrequest) ? { 1'b0, cpu_burstcount } : 4'd0)
                           - ((own == 3'd0 && bus_readdatavalid) ? 4'd1 : 4'd0);
        bt_out <= bt_out + ((bt_beat && bt_read) ? { 1'b0, bt_burstcount } : 4'd0)
                         - ((bt_own && bus_readdatavalid) ? 4'd1 : 4'd0);
        if (own == 3'd0) begin
            if (cpu_idle && (dma_read || dma_write))   begin own <= 3'd1; issued <= 1'b0; end
            else if (cpu_idle && (dw_read || dw_write)) begin own <= 3'd2; issued <= 1'b0; end
            else if (cpu_idle && dg_read)               begin own <= 3'd3; issued <= 1'b0; end
            else if (cpu_idle && bt_req)                begin own <= 3'd4; bt_n <= 6'd0; end
        end else if (bt_own) begin
            // the blitter keeps the bus while it asks, up to 64 beats when someone else waits; it is given up
            // between commands, with no read data outstanding
            if (bt_beat) bt_n <= bt_n + 6'd1;
            if (bt_out == 4'd0 && !(bt_beat && bt_read) && (!bt_req || bt_yield))
                own <= 3'd0;
        end else begin
            if (!issued && !bus_waitrequest) begin
                if (d_write) own <= 3'd0;               // a write is done when accepted
                else issued <= 1'b1;
            end
            if (issued && bus_readdatavalid) begin
                if (own == 3'd1) begin dma_readdatavalid <= 1'b1; dma_readdata <= bus_readdata[blane * 8 +: 8]; end
                else if (own == 3'd2) begin dw_readdatavalid <= 1'b1; dw_readdata <= whalf ? bus_readdata[31:16] : bus_readdata[15:0]; end
                else begin dg_readdatavalid <= 1'b1; dg_readdata <= bus_readdata; end
                own <= 3'd0; issued <= 1'b0;
            end
        end
    end
end

wire cyc  = own != 3'd0 && !bt_own && !issued;  // the DMA request is on the bus
wire byte_own = own == 3'd1;
wire full_own = own == 3'd0 || bt_own;          // a full master (CPU, blitter) drives the bus directly

assign bus_address    = (own == 3'd0) ? cpu_address : bt_own ? bt_address :
                        byte_own ? { 8'd0, dma_address[23:2], 2'b00 } :
                        (own == 3'd2) ? { 8'd0, dw_address[23:2], 2'b00 } : { dg_address[31:2], 2'b00 };
assign bus_byteenable = (own == 3'd0) ? cpu_byteenable : bt_own ? bt_byteenable :
                        byte_own ? (4'b0001 << blane) : (own == 3'd2) ? (whalf ? 4'b1100 : 4'b0011) : 4'b1111;
assign bus_burstcount = (own == 3'd0) ? cpu_burstcount : bt_own ? bt_burstcount : 3'd1;
assign bus_read       = (own == 3'd0) ? cpu_read  : bt_own ? (bt_read  && !bt_yield) : (cyc && d_read);
assign bus_write      = (own == 3'd0) ? cpu_write : bt_own ? (bt_write && !bt_yield) : (cyc && d_write);
assign bus_writedata  = (own == 3'd0) ? cpu_writedata : bt_own ? bt_writedata :
                        byte_own ? { 4{ dma_writedata } } : { 2{ dw_writedata } };

assign cpu_waitrequest   = (own != 3'd0) ? 1'b1 : bus_waitrequest;
assign cpu_readdatavalid = (own == 3'd0) ? bus_readdatavalid : 1'b0;
// the blitter: waits unless it owns the bus (and is not giving it up this cycle)
assign bt_waitrequest    = !bt_own || bt_yield || bus_waitrequest;
assign bt_readdatavalid  = bt_own && bus_readdatavalid;
assign cpu_readdata      = bus_readdata;

// the DMA masters hold read / write until waitrequest is low: low only in the cycle the
// bus accepts their request
assign dma_waitrequest = !(cyc && byte_own && !bus_waitrequest);
assign dw_waitrequest  = !(cyc && own == 3'd2 && !bus_waitrequest);
assign dg_waitrequest  = !(cyc && own == 3'd3 && !bus_waitrequest);

endmodule
