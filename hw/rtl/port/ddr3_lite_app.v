// ddr3_lite_app: the Xilinx MIG's app interface (the part ddr3_bridge uses) on LiteDRAM's native user port
// (third_party/litedram: litedram_core) - the DDR3_LITE build.
//
// MIG side (as the bridge drives it): a command (app_en / app_cmd / app_addr, taken in a cycle with app_rdy) and,
// for a write, its data (app_wdf_wren / data / mask, taken with app_wdf_rdy) - the data may come before, with or after
// its command; read data comes back in order (app_rd_data_valid). Like the MIG, a command not taken yet may change
// (the bridge lets a scanout read go first): commands and write data are taken into one-entry buffers here.
// app_addr counts 16-bit words (one 16-byte line per command, the low 3 bits 0); app_wdf_mask: 1 = byte not written.
//
// Native side: cmd (valid / ready, we, addr in 16-byte lines), a write's data after its command (wdata valid / ready,
// we = byte enables), read data in order (rdata valid; ready always). One write's data phase at a time: a new command
// waits until the last write's data has gone.
module ddr3_lite_app #(
    parameter APP_ADDR_WIDTH = 28,
    parameter NATIVE_ADDR_WIDTH = 24
)(
    input                           clk,
    input                           rst,            // (active high, synchronous to clk)
    // MIG app interface
    input  [APP_ADDR_WIDTH-1:0]     app_addr,
    input  [2:0]                    app_cmd,        // 0 write, 1 read
    input                           app_en,
    output                          app_rdy,
    input  [127:0]                  app_wdf_data,
    input  [15:0]                   app_wdf_mask,
    input                           app_wdf_wren,
    output                          app_wdf_rdy,
    output [127:0]                  app_rd_data,
    output                          app_rd_data_valid,
    // LiteDRAM native port
    output                          cmd_valid,
    input                           cmd_ready,
    output                          cmd_we,
    output [NATIVE_ADDR_WIDTH-1:0]  cmd_addr,
    output                          wdata_valid,
    input                           wdata_ready,
    output [127:0]                  wdata_data,
    output [15:0]                   wdata_we,
    input                           rdata_valid,
    output                          rdata_ready,
    input  [127:0]                  rdata_data
);

reg                      c_v, c_rd;                 // the command buffer
reg [APP_ADDR_WIDTH-1:0] c_addr;
reg                      wd_v;                      // the write-data buffer
reg [127:0]              wd_data;
reg [15:0]               wd_mask;
reg                      w_out;                     // a write's command has gone, its data not yet

wire c_wr_ready = c_v && ~c_rd && wd_v;
wire c_none     = c_wr_ready && wd_mask == 16'hFFFF;            // (no byte written: done without the DRAM)
assign cmd_valid = c_v && ~w_out && (c_rd || (c_wr_ready && ~c_none));
assign cmd_we    = ~c_rd;
// Bank mapping: LiteDRAM takes the bank from line bits 9:7 (ROW_BANK_COL). Buffers a multiple of 16 KB apart (a copy
// 1 MB from its source) then share every bank and each access closes the other's row; the bank here is
// 9:7 ^ 12:10 ^ 18:16 (a permutation of the lines: same row, column and line count; memlat study and LITE_SIM on the
// board's clocks: memcpy -8.5 %, copy to A0000 -2 %, nothing else changed). NO_BANKXOR: the plain mapping.
wire [NATIVE_ADDR_WIDTH-1:0] c_line = c_addr[NATIVE_ADDR_WIDTH + 2:3];
`ifdef NO_BANKXOR
assign cmd_addr  = c_line;
`else
assign cmd_addr  = { c_line[NATIVE_ADDR_WIDTH-1:10], c_line[9:7] ^ c_line[12:10] ^ c_line[18:16], c_line[6:0] };
`endif
wire   c_done    = (cmd_valid && cmd_ready) || (c_none && ~w_out);

assign wdata_valid = w_out;
assign wdata_data  = wd_data;
assign wdata_we    = ~wd_mask;
wire   wd_done     = w_out && wdata_ready;

assign app_rdy     = ~c_v || c_done;
assign app_wdf_rdy = ~wd_v || wd_done || (c_none && ~w_out);

assign rdata_ready       = 1'b1;
assign app_rd_data       = rdata_data;
assign app_rd_data_valid = rdata_valid;

always @(posedge clk) begin
    if (rst) begin c_v <= 1'b0; wd_v <= 1'b0; w_out <= 1'b0; end
    else begin
        if (app_en && app_rdy) begin c_v <= 1'b1; c_rd <= app_cmd == 3'b001; c_addr <= app_addr; end
        else if (c_done) c_v <= 1'b0;
        if (cmd_valid && cmd_ready && ~c_rd) w_out <= 1'b1;
        else if (wd_done) w_out <= 1'b0;
        if (app_wdf_wren && app_wdf_rdy) begin wd_v <= 1'b1; wd_data <= app_wdf_data; wd_mask <= app_wdf_mask; end
        else if (wd_done || (c_none && ~w_out)) wd_v <= 1'b0;
    end
end

endmodule
