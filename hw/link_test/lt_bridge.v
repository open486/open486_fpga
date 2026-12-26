// PCI link test, the expansion board's side (MachXO2 TQFP-144; docs/LINK_TEST.md).
//
// Runs on the clock the Arty forwards. Checks the 18 lanes from the Arty, sends 10 lanes back with a forwarded clock,
// and reports over a slow 4-wire port. No vendor primitives, no PLL: a fixed clock-to-data offset does not matter, the
// Arty sweeps the phase of both directions.
//
// Sideband frame: sb_en high for 128 sb_clk periods, MSB first both ways, data changes after sb_clk falls and is taken
// when it rises. Out (as of the start of the frame): B486h, version, lanes in error, last raw word, state, error words, words.
// In (the last 16 bits): 101b, up word (10), wire mode, same, run.
module lt_bridge (
    input               arty_on,                // the Arty's 3.3 V: without it no output drives (shield pins of an
                                                // unpowered Arty allow 0.55 V at most)
    input               dn_clk,
    input      [17:0]   dn,                     // { ctl[1:0], d[15:0] }
    output              up_clk,
    output     [9:0]    up,                     // { ctl[1:0], d[7:0] }
    input               sb_clk, sb_en, sb_mosi,
    output              sb_miso
);
wire clk = dn_clk;
reg [127:0] sh = 0;                             // the sideband answer

reg        run = 0, same = 0, wire_mode = 0;
reg  [9:0] up_word = 0;

wire [9:0] up_q;
lt_tx #(.N(10)) tx (.clk(clk), .same(same), .wire_mode(wire_mode), .wire_word(up_word), .q(up_q));
assign up      = arty_on ? up_q : 10'bz;
assign up_clk  = arty_on ? ~clk : 1'bz;         // rises in the middle of the bit
assign sb_miso = arty_on ? sh[127] : 1'bz;

wire [17:0] raw, lanes;
wire [31:0] err, words;
lt_rx #(.N(18)) rx (.clk(clk), .d(dn), .run(run), .raw(raw), .lanes(lanes), .err(err), .words(words));

reg [2:0]   c_s = 0, e_s = 0;
reg [1:0]   d_s = 0;
reg [15:0]  in  = 0;
wire rise = c_s[1] && !c_s[2], fall = !c_s[1] && c_s[2];
always @(posedge clk) begin
    c_s <= { c_s[1:0], sb_clk };
    e_s <= { e_s[1:0], sb_en };
    d_s <= { d_s[0], sb_mosi };
    if (e_s[1] && !e_s[2])
        sh <= { 16'hB486, 8'd1, lanes, raw, 1'b0, same, wire_mode, run, err, words };
    else if (e_s[2] && fall) sh <= { sh[126:0], 1'b0 };
    if (e_s[2] && rise) in <= { in[14:0], d_s[1] };
    if (!e_s[1] && e_s[2] && in[15:13] == 3'b101) { up_word, wire_mode, same, run } <= in[12:0];
end
endmodule
