// fpu_arith against golden vectors from the host x87 (tools/fpu_vectors.py).
//   iverilog -g2005 -o tb tb_fpu_arith.v ../../hw/rtl/fpu/fpu_arith.v && vvp tb +vec=vectors.txt
// Compares the result (or, when an unmasked exception stops the instruction, the
// untouched first operand), the exception flags (status bits 5..0) and C1.
`timescale 1ns/1ps
module tb_fpu_arith;

reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

reg         start = 0;
reg  [2:0]  op;
reg  [79:0] a, b;
reg  [15:0] cw;
reg  [1:0]  fmt;
wire        done, wr, c1;
wire [79:0] r;
wire [5:0]  exc;

`ifdef FPU3
// (core 3) fpu3_arith in slow mode, one operation at a time
`ifndef DUT
`define DUT fpu3_arith
`endif
`DUT dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .kill_slow(1'b0), .in_v(start), .in_slow(1'b1), .in_op({1'b0, op}),
                .in_a(a), .in_b(b), .in_sa(a), .in_sb(b), .in_cw(cw[11:0]), .in_fmt(fmt), .in_den(2'b00), .in_scale(18'sd0), .in_tag(16'd0),
                .sbusy(), .pipe_busy(), .out_v(done), .out_tag(), .out_r(r), .out_wr(wr), .out_exc(exc), .out_c1(c1),
                .out_cc(), .out_ccw(), .out_q(), .out_qrnd());
`else
fpu_arith dut (.clk(clk), .rst_n(rst_n), .start(start), .op({1'b0, op}), .scale(18'sd0), .den(2'b00), .a(a), .b(b), .cw(cw), .fmt(fmt),
               .done(done), .r(r), .wr(wr), .exc(exc), .c1(c1));
`endif

integer fd, n, nfail, nvec, maxfail;
reg [79:0] er;
reg [15:0] esw;
reg [8*256-1:0] fname;
reg [79:0] got;
reg [2:0]  opv;

initial begin
    if (!$value$plusargs("vec=%s", fname)) fname = "vectors.txt";
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 20;
    fd = $fopen(fname, "r");
    if (fd == 0) begin $display("cannot open %0s", fname); $finish; end
    nfail = 0; nvec = 0;
    repeat (3) @(posedge clk);
    rst_n = 1;
    @(posedge clk);
    while (!$feof(fd)) begin
        n = $fscanf(fd, "%d %h %h %h %h %h\n", opv, cw, a, b, er, esw);
        if (n == 6) begin
            // vector ops 5 / 6 = ROUND to single / double (FST to memory), 7 = RNDINT
            op  = (opv == 3'd7) ? 3'd6 : (opv >= 3'd5) ? 3'd5 : opv;
            fmt = (opv == 3'd5) ? 2'd1 : (opv == 3'd6) ? 2'd2 : 2'd0;
            @(posedge clk); start <= 1;
            @(posedge clk); start <= 0;
            while (!done) @(posedge clk);
            if (fmt == 2'd1)      got = wr ? { 48'd0, r[31:0] } : 80'h0000_00000000A5A5A5A5;
            else if (fmt == 2'd2) got = wr ? { 16'd0, r[63:0] } : 80'h0000_A5A5A5A5A5A5A5A5;
            else                  got = wr ? r : a;
            nvec = nvec + 1;
            if (got !== er || exc !== esw[5:0] || (c1 !== esw[9])) begin
                nfail = nfail + 1;
                if (nfail <= maxfail)
                    $display("FAIL op %0d cw %h a %h b %h: got %h exc %b c1 %b wr %b, want %h exc %b c1 %b",
                             op, cw, a, b, got, exc, c1, wr, er, esw[5:0], esw[9]);
            end
        end
    end
    $display("%0d vectors, %0d failures", nvec, nfail);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end

endmodule
