// PCI link test (docs/LINK_TEST.md): the pattern source and checker, the same on both chips. Plain Verilog.
//
// Every lane carries PRBS-15 (x[n] = x[n-15] ^ x[n-14]), each from its own seed. The checker predicts each bit from the
// 15 bits the lane received before it, so it needs no alignment. One wrong bit counts up to three times. A lane stuck
// low would satisfy the recurrence, so 15 zeros in a row (never in PRBS-15) is an error too.

module lt_tx #(parameter N = 18)(
    input               clk,
    input               same,                   // every lane sends lane 0's bits: all outputs switch together
    input               wire_mode,              // send wire_word, static (the wiring check)
    input      [N-1:0]  wire_word,
    output reg [N-1:0]  q
);
wire [N-1:0] b;
genvar i;
generate for (i = 0; i < N; i = i + 1) begin : lane
    localparam [14:0] SEED = 15'd1 + i * 15'd1613;
    reg  [14:0] l = 15'd0;
    assign b[i] = l[14] ^ l[13];
    always @(posedge clk) l <= (l == 15'd0) ? SEED : { l[13:0], b[i] };     // no reset needed: 0 -> the seed
end endgenerate
always @(posedge clk) q <= wire_mode ? wire_word : same ? { N{ b[0] } } : b;
endmodule


module lt_rx #(parameter N = 18)(
    input               clk,
    input      [N-1:0]  d,                      // from the pins
    input               run,                    // any clock: rising = clear and count, falling = freeze
    output     [N-1:0]  raw,                    // the last word received
    output reg [N-1:0]  lanes = 0,              // lanes that had an error (sticky)
    output reg [31:0]   err   = 0,              // words with an error in any lane (saturates)
    output reg [31:0]   words = 0               // words checked (saturates)
);
(* IOB = "TRUE" *) reg [N-1:0] d0 = 0;
always @(posedge clk) d0 <= d;
assign raw = d0;

(* ASYNC_REG = "TRUE" *) reg [2:0] run_s = 0;
reg  [4:0] warm = 0;                            // 31: the lanes' histories are full
wire       go   = run_s[2] && warm == 5'd31;
reg        go1  = 0, go2 = 0, any = 0;
reg  [N-1:0] bad = 0;

genvar i;
generate for (i = 0; i < N; i = i + 1) begin : lane
    reg [14:0] h = 0;
    always @(posedge clk) begin
        h      <= { h[13:0], d0[i] };
        bad[i] <= (d0[i] != (h[14] ^ h[13])) || h == 15'd0;
    end
end endgenerate

always @(posedge clk) begin
    run_s <= { run_s[1:0], run };
    warm  <= !run_s[2] ? 5'd0 : (warm != 5'd31) ? warm + 5'd1 : warm;
    go1   <= go;
    go2   <= go1;
    any   <= |bad;
    if (run_s[1] && !run_s[2]) begin
        lanes <= 0; err <= 0; words <= 0;
    end else begin
        if (go1) lanes <= lanes | bad;
        if (go2) begin
            if (~&words)      words <= words + 32'd1;
            if (any && ~&err) err   <= err + 32'd1;
        end
    end
end
endmodule
