// Dual-clock FIFO (gray-coded pointers, 2-flop synchronizers), first-word fall-through.
//
// rd_data shows the head entry whenever !empty; rd_en pops it.
// The storage is read asynchronously (LUT RAM). An entry is written at least two
// read-clock edges before its pointer update can be seen there, so the read side
// never samples a word that is still changing.
//
// Each side has its own reset. Hold both in reset together (see ddr3_bridge).
//
// BRAM = 1: the storage is block RAM (read on the read clock) with a one-word output register in front, so
// rd_data / empty behave the same (first word falls through, one clock later than with LUT RAM); for wide FIFOs
// this saves the LUT RAM and its read multiplexers.
module async_fifo #(
    parameter WIDTH = 32,
    parameter ABITS = 3,                        // depth = 2**ABITS
    parameter BRAM  = 0
)(
    input                   wr_clk,
    input                   wr_rst,             // active high, synchronous to wr_clk
    input                   wr_en,
    input       [WIDTH-1:0] wr_data,
    output reg              full,
    output reg  [ABITS:0]   wr_count,           // entries in use as seen by the writer (may lag the reader)

    input                   rd_clk,
    input                   rd_rst,             // active high, synchronous to rd_clk
    input                   rd_en,
    output      [WIDTH-1:0] rd_data,
    output                  empty,
    output reg  [ABITS:0]   rd_count            // entries the reader may pop (LUT RAM only; registered with empty:
                                                // rd_count == 0 exactly when empty; may lag the writer)
);

localparam DEPTH = 1 << ABITS;


function [ABITS:0] bin2gray(input [ABITS:0] b); bin2gray = b ^ (b >> 1); endfunction
function [ABITS:0] gray2bin(input [ABITS:0] g);
    integer i;
    begin
        gray2bin[ABITS] = g[ABITS];
        for (i = ABITS - 1; i >= 0; i = i - 1) gray2bin[i] = gray2bin[i + 1] ^ g[i];
    end
endfunction

// ---------------------------------------------------------------- write side
reg [ABITS:0] wbin, wgray;
(* ASYNC_REG = "TRUE" *) reg [ABITS:0] rgray_w1, rgray_w2;

wire [ABITS:0] wbin_next  = wbin + { {ABITS{1'b0}}, wr_en && !full };
wire [ABITS:0] wgray_next = bin2gray(wbin_next);

always @(posedge wr_clk) begin
    if (wr_rst) begin
        wbin     <= 0;
        wgray    <= 0;
        rgray_w1 <= 0;
        rgray_w2 <= 0;
        full     <= 1'b0;
        wr_count <= 0;
    end else begin
        wr_count <= wbin_next - gray2bin(rgray_w2);
        wbin     <= wbin_next;
        wgray    <= wgray_next;
        rgray_w1 <= rgray;
        rgray_w2 <= rgray_w1;
        // full: next write pointer equals the read pointer with the top two bits inverted
        full     <= (wgray_next == { ~rgray_w2[ABITS:ABITS-1], rgray_w2[ABITS-2:0] });
    end
end

// ---------------------------------------------------------------- read side
reg [ABITS:0] rbin, rgray;
(* ASYNC_REG = "TRUE" *) reg [ABITS:0] wgray_r1, wgray_r2;
reg           ie;                               // the storage is empty (as the read side sees it)
wire          qv;                               // BRAM: the output register holds the head word
wire          pop = (BRAM != 0) ? (!ie && (!qv || rd_en)) : (rd_en && !ie);

wire [ABITS:0] rbin_next  = rbin + { {ABITS{1'b0}}, pop };
wire [ABITS:0] rgray_next = bin2gray(rbin_next);

generate if (BRAM != 0) begin : g_bram
    (* ram_style = "block" *) reg [WIDTH-1:0] bm [0:DEPTH-1];
    reg [WIDTH-1:0] q;
    reg             qr;
    always @(posedge wr_clk) if (wr_en && !full) bm[wbin[ABITS-1:0]] <= wr_data;
    always @(posedge rd_clk) begin
        if (pop) q <= bm[rbin[ABITS-1:0]];
        if (rd_rst) qr <= 1'b0;
        else if (pop) qr <= 1'b1;
        else if (rd_en) qr <= 1'b0;
    end
    assign qv      = qr;
    assign rd_data = q;
    assign empty   = !qr;
end else begin : g_lut
    (* ram_style = "distributed" *) reg [WIDTH-1:0] mem [0:DEPTH-1];
    always @(posedge wr_clk) if (wr_en && !full) mem[wbin[ABITS-1:0]] <= wr_data;
    assign qv      = 1'b0;
    assign rd_data = mem[rbin[ABITS-1:0]];
    assign empty   = ie;
end endgenerate

always @(posedge rd_clk) begin
    if (rd_rst) begin
        rbin     <= 0;
        rgray    <= 0;
        wgray_r1 <= 0;
        wgray_r2 <= 0;
        ie       <= 1'b1;
        rd_count <= 0;
    end else begin
        rbin     <= rbin_next;
        rgray    <= rgray_next;
        wgray_r1 <= wgray;
        wgray_r2 <= wgray_r1;
`ifdef MEMLAT_FASTX
        ie       <= (rgray_next == wgray);      // (memlat what-if, simulation only: no synchronizer - a crossing
                                                //  between related clocks; not a design)
`else
        ie       <= (rgray_next == wgray_r2);
`endif
        rd_count <= gray2bin(wgray_r2) - rbin_next;
    end
end

endmodule

// One-clock FIFO with async_fifo's ports that ddr3_bridge uses (DDR1CLK: the CPU runs on the DDR3 controller's clock):
// first word falls through, LUT RAM; a word pushed in one clock can be popped in the next (async_fifo: 3 clocks later).
// One reset for both sides; full is up during it, so nothing is pushed and lost. full may fall one clock late.
module sync_fifo #(
    parameter WIDTH = 32,
    parameter ABITS = 3                         // depth = 2**ABITS
)(
    input                   clk,
    input                   rst,                // active high, synchronous
    input                   wr_en,
    input       [WIDTH-1:0] wr_data,
    output reg              full,
    input                   rd_en,
    output      [WIDTH-1:0] rd_data,
    output reg              empty
);
localparam [ABITS:0] DEPTH = 1 << ABITS;
(* ram_style = "distributed" *) reg [WIDTH-1:0] mem [0:(1 << ABITS) - 1];
reg  [ABITS:0] w, r, r1;                        // r1 = r + 1
wire           we = wr_en && !full;
wire           re = rd_en && !empty;
wire [ABITS:0] n  = w - r;                      // (wr_en / rd_en come late: they only pick between compares of registers)
assign rd_data = mem[r[ABITS-1:0]];
always @(posedge clk) if (we) mem[w[ABITS-1:0]] <= wr_data;
always @(posedge clk) begin
    if (rst) begin
        w <= 0; r <= 0; r1 <= 1; full <= 1'b1; empty <= 1'b1;
    end else begin
        if (we) w <= w + 1'b1;
        if (re) begin r <= r1; r1 <= r1 + 1'b1; end
        empty <= !we && (re ? w == r1 : w == r);
        full  <= we ? n >= DEPTH - 1'b1 : n == DEPTH;
    end
end
// synthesis translate_off
always @(posedge clk) if (!rst) begin
    if (wr_en === 1'b1 && full && WIDTH == 128) $display("[sync_fifo] ERROR %m %0t: response FIFO overflow", $time);
    if (n > DEPTH) $display("[sync_fifo] ERROR %m %0t: %0d entries", $time, n);
end
// synthesis translate_on
endmodule
