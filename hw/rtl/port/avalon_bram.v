// Avalon-MM burst slave backed by block RAM (synthesizable).
//
// Matches what mem_map's DDR3 port expects: byte addresses, burstcount 1..4,
// one outstanding read burst at a time (waitrequest high while it streams).
// Read latency is 2 cycles from acceptance to the first beat.
// Addresses alias modulo the RAM size.
module avalon_bram #(
    parameter ADDR_BITS = 17,                   // 128 KB (max without BRAM cascades)
    // Per-byte-lane $readmemh images (8-bit words, full depth), or "".
    // tools/bin2hex32.py --lanes writes <out>_b0.hex .. <out>_b3.hex.
    parameter INIT_B0 = "",
    parameter INIT_B1 = "",
    parameter INIT_B2 = "",
    parameter INIT_B3 = ""
)(
    input               clk,
    input               rst_n,

    input       [31:0]  address,
    input       [3:0]   byteenable,
    input               read,
    input               write,
    input       [31:0]  writedata,
    input       [2:0]   burstcount,
    output              waitrequest,
    output reg          readdatavalid,
    output reg  [31:0]  readdata
);

localparam AW    = ADDR_BITS - 2;
localparam WORDS = 1 << AW;

// ---------------------------------------------------------------- control
reg          rd_busy;
reg [AW-1:0] rd_word;
reg [2:0]    rd_left;
reg          rd_issue_d;                        // a read was issued to the RAM last cycle

reg          wr_burst;
reg [AW-1:0] wr_word;
reg [2:0]    wr_left;

assign waitrequest = rd_busy;

wire [AW-1:0] a_word   = address[ADDR_BITS-1:2];
wire          wr_fire  = write && !rd_busy;
wire [AW-1:0] wr_addr  = wr_burst ? wr_word : a_word;

always @(posedge clk) begin
    if (!rst_n) begin
        rd_busy    <= 1'b0;
        rd_left    <= 3'd0;
        rd_issue_d <= 1'b0;
        wr_burst   <= 1'b0;
        wr_left    <= 3'd0;
    end else begin
        rd_issue_d <= rd_busy;

        if (read && !rd_busy) begin
            rd_busy <= 1'b1;
            rd_word <= a_word;
            rd_left <= (burstcount == 3'd0) ? 3'd1 : burstcount;
        end else if (rd_busy) begin
            rd_word <= rd_word + 1'b1;
            rd_left <= rd_left - 3'd1;
            if (rd_left == 3'd1) rd_busy <= 1'b0;
        end

        if (wr_fire) begin
            if (!wr_burst) begin
                if (burstcount > 3'd1) begin
                    wr_burst <= 1'b1;
                    wr_word  <= a_word + 1'b1;
                    wr_left  <= burstcount - 3'd1;
                end
            end else begin
                wr_word <= wr_word + 1'b1;
                wr_left <= wr_left - 3'd1;
                if (wr_left == 3'd1) wr_burst <= 1'b0;
            end
        end
    end
end

// ---------------------------------------------------------------- RAM: four 8-bit lanes
// Keep each lane <= 32K deep (ADDR_BITS <= 17). Deeper lanes make Vivado 2025.2
// cascade RAMB36 pairs and then drive the pair's ADDR[15] pins from different
// (replicated) nets, which fails DRC REQP-1962 at place_design on 7-series.
reg [31:0] q;
genvar g;
generate for (g = 0; g < 4; g = g + 1) begin : g_lane
    (* ram_style = "block" *) reg [7:0] lane [0:WORDS-1];
    if      (g == 0 && INIT_B0 != "") begin : i0 initial $readmemh(INIT_B0, lane); end
    else if (g == 1 && INIT_B1 != "") begin : i1 initial $readmemh(INIT_B1, lane); end
    else if (g == 2 && INIT_B2 != "") begin : i2 initial $readmemh(INIT_B2, lane); end
    else if (g == 3 && INIT_B3 != "") begin : i3 initial $readmemh(INIT_B3, lane); end

    always @(posedge clk) begin
        if (wr_fire && byteenable[g]) lane[wr_addr] <= writedata[g*8 +: 8];
        q[g*8 +: 8] <= lane[rd_word];
    end
end endgenerate

always @(posedge clk) begin
    readdatavalid <= rst_n && rd_issue_d;
    readdata      <= q;
end

endmodule
