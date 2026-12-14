// fpu3n_div against fpu3n_dp's radix-2 restoring loop (S_IT / S_IE0, reproduced here bit for bit): random and
// directed significands for DIV, SQRT, PREM, PREM1; compares q, stk, rnd always and rem for PREM / PREM1.
//   iverilog -g2012 -o tb tb_div.v ../../hw/rtl/fpu3/fpu3n_div.v && vvp tb +n=100000 +seed=1
//   (or Verilator: run.sh)
`timescale 1ns/1ps
module tb_div;

reg clk = 0;
always #5 clk = ~clk;
reg         rst_n = 0, start = 0;
reg  [1:0]  op;
reg  [63:0] na, nb;
reg         xa0;
reg  [6:0]  nq;
wire        done, stk, rnd;
wire [67:0] q;
wire [64:0] rem;
fpu3n_div dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .start(start), .op(op), .na(na), .nb(nb), .xa0(xa0), .nq(nq),
               .done(done), .q(q), .stk(stk), .rem(rem), .rnd(rnd));

// ---- reference: fpu3n_dp's loop
reg  [69:0] r_rem;
reg  [67:0] r_q;
reg  [65:0] r_rad;
reg         r_rnd, r_stk;
task ref_loop;
    integer it;
    reg [69:0] mn, sb;
    reg ge;
    begin
        r_q = 68'd0;
        if (op == 2'd1) begin
            r_rad = xa0 ? { 1'b0, na, 1'b0 } : { na, 2'b00 };
            r_rem = 70'd0; it = 0;
        end else begin
            r_rem = { 6'd0, na }; it = (op == 2'd0) ? 0 : 67 - (nq - 1);
        end
        while (it <= 67) begin
            if (op == 2'd1) begin
                mn = { r_rem[67:0], r_rad[65:64] }; sb = { r_q[67:0], 2'b01 };
            end else begin
                mn = { 5'd0, r_rem[64:0] }; sb = { 6'd0, nb };
            end
            ge = mn >= sb;
            if (op == 2'd1) begin r_rem = ge ? mn - sb : mn; r_rad = { r_rad[63:0], 2'b00 }; end
            else            r_rem = ge ? { (mn - sb), 1'b0 } : { r_rem[68:0], 1'b0 };
            r_q = { r_q[66:0], ge };
            it = it + 1;
        end
        r_rnd = (op == 2'd3) && ({ 5'd0, r_rem[64:0] } >= { 6'd0, nb }) && (r_rem[64:0] != { 1'b0, nb } || r_q[0]);
        r_stk = r_rem != 70'd0;
    end
endtask

// ---- operands
integer seed;
// xorshift64* (the same sequence in iverilog and Verilator; Verilator's $random(seed) gave correlated low bits)
reg [63:0] rs;
function [31:0] r32(input dummy);
    reg [63:0] p;
    begin
        rs = rs ^ (rs >> 12); rs = rs ^ (rs << 25); rs = rs ^ (rs >> 27);
        p = rs * 64'h2545_F491_4F6C_DD1D;
        r32 = p[63:32];
    end
endfunction
function [63:0] rsig(input integer dummy);
    reg [63:0] m;
    integer k, sh;
    reg [31:0] rb;
    begin
        rb = r32(0) & 7;
        k = (r32(0) & 32'h7FFF_FFFF) % 12;
        m = { r32(0), r32(0) } | 64'h8000_0000_0000_0000;
        sh = (r32(0) & 32'h7FFF_FFFF) % 57;
        case (k)
        0: m = 64'h8000_0000_0000_0000 | ({ 56'd0, r32(0) } << sh);        // short
        1: m = ~({ 56'd0, r32(0) } << sh) | 64'h8000_0000_0000_0000;        // long runs of ones
        2: m = 64'h8000_0000_0000_0000 | ((64'd1 << sh) - 64'd1);
        3: m = 64'hFFFF_FFFF_FFFF_FFFF;
        4: m = 64'h8000_0000_0000_0000;
        5: m = { 4'h8 | rb[3:0], 60'd0 } | ((r32(0) & 1) ? 64'd0 : ({ r32(0), r32(0) } >> (4 + sh)));  // bucket edges
        6: m = { 4'h8 | rb[3:0], 60'hFFF_FFFF_FFFF_FFFF } ^ ({ 56'd0, r32(0) & 8'hFF } << sh);
        default: ;
        endcase
        rsig = m | 64'h8000_0000_0000_0000;
    end
endfunction

// a root next to a bucket edge (1/2 + b/32 +- a few units of 2^-e): na = ((s * 2^e)^2) aligned
task sqrt_edge;
    reg [127:0] s, x;
    integer e, b, d;
    begin
        e = 8 + (r32(0) & 32'h7FFF_FFFF) % 56;
        b = 16 + (r32(0) & 32'h7FFF_FFFF) % 17;
        d = ((r32(0) & 32'h7FFF_FFFF) % 7) - 3;
        // s = b/32 + d 2^-e as a 64-bit fraction (bit 63 = 1/2)
        s = (128'd0 + b) << 59;
        if (d >= 0) s = s + ((128'd0 + d) << (64 - e)); else s = s - ((128'd0 - d) << (64 - e));
        if (s[63] && !s[64]) begin
            x = s[63:0] * s[63:0];                // x in [1/4, 1) as a 128-bit fraction
            xa0 = !x[127];
            na = xa0 ? x[126:63] : x[127:64];
            na = na + ((r32(0) & 3) - 1);
            if (!na[63]) na = 64'h8000_0000_0000_0000;
        end
    end
endtask

integer i, n, nfail, maxfail, t, lat, latmax [0:3], latmin [0:3], nop [0:3];
initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    rs = 64'h9E37_79B9_7F4A_7C15 ^ { 32'd0, seed };
    if (!$value$plusargs("n=%d", n)) n = 10000;
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 20;
    nfail = 0;
    for (i = 0; i < 4; i = i + 1) begin latmax[i] = 0; latmin[i] = 1000; nop[i] = 0; end
    op = 0; na = 64'h8000_0000_0000_0000; nb = na; xa0 = 0; nq = 68;
    repeat (3) @(posedge clk);
    rst_n = 1;
    for (i = 0; i < n; i = i + 1) begin
        op = r32(0) & 3;
        na = rsig(0); nb = rsig(0);
        xa0 = r32(0) & 1;
        if ((r32(0) & 7) == 0) nb = na;
        if ((r32(0) & 15) == 0) begin : exact
            reg [65:0] p;
            p = nb * (1 + ((r32(0) & 32'h7FFF_FFFF) % 3));
            if (p[65:63] == 3'b001) na = p[63:0];
        end
        if (op == 2'd1) begin
            if ((r32(0) & 3) == 0) sqrt_edge;
            else if ((r32(0) & 7) == 0) begin : square
                reg [63:0] rr;
                rr = { r32(0), 32'd0 } | 64'h8000_0000_0000_0000;
                if (r32(0) & 1) rr = rr >> ((r32(0) & 32'h7FFF_FFFF) % 31);
                na = rr[63:32] * rr[63:32];
                while (!na[63]) na = na << 1;
            end
        end
        nq = (op[1]) ? 1 + ((r32(0) & 32'h7FFF_FFFF) % 64) : 68;
        if (op[1] && (r32(0) & 3) == 0) nq = (r32(0) & 1) ? 64 : 1 + (r32(0) & 1);
        // DIV / SQRT at fewer bits (nq < 68, SQRT even): the top nq bits of the 68-bit result, the rest in stk
        if (!op[1] && (r32(0) & 1)) begin
            nq = (r32(0) & 1) ? ((r32(0) & 1) ? 26 : 56) : 4 + ((r32(0) & 32'h7FFF_FFFF) % 64);
            if (op == 2'd1) nq[0] = 1'b0;
        end
        ref_loop;
        if (!op[1] && nq < 68) begin
            r_stk = r_stk | ((r_q & ~({68{1'b1}} << (68 - nq))) != 68'd0);
            r_q = r_q >> (68 - nq);
        end
        // one idle cycle with the operands (M2 loads na), then start (inputs change / outputs are sampled at negedge)
        @(negedge clk);
        @(negedge clk) start = 1;
        @(negedge clk) start = 0;
        t = 1;
        while (!done && t < 200) begin @(negedge clk); t = t + 1; end
        lat = t;
        nop[op] = nop[op] + 1;
        if (lat > latmax[op]) latmax[op] = lat;
        if (lat < latmin[op]) latmin[op] = lat;
        if (!done) begin nfail = nfail + 1; $display("TIMEOUT #%0d op %0d", i, op); end
        else if (q !== r_q || stk !== r_stk || rnd !== r_rnd || (op[1] && rem !== r_rem[64:0])) begin
            nfail = nfail + 1;
            if (nfail <= maxfail)
                $display("FAIL #%0d op %0d na %h nb %h xa0 %b nq %0d: got q %h stk %b rem %h rnd %b, want q %h stk %b rem %h rnd %b",
                         i, op, na, nb, xa0, nq, q, stk, rem, rnd, r_q, r_stk, r_rem[64:0], r_rnd);
        end
    end
    for (i = 0; i < 4; i = i + 1)
        $display("op %0d: %0d vectors, latency %0d..%0d", i, nop[i], latmin[i], latmax[i]);
    $display("%0d vectors, %0d failures", n, nfail);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end

endmodule
