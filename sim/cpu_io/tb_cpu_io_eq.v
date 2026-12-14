// cpu_io against a reference copy (cpu_io_ref: the module before a change, renamed): random IN / OUT of every
// size at random ports (mapped, unmapped, the 20h / 70h / A0h / 388h specials, dword crossings), a random bus
// (waitrequest, read data and its delay); every output must match on every clock.
`timescale 1ns/1ps
module tb_cpu_io_eq;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;
reg        busy = 0, rd_do = 0, wr_do = 0, wq = 0, rdv = 0;
reg [15:0] port = 0;
reg [2:0]  len = 1;
reg [31:0] wdata = 0, rdat = 0;
wire        d0, d1, r0, r1, w0, w1;
wire [31:0] q0, q1, wd0, wd1;
wire [15:0] a0, a1;
wire [3:0]  b0, b1;
cpu_io     n(.clk(clk), .rst_n(rst_n), .dcache_busy(busy), .rd_do(rd_do), .wr_do(wr_do), .port(port), .len(len),
    .wdata(wdata), .done(d0), .rdata(q0), .avalon_io_address(a0), .avalon_io_byteenable(b0), .avalon_io_read(r0),
    .avalon_io_write(w0), .avalon_io_writedata(wd0), .avalon_io_readdatavalid(rdv), .avalon_io_readdata(rdat),
    .avalon_io_waitrequest(wq));
cpu_io_ref o(.clk(clk), .rst_n(rst_n), .dcache_busy(busy), .rd_do(rd_do), .wr_do(wr_do), .port(port), .len(len),
    .wdata(wdata), .done(d1), .rdata(q1), .avalon_io_address(a1), .avalon_io_byteenable(b1), .avalon_io_read(r1),
    .avalon_io_write(w1), .avalon_io_writedata(wd1), .avalon_io_readdatavalid(rdv), .avalon_io_readdata(rdat),
    .avalon_io_waitrequest(wq));
integer errors = 0, ops = 0, oobs = 0, i;
integer w2n [0:3];                         // two-part writes reaching the bus, per port offset
initial for (i = 0; i < 4; i = i + 1) w2n[i] = 0;
reg [15:0] specials [0:15];
initial begin
    specials[0]=16'h0020; specials[1]=16'h0021; specials[2]=16'h0070; specials[3]=16'h0071; specials[4]=16'h00A0;
    specials[5]=16'h00A1; specials[6]=16'h0388; specials[7]=16'h038A; specials[8]=16'h001E; specials[9]=16'h0022;
    specials[10]=16'h01CB; specials[11]=16'h03FE; specials[12]=16'h0402; specials[13]=16'h8887; specials[14]=16'h888E;
    specials[15]=16'h021E;
end
always @(posedge clk) if (rst_n) begin
    if ({d0,q0,a0,b0,r0,w0,wd0} !== {d1,q1,a1,b1,r1,w1,wd1}) begin
        if (errors < 10) $display("MISMATCH t=%0t port %h len %0d: done %b/%b rd %b/%b wr %b/%b addr %h/%h data %h/%h",
            $time, port, len, d0, d1, r0, r1, w0, w1, a0, a1, q0, q1);
        errors = errors + 1;
    end
    if (o.oob && (r1 || w1 || o.rd_reg || o.wr_reg)) oobs = oobs + 1;
    if (o.state == 3'd2 && w1) w2n[port[1:0]] = w2n[port[1:0]] + 1;   // (S_W2: the second half on the bus)
end
// the bus: random waitrequest; a read's data after a random delay
always @(posedge clk) begin
    wq   <= $random % 3 == 0;
    busy <= $random % 5 == 0;
    rdv  <= (r1 && !wq) ? ($random % 2 == 0) : (o.state == 3'd3 || o.state == 3'd4) && !rdv && $random % 3 == 0;
    rdat <= $random;
end
initial begin
    repeat (3) @(posedge clk); rst_n = 1;
    for (i = 0; i < 200000; i = i + 1) begin
        @(posedge clk);
        port  <= ($random % 4 == 0) ? specials[$random & 15] + ($random & 3) : ($random % 2 ? $random & 16'h03FF : $random);
        len   <= (($random & 3) == 0) ? 3'd4 : (($random & 1) ? 3'd2 : 3'd1);
        wdata <= $random;
        // (85 MHz cpu_io write data) every other operation a write that crosses a dword, at offsets 1-3
        if (i % 4 == 1) begin port <= ($random & 16'h03FC) | (1 + ($random % 3 + 3) % 3); len <= 3'd4; wr_do <= 1; end
        else if ($random & 1) wr_do <= 1; else rd_do <= 1;
        @(posedge clk); begin : w integer k; k = 0; while (!d1) begin @(posedge clk); k = k + 1;
            if (k == 1000) begin $display("STUCK port %h len %0d state %0d", port, len, o.state); $finish; end end end
        wr_do <= 0; rd_do <= 0; ops = ops + 1;
        repeat (1 + ($random & 3)) @(posedge clk);
    end
    $display("ops %0d, cycles in an unmapped access %0d, second-half write cycles by offset %0d %0d %0d %0d", ops, oobs,
             w2n[0], w2n[1], w2n[2], w2n[3]);
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d mismatches)", errors);
    $finish;
end
endmodule
