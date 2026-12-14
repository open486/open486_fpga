// Behavioural model of the Xilinx MIG 7-series native app interface
// (16-bit DDR3, BL8, 4:1: one 128-bit app word per command), for simulation only.
//
//  - init_calib_complete rises CALIB_CYCLES after ui_rst drops.
//  - app_rdy / app_wdf_rdy drop pseudo-randomly when STALLS != 0.
//  - Write data may be offered before, with, or after its command (as the MIG allows);
//    data is matched to write commands in order.
//  - Reads complete in order, READ_LATENCY ui_clk cycles after acceptance.
//  - Storage: 2**LINE_BITS lines of 16 bytes (default 2**23 = 128 MB). Unwritten = 0.
module mig_app_model #(
    parameter APP_ADDR_WIDTH = 28,
    parameter LINE_BITS      = 23,
    parameter CALIB_CYCLES   = 200,
    parameter READ_LATENCY   = 22,
    parameter STALLS         = 1
)(
    input                       ui_clk,
    input                       ui_rst,
    output reg                  init_calib_complete,

    input  [APP_ADDR_WIDTH-1:0] app_addr,
    input  [2:0]                app_cmd,
    input                       app_en,
    output                      app_rdy,
    input  [127:0]              app_wdf_data,
    input  [15:0]               app_wdf_mask,
    input                       app_wdf_wren,
    input                       app_wdf_end,
    output                      app_wdf_rdy,
    output reg [127:0]          app_rd_data,
    output reg                  app_rd_data_end,
    output reg                  app_rd_data_valid
);

reg [127:0] mem [0:(1 << LINE_BITS) - 1];
integer i;
initial for (i = 0; i < (1 << LINE_BITS); i = i + 1) mem[i] = 128'd0;

// ---------------------------------------------------------------- calibration
integer calib_cnt = 0;
always @(posedge ui_clk) begin
    if (ui_rst) begin
        calib_cnt           <= 0;
        init_calib_complete <= 1'b0;
    end else if (calib_cnt < CALIB_CYCLES) begin
        calib_cnt <= calib_cnt + 1;
    end else begin
        init_calib_complete <= 1'b1;
    end
end

// ---------------------------------------------------------------- ready stalls
reg [15:0] lfsr = 16'hACE1;
always @(posedge ui_clk) lfsr <= { lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10] };

localparam QD = 64;
// write-data queue
reg [127:0] wq_data [0:QD-1];
reg [15:0]  wq_mask [0:QD-1];
integer     wq_wr = 0, wq_rd = 0;
// write-command queue (line numbers awaiting their data)
reg [LINE_BITS-1:0] wc_line [0:QD-1];
integer     wc_wr = 0, wc_rd = 0;
// read return queue
reg [LINE_BITS-1:0] rq_line [0:QD-1];
integer     rq_due  [0:QD-1];
integer     rq_wr = 0, rq_rd = 0;
integer     now = 0;

wire stall_cmd  = STALLS && (lfsr[2:0] == 3'd0);
wire stall_data = STALLS && (lfsr[6:4] == 3'd5);

// (gate) +mig_stall=P: also drop both readies in about P% of cycles - a slow DDR (the board's writes take far longer
// than this model's; the store queue backs up behind a full write buffer, which the sim did not show otherwise)
integer     xs_pct = 0;
reg  [31:0] xs_s = 32'h1234_5678;
reg         xs = 1'b0;
initial if (!$value$plusargs("mig_stall=%d", xs_pct)) xs_pct = 0;
always @(posedge ui_clk) begin
    xs_s = xs_s ^ (xs_s << 13); xs_s = xs_s ^ (xs_s >> 17); xs_s = xs_s ^ (xs_s << 5);
    xs <= ({ 24'd0, xs_s[15:8] } * 100) < (xs_pct * 256);
end
assign app_rdy     = init_calib_complete && !stall_cmd  && !xs && (wc_wr - wc_rd < QD - 2) && (rq_wr - rq_rd < QD - 2);
assign app_wdf_rdy = init_calib_complete && !stall_data && !xs && (wq_wr - wq_rd < QD - 2);

wire [LINE_BITS-1:0] a_line = app_addr[LINE_BITS+2:3];

reg [127:0] old, upd;
integer b;

always @(posedge ui_clk) begin
    now = now + 1;
    app_rd_data_valid <= 1'b0;
    app_rd_data_end   <= 1'b0;

    if (!ui_rst) begin
        if (app_en && app_rdy) begin
            if (app_addr[2:0] != 3'd0)
                $display("[mig] ERROR: app_addr 0x%h not aligned to a BL8 burst", app_addr);
            if (app_cmd == 3'b000) begin
                wc_line[wc_wr % QD] = a_line;
                wc_wr = wc_wr + 1;
            end else if (app_cmd == 3'b001) begin
                if (wc_rd < wc_wr)
                    $display("[mig] WARNING: read accepted while an earlier write still waits for data");
                rq_line[rq_wr % QD] = a_line;
                rq_due [rq_wr % QD] = now + READ_LATENCY;
                rq_wr = rq_wr + 1;
            end else begin
                $display("[mig] ERROR: unsupported app_cmd %b", app_cmd);
            end
        end
        if (app_wdf_wren && app_wdf_rdy) begin
            if (!app_wdf_end) $display("[mig] ERROR: app_wdf_end low (4:1 BL8 needs it on every word)");
            wq_data[wq_wr % QD] = app_wdf_data;
            wq_mask[wq_wr % QD] = app_wdf_mask;
            wq_wr = wq_wr + 1;
        end
        // retire writes once both the command and its data are present
        while (wc_rd < wc_wr && wq_rd < wq_wr) begin
            old = mem[wc_line[wc_rd % QD]];
            upd = wq_data[wq_rd % QD];
            for (b = 0; b < 16; b = b + 1)
                if (wq_mask[wq_rd % QD][b]) upd[b*8 +: 8] = old[b*8 +: 8];
            mem[wc_line[wc_rd % QD]] = upd;
            wc_rd = wc_rd + 1;
            wq_rd = wq_rd + 1;
        end
        // return one read per cycle, in order. Reads are ordered after all earlier
        // writes because writes retire as soon as their data is present; a read issued
        // while an earlier write still lacks data would be a bridge bug - flag it.
        if (rq_rd < rq_wr && rq_due[rq_rd % QD] <= now) begin
            app_rd_data       <= mem[rq_line[rq_rd % QD]];
            app_rd_data_valid <= 1'b1;
            app_rd_data_end   <= 1'b1;
            rq_rd = rq_rd + 1;
        end
    end
end

endmodule
