// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_rf: FPU3N register file (docs/CORE3_FPU.md, "FPU3N control: as built"). 32 x 80 bits in LUT RAM, one write
// port, two asynchronous read ports (addresses from flip-flops in fpu3n_ctl's RD stage):
//   0-7   the stack's physical registers (renamed: fpu3n_ctl's rmap gives the slot of ST(i))
//   8-15  the microcode temporaries T0-T7
//   16    MS: a converted memory operand (integer / denormal real) for the next micro-op
// The tags of the stack slots (fpu.v's tag_of: 0 valid, 1 zero, 2 special) are kept in flip-flops beside it, written
// with the data, for the tag word (FNSTENV / FNSAVE). (85 MHz timing) The tag is computed on each of the two sources
// (t_w: the execution unit's result at W, t_m: a move at IS; they never write in the same cycle) beside fpu3n_ctl's
// table read, and the write selects a 2-bit tag: the 80-bit write-data mux is no longer in front of tag_of.
module fpu3n_rf (
    input               clk,
    input               we,
    input       [4:0]   wa,
    input       [79:0]  wd,
    input       [4:0]   ra,
    input       [4:0]   rb,
    output      [79:0]  qa,
    output      [79:0]  qb,
    input               tw_we,              // the result's write (= we with wa = tw_wa, wd = tw_d)
    input       [4:0]   tw_wa,
    input       [79:0]  tw_d,
    input               tm_we,              // the move's write (= we with wa = tm_wa, wd = tm_d), when not tw_we
    input       [4:0]   tm_wa,
    input       [79:0]  tm_d,
    output reg  [15:0]  tags                // { slot 7 .. slot 0 }, 2 bits each
);
(* ram_style = "distributed" *) reg [79:0] m [0:31];
integer i;
initial begin
    for (i = 0; i < 32; i = i + 1) m[i] = 80'd0;
    tags = 16'h5555;                        // (zero, as the contents)
end
function [1:0] tag_of(input [79:0] v);
    begin
        if (v[78:64] == 15'd0)            tag_of = (v[63:0] == 64'd0) ? 2'd1 : 2'd2;
        else if (v[78:64] == 15'h7FFF)    tag_of = 2'd2;
        else if (!v[63])                  tag_of = 2'd2;
        else                              tag_of = 2'd0;
    end
endfunction
wire [1:0] t_w = tag_of(tw_d), t_m = tag_of(tm_d);
always @(posedge clk) begin : tgw
    integer s;
    if (we) m[wa] <= wd;
    for (s = 0; s < 8; s = s + 1)
        if (tw_we && tw_wa == s)      tags[s*2 +: 2] <= t_w;
        else if (tm_we && tm_wa == s) tags[s*2 +: 2] <= t_m;
end
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) the tags written the old way, from the write port's data
reg [15:0] tags_o = 16'h5555;
integer t85_n = 0;
always @(posedge clk) if (we && wa[4:3] == 2'b00) tags_o[wa[2:0]*2 +: 2] <= tag_of(wd);
always @(negedge clk) if (tags !== tags_o && t85_n < 20) begin
    t85_n = t85_n + 1;
    $display("[t85] ERROR fpu3n_rf tags %h, old %h at %0t", tags, tags_o, $time);
end
// synthesis translate_on
`endif
assign qa = m[ra];
assign qb = m[rb];
endmodule
