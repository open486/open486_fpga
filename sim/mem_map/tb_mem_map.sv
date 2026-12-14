`timescale 1ns/1ps
// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// mem_map (hw/rtl/port/mem_map.v): random reads / writes of 1-4 beats around every region boundary, through two
// Avalon slave models (DDR3, VGA) with random wait states and read latency; every read beat is checked against a
// reference model of the map. Verilator: sim/mem_map/run.sh
module tb_mem_map;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg  [31:0] m_address = 0, m_writedata = 0;
reg  [3:0]  m_byteenable = 0;
reg  [2:0]  m_burstcount = 0;
reg         m_read = 0, m_write = 0;
wire        m_waitrequest, m_readdatavalid;
wire [31:0] m_readdata;
wire [31:0] d_address, d_writedata, v_address, v_writedata;
wire [3:0]  d_byteenable, v_byteenable;
wire [2:0]  d_burstcount, v_burstcount;
wire        d_read, d_write, v_read, v_write;
reg         d_waitrequest, v_waitrequest, d_readdatavalid = 0, v_readdatavalid = 0;
reg  [31:0] d_readdata = 0, v_readdata = 0;
reg         win_en = 0;                         // (H1) the ASVGA bank window, changed between operations
reg  [7:0]  win_bank = 0;

mem_map dut (.*);

// ------------------------------------------------------------ slaves
function automatic [31:0] init_d(input [31:0] a); init_d = a ^ 32'h5A5A_1234; endfunction
function automatic [31:0] init_v(input [31:0] a); init_v = ~a ^ 32'h0F0F_0F0F; endfunction
bit [31:0] dmem [bit [31:0]];
bit [31:0] vmem [bit [31:0]];

function automatic [31:0] merge(input [31:0] old, input [31:0] nw, input [3:0] be);
    merge = { be[3] ? nw[31:24] : old[31:24], be[2] ? nw[23:16] : old[23:16], be[1] ? nw[15:8] : old[15:8], be[0] ? nw[7:0] : old[7:0] };
endfunction

// one slave: random waitrequest, a write burst's beats at consecutive dwords, read data 1-6 clocks after the command
// (in order, with random gaps)
integer seed = 1;
initial if (!$value$plusargs("seed=%d", seed)) seed = 1;
`define SLAVE(P, MEM, INIT) \
    reg [31:0] P``_wa; reg [2:0] P``_wleft = 0; \
    reg [31:0] P``_ra; reg [2:0] P``_rleft = 0; integer P``_delay = 0; \
    always @(negedge clk) P``_waitrequest = ($urandom % 3) == 0; \
    always @(posedge clk) begin \
        P``_readdatavalid <= 1'b0; \
        if (P``_write && !P``_waitrequest) begin : P``_wr \
            reg [31:0] a; a = (P``_wleft != 0) ? P``_wa : P``_address; \
            MEM[a] = merge(MEM.exists(a) ? MEM[a] : INIT(a), P``_writedata, P``_byteenable); \
            P``_wa <= a + 4; P``_wleft <= (P``_wleft != 0) ? P``_wleft - 1 : P``_burstcount - 1; \
        end \
        if (P``_read && !P``_waitrequest) begin \
            if (P``_rleft != 0) begin $display("FAIL: %s read while one is in flight t=%0t addr %h st %0d left %0d sa %h", `"P`", $time, P``_address, dut.st, dut.left, dut.sa); $finish; end \
            P``_ra <= P``_address; P``_rleft <= P``_burstcount; P``_delay <= 1 + $urandom % 6; \
        end else if (P``_rleft != 0) begin \
            if (P``_delay > 0) P``_delay <= P``_delay - 1; \
            else if ($urandom % 4 != 0) begin \
                P``_readdatavalid <= 1'b1; P``_readdata <= MEM.exists(P``_ra) ? MEM[P``_ra] : INIT(P``_ra); \
                P``_ra <= P``_ra + 4; P``_rleft <= P``_rleft - 1; \
            end \
        end \
    end
`SLAVE(d, dmem, init_d)
`SLAVE(v, vmem, init_v)

// ------------------------------------------------------------ reference
// kind: 0 DDR3 (at pa), 1 VGA (at a), 2 unmapped
task automatic ref_map(input [31:0] a, input bit wr, output int kind, output [31:0] pa);
    if (win_en && a >= 32'hA0000 && a < 32'hB0000) begin kind = 0; pa = { 8'h08, win_bank, a[15:0] }; end
    else if (a < 32'h0800_0000) begin kind = (a >= 32'hA0000 && a < 32'hC0000) ? 1 : 0; pa = a; end
    else if (a[31:24] == 8'hE0) begin kind = 0; pa = { 8'h08, a[23:0] }; end
    else if (a[31:16] == 16'hFFFF && !wr) begin kind = 0; pa = { 16'h000F, a[15:0] }; end
    else begin kind = 2; pa = 0; end
endtask
bit [31:0] rd_ddr [bit [31:0]];
bit [31:0] rd_vga [bit [31:0]];
function automatic [31:0] ref_read(input [31:0] a);
    int k; bit [31:0] pa;
    ref_map(a, 0, k, pa);
    if (k == 0)      ref_read = rd_ddr.exists(pa) ? rd_ddr[pa] : init_d(pa);
    else if (k == 1) ref_read = rd_vga.exists(a)  ? rd_vga[a]  : init_v(a);
    else             ref_read = 32'hFFFF_FFFF;
endfunction
task automatic ref_write(input [31:0] a, input [31:0] d, input [3:0] be);
    int k; bit [31:0] pa;
    ref_map(a, 1, k, pa);
    if (k == 0)      rd_ddr[pa] = merge(ref_read(a), d, be);
    else if (k == 1) rd_vga[a]  = merge(ref_read(a), d, be);
endtask

// ------------------------------------------------------------ master
localparam NB = 11;
bit [31:0] bounds [NB] = '{ 32'h0000_0000, 32'h000A_0000, 32'h000C_0000, 32'h0010_0000, 32'h0800_0000,
                            32'hE000_0000, 32'hE100_0000, 32'hFFFF_0000, 32'h000F_0000, 32'h000B_0000,
                            32'hE004_0000 };
integer n_ops = 20000, errors = 0, n_rd = 0, n_wr = 0, n_split = 0;
initial if (!$value$plusargs("ops=%d", n_ops)) n_ops = 20000;

// the master's view at each rising edge (what a clocked master sees)
reg q_wait, q_rv; reg [31:0] q_rd;
always @(posedge clk) begin q_wait <= m_waitrequest; q_rv <= m_readdatavalid; q_rd <= m_readdata; end

task automatic do_write(input [31:0] a, input [2:0] bc);
    int i; bit [31:0] d; bit [3:0] be;
    for (i = 0; i < bc; i++) begin
        d = $urandom; be = (i == 0) ? ($urandom % 15) + 1 : 4'hF;
        m_write <= 1; m_address <= a; m_burstcount <= bc; m_writedata <= d; m_byteenable <= be;
        @(posedge clk) #1; while (q_wait) @(posedge clk) #1;
        ref_write(a + 4 * i, d, be);
    end
    m_write <= 0;
endtask

task automatic do_read(input [31:0] a, input [2:0] bc);
    int i; bit [31:0] exp;
    m_read <= 1; m_address <= a; m_burstcount <= bc; m_byteenable <= 4'hF;
    @(posedge clk) #1; while (q_wait) @(posedge clk) #1;
    m_read <= 0;
    for (i = 0; i < bc; ) begin
        if (q_rv) begin
            exp = ref_read(a + 4 * i);
            if (q_rd !== exp) begin
                errors++;
                if (errors < 10) $display("FAIL: read %h beat %0d of %0d: %h, expected %h", a, i, bc, q_rd, exp);
            end
            i++;
        end
        if (i < bc) @(posedge clk) #1;
    end
    // no stray beats
    repeat (2) begin @(posedge clk) #1; if (q_rv) begin errors++; $display("FAIL: extra read beat after %h", a); end end
endtask

initial begin
    int n; bit [31:0] a; bit [2:0] bc;
    void'($urandom(seed));
    repeat (4) @(posedge clk) #1;
    rst_n <= 1;
    @(posedge clk) #1;
    for (n = 0; n < n_ops; n++) begin
        if ($urandom % 8 == 0) begin win_en <= $urandom % 2; win_bank <= $urandom % 8; @(posedge clk) #1; end
        a = bounds[$urandom % NB] + 4 * (int'($urandom % 24) - 16);
        bc = 1 + $urandom % 4;
        if (a[15:4] == 12'hFFF && a[3:2] + bc > 4) n_split++;
        if ($test$plusargs("v")) $display("op %0d %s %h bc %0d", n, "?", a, bc);
        if ($urandom % 2) begin do_write(a, bc); n_wr++; end
        else begin do_read(a, bc); n_rd++; end
        if ($urandom % 3 == 0) @(posedge clk) #1;
    end
    $display("%0d reads, %0d writes (%0d split), %0d errors", n_rd, n_wr, n_split, errors);
    $display(errors == 0 ? "PASS" : "FAIL");
    $finish;
end
initial begin #100_000_000; $display("FAIL: timeout (st %0d left %0d sa %h srd %b sgo %b m_rd %b m_wr %b a %h)", dut.st, dut.left, dut.sa, dut.srd, dut.sgo, m_read, m_write, m_address); $finish; end
endmodule
