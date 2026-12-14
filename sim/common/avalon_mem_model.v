// Behavioral Avalon-MM burst slave used as "SDRAM" in simulation.
//
// - Byte addressing; ADDR_BITS bits of the address select the word (aliasing above).
// - Burst reads: accepted when read && !waitrequest, then `burstcount` beats of
//   readdatavalid after READ_LATENCY cycles. waitrequest stays high while a read
//   burst is outstanding (one transaction at a time, like pc_bus expects).
// - Burst writes: address and burstcount sampled on the first beat; beats
//   increment by one word. Optional pseudo-random wait states (RANDOM_WAIT).
// - Optional $readmemh init: INIT_FILE loaded at word index INIT_WORD.
`timescale 1ns/1ps
module avalon_mem_model #(
    parameter ADDR_BITS    = 22,           // 4 MB
    parameter READ_LATENCY = 4,
    parameter RANDOM_WAIT  = 0,
    parameter INIT_FILE    = "",
    parameter INIT_WORD    = 0,
    parameter INIT_WORDS   = 16384         // 64 KB image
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

localparam WORDS = 1 << (ADDR_BITS - 2);
reg [31:0] mem [0:WORDS-1];

integer i;
initial begin
    for (i = 0; i < WORDS; i = i + 1) mem[i] = 32'h0;
    if (INIT_FILE != "") $readmemh(INIT_FILE, mem, INIT_WORD, INIT_WORD + INIT_WORDS - 1);
end

reg [15:0] lfsr;
always @(posedge clk) lfsr <= (rst_n == 1'b0) ? 16'hACE1 : { lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10] };
wire stall = (RANDOM_WAIT != 0) && lfsr[0] && lfsr[3];

// ---------------------------------------------------------------- read side
reg         rd_busy;
reg [ADDR_BITS-3:0] rd_word;
reg [2:0]   rd_left;
reg [7:0]   rd_delay;

// ---------------------------------------------------------------- write side
reg         wr_burst;
reg [ADDR_BITS-3:0] wr_word;
reg [2:0]   wr_left;

assign waitrequest = rd_busy || stall;

wire [ADDR_BITS-3:0] a_word = address[ADDR_BITS-1:2];
wire [ADDR_BITS-3:0] w_word = wr_burst ? wr_word : a_word;

always @(posedge clk) begin
    if (rst_n == 1'b0) begin
        rd_busy       <= 1'b0;
        rd_left       <= 3'd0;
        rd_delay      <= 8'd0;
        wr_burst      <= 1'b0;
        wr_left       <= 3'd0;
        readdatavalid <= 1'b0;
    end else begin
        readdatavalid <= 1'b0;

        // accept a new read
        if (read && !waitrequest) begin
            rd_busy  <= 1'b1;
            rd_word  <= a_word;
            rd_left  <= (burstcount == 3'd0) ? 3'd1 : burstcount;
            rd_delay <= READ_LATENCY;
        end

        // stream read beats
        if (rd_busy) begin
            if (rd_delay != 0) begin
                rd_delay <= rd_delay - 8'd1;
            end else begin
                readdatavalid <= 1'b1;
                readdata      <= mem[rd_word];
                rd_word       <= rd_word + 1'b1;
                rd_left       <= rd_left - 3'd1;
                if (rd_left == 3'd1) rd_busy <= 1'b0;
            end
        end

        // write beats
        if (write && !waitrequest) begin
            if (byteenable[0]) mem[w_word][7:0]   <= writedata[7:0];
            if (byteenable[1]) mem[w_word][15:8]  <= writedata[15:8];
            if (byteenable[2]) mem[w_word][23:16] <= writedata[23:16];
            if (byteenable[3]) mem[w_word][31:24] <= writedata[31:24];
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

endmodule
