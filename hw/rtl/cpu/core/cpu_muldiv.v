// cpu_muldiv: multiply / divide unit of our core (multi-cycle).
//
// start with op / sz / operands; `done` pulses when the result is ready (multiply: 2 cycles,
// divide: width / 2 + 2 cycles - 32-bit 18, was 2 x width + 2), or `de` (divide error: divisor 0 or quotient overflow) instead.
//   op 0 MUL   : { hi, lo } = a * b unsigned          (sz 8: AX = AL * b; 16: DX:AX; 32: EDX:EAX)
//   op 1 IMUL  : signed, same widths; CF = OF = the result does not fit in the low half
//   op 2 DIV   : unsigned { ahi, a } / b -> quotient lo, remainder hi  (8: AX / b -> AL, AH)
//   op 3 IDIV  : signed, quotient truncated toward zero, remainder has the dividend's sign
// For MUL / IMUL `hi` is the high half and `lo` the low half, both right-aligned to the
// size (8-bit: lo = AL, hi = AH); CF = OF as the architecture defines, the other
// arithmetic flags are undefined (left 0).
module cpu_muldiv(
    input               clk,
    input               rst_n,
    input               start,
    input       [1:0]   op,
    input       [1:0]   sz,         // 0 = 8, 1 = 16, 2 = 32 bits
    input       [31:0]  a,          // multiplicand / dividend low half (8-bit DIV: AX here, ahi unused)
    input       [31:0]  ahi,        // dividend high half (16: DX, 32: EDX)
    input       [31:0]  b,          // multiplier / divisor
    output reg          busy,
    output reg          done,
    output reg          de,
    output reg  [31:0]  lo,
    output reg  [31:0]  hi,
    output reg          cf_of
);

wire [5:0]  w   = sz == 2'd0 ? 6'd8 : sz == 2'd1 ? 6'd16 : 6'd32;
wire [31:0] msk = sz == 2'd0 ? 32'hFF : sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF;

function [31:0] sext(input [31:0] v, input [1:0] s);
    sext = s == 2'd0 ? { {24{v[7]}}, v[7:0] } : s == 2'd1 ? { {16{v[15]}}, v[15:0] } : v;
endfunction

//------------------------------------------------------------------------------ multiply
reg  [1:0]  r_op, r_sz;
reg  [31:0] r_a, r_b;
// one 33 x 33 signed multiplier for both (DSP slices): IMUL extends the operands' sign,
// MUL a 0 - the low 64 bits of the product are the result either way
wire               msg  = r_op == 2'd1;
wire signed [32:0] m_a  = { msg & r_a[31], r_a };
wire signed [32:0] m_b  = { msg & r_b[31], r_b };
wire signed [65:0] mprod = m_a * m_b;
wire        [63:0] smul = mprod[63:0];
wire        [63:0] umul = mprod[63:0];

//------------------------------------------------------------------------------ divide
// restoring division of magnitudes, one quotient bit per cycle shifted in at bit 0. (6 Dec 2026) w steps, not 2w:
// the quotient must fit in w bits (else #DE), so the first w steps of the 2w-bit division only shift the dividend's
// high half into the remainder. rem starts as that high half, quo as the low half left-aligned; a high half not
// below the divisor means a quotient of 2^w or more (#DE: ov, compared in the first step from registers). The signed
// limits are still checked at the end (q_over). 32-bit DIV: 73 -> ~41 cycles in core 2. Then (same day) two
// quotient bits a cycle: two restoring steps in a row (w is always even): ~25 cycles.
reg  [63:0] quo;
reg  [32:0] rem;
reg  [31:0] dvs;
reg  [6:0]  steps;
reg         q_neg, r_neg, ov, ov_chk;
reg  [1:0]  state;
localparam [1:0] S_IDLE = 2'd0, S_MUL = 2'd1, S_DIV = 2'd2, S_END = 2'd3;

wire [63:0] dividend_u   = sz == 2'd0 ? { 48'd0, a[15:0] } : sz == 2'd1 ? { 32'd0, ahi[15:0], a[15:0] } : { ahi, a };
wire        dividend_neg = sz == 2'd0 ? a[15] : sz == 2'd1 ? ahi[15] : ahi[31];
wire [63:0] dividend_s   = sz == 2'd0 ? { {48{a[15]}}, a[15:0] } : sz == 2'd1 ? { {32{ahi[15]}}, ahi[15:0], a[15:0] } : { ahi, a };
wire        sdiv         = op == 2'd3;
wire [63:0] dividend_mag = sdiv ? (dividend_neg ? 64'd0 - dividend_s : dividend_s) : dividend_u;
wire [31:0] divisor_s    = sext(b, sz);
wire        divisor_neg  = sdiv && divisor_s[31];
wire [31:0] divisor_mag  = divisor_neg ? 32'd0 - divisor_s : (sdiv ? divisor_s : b & msk);
wire [31:0] hi_mag       = sz == 2'd0 ? { 24'd0, dividend_mag[15:8] } : sz == 2'd1 ? { 16'd0, dividend_mag[31:16] } : dividend_mag[63:32];
wire [63:0] lo_al        = sz == 2'd0 ? { dividend_mag[7:0], 56'd0 } : sz == 2'd1 ? { dividend_mag[15:0], 48'd0 } : { dividend_mag[31:0], 32'd0 };

wire [32:0] rem_sh = { rem[31:0], quo[63] };
wire        ge     = rem_sh >= { 1'b0, dvs };
wire [32:0] rem_n1 = ge ? rem_sh - { 1'b0, dvs } : rem_sh;
wire [32:0] rem_s2 = { rem_n1[31:0], quo[62] };
wire        ge2    = rem_s2 >= { 1'b0, dvs };
wire [32:0] rem_nx = ge2 ? rem_s2 - { 1'b0, dvs } : rem_s2;

wire [63:0] q_mag  = quo;                              // after w steps: the quotient (w bits; the bits above are 0)
wire [31:0] r_mag  = rem[31:0];
wire [63:0] q_lim  = r_sz == 2'd0 ? 64'hFF : r_sz == 2'd1 ? 64'hFFFF : 64'hFFFFFFFF;
wire [63:0] q_slim = r_sz == 2'd0 ? 64'h80 : r_sz == 2'd1 ? 64'h8000 : 64'h80000000;   // |max| negative
wire        q_over = r_op == 2'd3 ? (q_neg ? q_mag > q_slim : q_mag > q_slim - 64'd1) : q_mag > q_lim;
wire [31:0] r_msk  = r_sz == 2'd0 ? 32'hFF : r_sz == 2'd1 ? 32'hFFFF : 32'hFFFFFFFF;

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        state <= S_IDLE; busy <= 1'b0; done <= 1'b0; de <= 1'b0; lo <= 32'd0; hi <= 32'd0; cf_of <= 1'b0;
        r_op <= 2'd0; r_sz <= 2'd0; r_a <= 32'd0; r_b <= 32'd0; quo <= 64'd0; rem <= 33'd0; dvs <= 32'd0;
        steps <= 7'd0; q_neg <= 1'b0; r_neg <= 1'b0; ov <= 1'b0; ov_chk <= 1'b0;
    end
    else begin
        done <= 1'b0; de <= 1'b0;
        case(state)
        S_IDLE: if(start) begin
            r_op <= op; r_sz <= sz;
            if(op[1] == 1'b0) begin
                r_a <= op == 2'd1 ? sext(a, sz) : (a & msk);
                r_b <= op == 2'd1 ? sext(b, sz) : (b & msk);
                busy <= 1'b1; state <= S_MUL;
            end
            else if((b & msk) == 32'd0) de <= 1'b1;        // divide by zero
            else begin
                quo <= lo_al; rem <= { 1'b0, hi_mag }; dvs <= divisor_mag; ov <= 1'b0; ov_chk <= 1'b1;
                steps <= { 1'b0, w }; q_neg <= sdiv && (dividend_neg ^ divisor_neg); r_neg <= sdiv && dividend_neg;
                busy <= 1'b1; state <= S_DIV;
            end
        end
        S_MUL: begin
            if(r_op == 2'd0) case(r_sz)
                2'd0: begin lo <= { 24'd0, umul[7:0] };  hi <= { 24'd0, umul[15:8] };  cf_of <= umul[15:8]  != 8'd0;  end
                2'd1: begin lo <= { 16'd0, umul[15:0] }; hi <= { 16'd0, umul[31:16] }; cf_of <= umul[31:16] != 16'd0; end
                default: begin lo <= umul[31:0]; hi <= umul[63:32]; cf_of <= umul[63:32] != 32'd0; end
            endcase
            else case(r_sz)
                2'd0: begin lo <= { 24'd0, smul[7:0] };  hi <= { 24'd0, smul[15:8] };  cf_of <= smul[15:0] != { {8{smul[7]}},  smul[7:0] };  end
                2'd1: begin lo <= { 16'd0, smul[15:0] }; hi <= { 16'd0, smul[31:16] }; cf_of <= smul[31:0] != { {16{smul[15]}}, smul[15:0] }; end
                default: begin lo <= smul[31:0]; hi <= smul[63:32]; cf_of <= smul[63:0] != { {32{smul[31]}}, smul[31:0] }; end
            endcase
            done <= 1'b1; busy <= 1'b0; state <= S_IDLE;
        end
        S_DIV: begin
            rem <= rem_nx; quo <= { quo[61:0], ge, ge2 };
            if(ov_chk) begin ov_chk <= 1'b0; ov <= rem[31:0] >= dvs; end
            steps <= steps - 7'd2;
            if(steps == 7'd2) state <= S_END;
        end
        default: begin                                     // S_END
            busy <= 1'b0; state <= S_IDLE;
            if(q_over || ov) de <= 1'b1;
            else begin
                lo <= (q_neg ? 32'd0 - q_mag[31:0] : q_mag[31:0]) & r_msk;
                hi <= (r_neg ? 32'd0 - r_mag : r_mag) & r_msk;
                done <= 1'b1;
            end
        end
        endcase
    end
end

endmodule
