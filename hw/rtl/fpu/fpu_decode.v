// x87 instruction classes, from the opcode alone (combinational). Used by the CPU's
// microcode (how many memory pieces to move, which way, before or after the FPU works)
// and by fpu.v.
//
// opcode = { ESC[2:0] (low 3 bits of D8..DF), ModR/M }; mem = ModR/M addresses memory.
// Memory operands move as pieces of a dword or a word, in address order: n pieces, and
// word_mask[k] = piece k is a word (16-bit operand, last 2 bytes of an m80, the 16-bit
// environment layout).
//   load   the pieces are read before the FPU executes (FLD, arithmetic with memory,
//          FLDCW, FLDENV, FRSTOR, ...)
//   store  the FPU produces the pieces, then they are written (FST, FIST, FNSTCW,
//          FNSTSW, FNSTENV, FNSAVE, ...)
//   ctrl   a control instruction: no check for pending exceptions first (FN* forms,
//          FLDCW, FLDENV, FRSTOR), and the instruction / data pointers are not updated
//   ax     FNSTSW AX
module fpu_decode (
    input       [10:0]  opcode,
    input               op16,                   // 16-bit operand size (environment layout)
    output reg  [4:0]   n,
    output reg  [26:0]  word_mask,
    output reg          load,
    output reg          store,
    output reg          ctrl,
    output reg          ax
);

wire [2:0] esc = opcode[10:8];
wire [1:0] md  = opcode[7:6];
wire [2:0] rg  = opcode[5:3];
wire [2:0] rm  = opcode[2:0];
wire       mem = md != 2'b11;

localparam [26:0] W1 = 27'd1, W_M80 = 27'b100, W_ENV16 = 27'b111_1111;

always @* begin
    n = 5'd0; word_mask = 27'd0; load = 1'b0; store = 1'b0; ctrl = 1'b0; ax = 1'b0;
    if (mem) case (esc)
    3'd0: begin n = 5'd1; load = 1'b1; end                          // m32real arithmetic
    3'd2: begin n = 5'd1; load = 1'b1; end                          // m32int arithmetic
    3'd4: begin n = 5'd2; load = 1'b1; end                          // m64real arithmetic
    3'd6: begin n = 5'd1; word_mask = W1; load = 1'b1; end          // m16int arithmetic
    3'd1: case (rg)
        3'd0: begin n = 5'd1; load = 1'b1; end                      // FLD m32
        3'd2, 3'd3: begin n = 5'd1; store = 1'b1; end               // FST(P) m32
        3'd4: begin n = 5'd7; load = 1'b1; ctrl = 1'b1;             // FLDENV
                    if (op16) word_mask = W_ENV16; end
        3'd5: begin n = 5'd1; word_mask = W1; load = 1'b1; ctrl = 1'b1; end   // FLDCW
        3'd6: begin n = 5'd7; store = 1'b1; ctrl = 1'b1;            // FNSTENV
                    if (op16) word_mask = W_ENV16; end
        3'd7: begin n = 5'd1; word_mask = W1; store = 1'b1; ctrl = 1'b1; end  // FNSTCW
        default: ;
        endcase
    3'd3: case (rg)
        3'd0: begin n = 5'd1; load = 1'b1; end                      // FILD m32
        3'd2, 3'd3: begin n = 5'd1; store = 1'b1; end               // FIST(P) m32
        3'd5: begin n = 5'd3; word_mask = W_M80; load = 1'b1; end   // FLD m80
        3'd7: begin n = 5'd3; word_mask = W_M80; store = 1'b1; end  // FSTP m80
        default: ;
        endcase
    3'd5: case (rg)
        3'd0: begin n = 5'd2; load = 1'b1; end                      // FLD m64
        3'd2, 3'd3: begin n = 5'd2; store = 1'b1; end               // FST(P) m64
        3'd4: begin n = 5'd27; load = 1'b1; ctrl = 1'b1;            // FRSTOR
                    if (op16) word_mask = W_ENV16; end
        3'd6: begin n = 5'd27; store = 1'b1; ctrl = 1'b1;           // FNSAVE
                    if (op16) word_mask = W_ENV16; end
        3'd7: begin n = 5'd1; word_mask = W1; store = 1'b1; ctrl = 1'b1; end  // FNSTSW m16
        default: ;
        endcase
    default: case (rg)                                              // ESC 7
        3'd0: begin n = 5'd1; word_mask = W1; load = 1'b1; end      // FILD m16
        3'd2, 3'd3: begin n = 5'd1; word_mask = W1; store = 1'b1; end // FIST(P) m16
        3'd4: begin n = 5'd3; word_mask = W_M80; load = 1'b1; end   // FBLD
        3'd5: begin n = 5'd2; load = 1'b1; end                      // FILD m64
        3'd6: begin n = 5'd3; word_mask = W_M80; store = 1'b1; end  // FBSTP
        3'd7: begin n = 5'd2; store = 1'b1; end                     // FISTP m64
        default: ;
        endcase
    endcase
    else begin
        // register forms that are control instructions
        if (esc == 3'd3 && rg == 3'd4 && (rm == 3'd2 || rm == 3'd3)) ctrl = 1'b1;    // FNCLEX, FNINIT
        if (esc == 3'd3 && rg == 3'd4 && (rm == 3'd0 || rm == 3'd1 || rm == 3'd4)) ctrl = 1'b1; // FENI, FDISI, FSETPM (no-ops)
        if (esc == 3'd7 && rg == 3'd4 && rm == 3'd0) begin ctrl = 1'b1; ax = 1'b1; end // FNSTSW AX
    end
end

endmodule
