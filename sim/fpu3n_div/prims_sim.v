// Behavioural Xilinx 7-series primitives (CARRY4, LUT6_2) for simulating fpu3n_div's synthesis branch (-DSYNTHESIS).
module CARRY4 (output [3:0] CO, output [3:0] O, input CI, input CYINIT, input [3:0] DI, input [3:0] S);
wire [4:0] c;
assign c[0] = CI | CYINIT;
genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : b
    assign c[i+1] = S[i] ? c[i] : DI[i];
    assign O[i] = S[i] ^ c[i];
    assign CO[i] = c[i+1];
end endgenerate
endmodule

// Behavioural LUT6_2 (O6 = INIT[I5..I0], O5 = INIT[{0, I4..I0}]).
module LUT6_2 #(parameter [63:0] INIT = 64'd0) (output O6, output O5, input I0, I1, I2, I3, I4, I5);
assign O6 = INIT[{ I5, I4, I3, I2, I1, I0 }];
assign O5 = INIT[{ 1'b0, I4, I3, I2, I1, I0 }];
endmodule
