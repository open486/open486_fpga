// debug_monitor against a reference copy (debug_monitor_ref: the module before a change, renamed). One list of I/O
// operations, each monitor on its own bus driven through it (port E9h bytes wait on that monitor's own stall, as
// in pc_soc; elsewhere the same random waitrequest pattern): POST codes, 8042 / port 92 / IDE command writes, port
// reads and writes with the I/O trace on, a slow UART (out_ready) in phases. The two output byte streams must be
// the same; timing may differ by a clock.
// -DLITE (with the new monitor built -DDBGMON_LITE, the reference without): the I/O trace stays off in both phases (the
// lite monitor has none), and the two monitors must agree in every clock (out_valid, out_data, dbg_stall), not only in
// the byte streams. Run: core3-work/runs/sys100/dbgmon/run.sh (full / lite against newcore's monitor, and mutants).
`timescale 1ns/1ps
module tb_dbgmon_eq;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;
localparam N1 = 6000, N2 = 4000, N = N1 + N2;
reg [15:0] op_a [0:N-1];
reg [3:0]  op_be [0:N-1];
reg        op_w [0:N-1];
reg [31:0] op_d [0:N-1], op_r [0:N-1];
reg [3:0]  op_wq [0:N-1];                       // waitrequest cycles (not port E9h)
reg [15:0] ports [0:11];
reg        trace = 0, rdy = 1;
`ifdef LITE
localparam TRACE2 = 1'b0;                       // (lite: no I/O trace)
`else
localparam TRACE2 = 1'b1;
`endif
integer i, p;
initial begin
    ports[0]=16'h00E8; ports[1]=16'h0080; ports[2]=16'h0064; ports[3]=16'h0090; ports[4]=16'h0060; ports[5]=16'h01F4;
    ports[6]=16'h03C8; ports[7]=16'h0040; ports[8]=16'h01F0; ports[9]=16'h0220; ports[10]=16'h8888; ports[11]=16'h0378;
    for (i = 0; i < N; i = i + 1) begin
        p = $unsigned($random) % 12;
        op_a[i] = ports[p];
        op_be[i] = p == 0 ? 4'b0010 : p == 3 ? 4'b0100 : p == 5 ? 4'b1000 : (4'b0001 << ($unsigned($random) % 4));
        op_w[i] = (p <= 5) || ($random & 1);
        op_d[i] = $random; op_r[i] = $random; op_wq[i] = $unsigned($random) % 4;
    end
end
`define DRV(K) \
reg  [15:0] a``K = 0; reg [3:0] be``K = 0; reg rd``K = 0, wr``K = 0, rdv``K = 0, wq``K = 0; \
reg  [31:0] wd``K = 0, rdat``K = 0; wire st``K, v``K; wire [7:0] d``K; integer done``K = 0; reg tr``K = 0; \
wire e9_``K = a``K == 16'h00E8 && be``K[1]; \
wire bwq``K = e9_``K ? st``K : wq``K; \
initial begin : drv``K \
    integer j, c; \
    @(posedge rst_n); repeat (2) @(posedge clk); \
    for (j = 0; j < N; j = j + 1) begin \
        if (j == N1) begin repeat (20000) @(posedge clk); tr``K = TRACE2; repeat (10) @(posedge clk); end \
        a``K <= op_a[j]; be``K <= op_be[j]; wd``K <= op_d[j]; \
        if (op_w[j]) wr``K <= 1; else rd``K <= 1; \
        wq``K <= op_wq[j] != 0; c = op_wq[j]; \
        @(posedge clk); \
        while (bwq``K) begin c = c - 1; if (c <= 0) wq``K <= 0; @(posedge clk); end \
        wr``K <= 0; rd``K <= 0; wq``K <= 0; \
        if (!op_w[j]) begin @(posedge clk); rdat``K <= op_r[j]; rdv``K <= 1; @(posedge clk); rdv``K <= 0; end \
        repeat (j < N1 ? 40 : 300) @(posedge clk);   /* (40: a message is queued before the next access; the order between two sources a few clocks apart is not defined) */ \
    end \
    done``K = 1; \
end
`DRV(0)
`DRV(1)
`ifndef TB_HB
`define TB_HB 1000000000                        // -DTB_HB=n: a heartbeat line every n clocks (full monitor only)
`endif
`define DM(M, NM, K) M #(.HB_CYCLES(`TB_HB)) NM (.clk(clk), .rst_n(rst_n), .io_address(a``K), .io_byteenable(be``K), \
    .io_read(rd``K), .io_write(wr``K), .io_writedata(wd``K), .io_waitrequest(bwq``K), .io_readdatavalid(rdv``K), \
    .io_readdata(rdat``K), .io_trace(tr``K), .dbg_stall(st``K), .mem_address(32'h1234), .mem_read(1'b0), .mem_write(1'b0), \
    .mem_burstcount(3'd1), .mem_readdatavalid(1'b0), .mem_waitrequest(1'b0), .l2_hit(1'b0), .linear_ip(32'h5678), \
    .user_code(1'b0), .irq_done(1'b0), .irq_vector(8'd0), .vdbg_a(32'd0), .vdbg_b(24'd0), .snap_valid(1'b0), \
    .snap_data(8'd0), .snap_ready(), .out_valid(v``K), .out_data(d``K), .out_ready(rdy));
`DM(debug_monitor, n, 0)
`DM(debug_monitor_ref, o, 1)
reg [7:0] s0 [0:999999], s1 [0:999999];
integer n0 = 0, n1 = 0, errors = 0, k;
always @(posedge clk) begin
    if (v0 && rdy) begin s0[n0] = d0; n0 = n0 + 1; end
    if (v1 && rdy) begin s1[n1] = d1; n1 = n1 + 1; end
end
integer cyc = 0;
`ifdef LITE
// (lite: in the slow phases the UART takes one byte in 64 clocks on average, so the FIFO fills and port E9h stalls)
always @(posedge clk) begin cyc = cyc + 1; rdy <= (cyc / 3000) % 2 == 0 || ($random % 64 == 0); end
integer cyc_err = 0, stalls = 0;
always @(posedge clk) if (st1) stalls = stalls + 1;
always @(posedge clk) if (rst_n && {v0, v0 ? d0 : 8'd0, st0} !== {v1, v1 ? d1 : 8'd0, st1}) begin
    if (cyc_err < 3) $display("CYCLE %0d: new v=%b d=%h stall=%b, ref v=%b d=%h stall=%b", cyc, v0, d0, st0, v1, d1, st1);
    cyc_err = cyc_err + 1;
end
`else
always @(posedge clk) begin cyc = cyc + 1; rdy <= tr0 || tr1 || (cyc / 3000) % 2 == 0 || ($random % 4 == 0); end
`endif
initial begin
    repeat (5) @(posedge clk); rst_n = 1;
    wait (done0 && done1);
    repeat (20000) @(posedge clk);
    k = (n0 < n1) ? n0 : n1;
    for (i = 0; i < k; i = i + 1) if (s0[i] !== s1[i]) begin
        if (errors < 3) begin $write("BYTE %0d differs. new: ", i); for (k = i - 20; k < i + 20; k = k + 1) $write("%c", s0[k] < 32 ? 46 : s0[k]); $write("\n   ref: "); for (k = i - 20; k < i + 20; k = k + 1) $write("%c", s1[k] < 32 ? 46 : s1[k]); $write("\n"); end errors = errors + 1; end
    if (n0 != n1) begin $display("LENGTH %0d / %0d", n0, n1); errors = errors + 1; end
`ifdef LITE
    $display("port E9h stall cycles (reference): %0d", stalls);
    if (cyc_err != 0) begin $display("CYCLES differing: %0d", cyc_err); errors = errors + cyc_err; end
`endif
    $display("bytes out %0d / %0d", n0, n1);
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d)", errors);
    $finish;
end
endmodule
