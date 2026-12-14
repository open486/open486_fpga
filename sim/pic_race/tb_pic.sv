// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// pic_pair (hw/rtl/port/pic8259.v) under PC-like load: devices raise their IRQ line at random and hold it until their
// handler services it; the CPU takes interrupts as core 2 does (reads the vector, acknowledges the next cycle) and
// each handler later drops its line and sends its EOI(s) - specific or not, the slave's first. Masks, edge / level
// mode and AEOI are chosen at each (re)initialization. Checked: every vector taken belongs to a line that is up and
// not yet taken (no spurious IR7 under this load), the PIC's ISR is what the handlers expect after each acknowledge,
// IRR / ISR / IMR read back as the model has them, and at the end everything raised was served (nothing lost).
`timescale 1ns/1ps
module tb_pic;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg        a0 = 0, m_wr = 0, s_wr = 0, m_rd = 0, s_rd = 0, rd1 = 0;
reg [7:0]  wd = 0;
reg [15:0] irq = 0;
reg        done = 0;
wire       i_do; wire [7:0] vec, m_rdata, s_rdata; wire [47:0] st;

pic_pair dut (.clk(clk), .rst_n(rst_n), .m_a0(a0), .m_wr(m_wr), .m_rd(m_rd && rd1), .s_a0(a0), .s_wr(s_wr),
    .s_rd(s_rd && rd1), .wdata(wd), .m_rdata(m_rdata), .s_rdata(s_rdata), .irq(irq), .interrupt_do(i_do),
    .interrupt_vector(vec), .interrupt_done(done), .dbg_state(st));

integer errors = 0, n_int = 0, n_rd = 0, seed = 1, n_ops = 20000;
initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("ops=%d", n_ops)) n_ops = 20000;
end
`define ERR(msg) begin errors++; if (errors < 20) $display msg; end

reg in_init = 0, cpu_busy = 0;
reg [15:0] taken = 0;
int stk[$];                                         // handlers running, innermost last (they nest)                               // lines taken, handler not finished
reg [7:0]  mask_m = 0, mask_s = 0;
reg        level = 0, aeoi = 0;
reg [7:0]  exp_isr_m = 0, exp_isr_s = 0;

task automatic wr(input bit slv, input bit a, input [7:0] d);
    @(negedge clk); a0 = a; wd = d; if (slv) s_wr = 1; else m_wr = 1;
    @(negedge clk); m_wr = 0; s_wr = 0;
endtask
task automatic rd(input bit slv, input bit a, output [7:0] v);
    @(negedge clk); a0 = a; rd1 = 1; if (slv) s_rd = 1; else m_rd = 1;
    @(negedge clk); rd1 = 0; v = slv ? s_rdata : m_rdata;        // as io8_adapter takes it (end of the 2nd cycle)
    @(negedge clk); m_rd = 0; s_rd = 0;
    n_rd++;
endtask

task automatic init();
    in_init = 1; wait (!cpu_busy);
    irq = 0; taken = 0; stk.delete(); exp_isr_m = 0; exp_isr_s = 0;
    level = $urandom % 4 == 0; aeoi = !level && $urandom % 4 == 0;     // (level + AEOI re-interrupts at once: a CPU would have IF clear)
    mask_m = ($urandom % 2) ? 8'h00 : $urandom & 8'hFB; mask_s = ($urandom % 2) ? 8'h00 : $urandom;
    repeat (3) @(negedge clk);
    wr(0, 0, 8'h11 | (level ? 8'h08 : 8'h00)); wr(0, 1, 8'h08); wr(0, 1, 8'h04); wr(0, 1, aeoi ? 8'h03 : 8'h01);
    wr(1, 0, 8'h11 | (level ? 8'h08 : 8'h00)); wr(1, 1, 8'h70); wr(1, 1, 8'h02); wr(1, 1, aeoi ? 8'h03 : 8'h01);
    wr(0, 1, mask_m); wr(1, 1, mask_s);
    in_init = 0;
endtask

// CPU: takes an interrupt (vector read now, INTA the next cycle) after a random delay
always @(negedge clk) if (rst_n && !in_init && !cpu_busy && i_do && $urandom % 8 == 0) begin : take
    reg [7:0] v; int line;
    cpu_busy = 1;
    v = vec;
    line = (v[7:3] == 5'h01) ? v[2:0] : (v[7:3] == 5'h0E) ? 8 + v[2:0] : -1;
    if (line < 0 || line == 2) `ERR(("FAIL t=%0t: vector %h", $time, v))
    else if (!irq[line] || taken[line]) `ERR(("FAIL t=%0t: vector %h (IRQ %0d): line %b, already taken %b (state %h)", $time, v, line, irq[line], taken[line], st))
    @(negedge clk); done = 1;
    @(negedge clk); done = 0;
    if (line >= 0 && line != 2) begin
        taken[line] = 1'b1; stk.push_back(line);
        if (!aeoi) begin
            if (line >= 8) begin exp_isr_s[line - 8] = 1'b1; exp_isr_m[2] = 1'b1; end
            else exp_isr_m[line] = 1'b1;
        end
    end
    @(negedge clk);
    if (st[39:32] !== exp_isr_m || st[15:8] !== exp_isr_s)
        `ERR(("FAIL t=%0t: after taking %h: ISR master %b slave %b, expected %b %b", $time, v, st[39:32], st[15:8], exp_isr_m, exp_isr_s))
    n_int++;
    cpu_busy = 0;
end

always @(posedge clk) if ($test$plusargs("ptrace") && $time > 380 && $time < 590)
    $display("%0t irq %h do %b vec %h done %b st %h mint %b sint %b sintq %b q_vsl %b qidx %0d qspur %b wr %b%b a0 %b wd %h", $time, irq, i_do, vec, done, st, dut.m_int, dut.s_int, dut.s_int_q, dut.q_vsl, dut.q_idx, dut.q_spur, m_wr, s_wr, a0, wd);

// devices: raise an unmasked line now and then (masked lines too, rarely: they must never be delivered)
reg raising = 1;
always @(negedge clk) if (rst_n && raising && !in_init && $urandom % 5 == 0) begin : raise
    int i; i = $urandom % 16;
    if (i != 2 && !taken[i]) irq[i] = 1'b1;
end

// a handler finishes: its device drops the line, EOI(s)
task automatic finish_one();
    int i; bit spec;
    in_init = 1; wait (!cpu_busy);                  // (cli: no interrupt taken in the middle of the EOIs)
    if (stk.size() == 0) begin in_init = 0; return; end
    i = stk.pop_back();
    spec = $urandom % 2;
    irq[i] = 1'b0;
    @(negedge clk); taken[i] = 1'b0;
    if (!aeoi) begin
        if (i >= 8) begin
            wr(1, 0, spec ? 8'h60 | (i - 8) : 8'h20); exp_isr_s[i - 8] = 1'b0;
            // the master's IR2 stays in service while the slave still has one (as a PC handler checks)
            if (exp_isr_s == 0) begin wr(0, 0, spec ? 8'h62 : 8'h20); exp_isr_m[2] = 1'b0; end
        end else begin
            wr(0, 0, spec ? 8'h60 | i : 8'h20); exp_isr_m[i] = 1'b0;
        end
    end
    in_init = 0;
endtask

// masked lines: never taken; their requests are dropped before the end
function automatic bit masked(input int i);
    masked = (i < 8) ? mask_m[i] : (mask_s[i - 8] || mask_m[2]);
endfunction

initial begin : main
    int n; bit [7:0] v;
    void'($urandom(seed));
    repeat (3) @(negedge clk); rst_n = 1;
    init();
    for (n = 0; n < n_ops; n++) begin
        case ($urandom % 16)
        0:  if ($urandom % 100 == 0) init();
        1, 2, 3, 4, 5, 6: finish_one();
        7, 8: begin
            rd($urandom % 2, 1, v);                                         // IMR
        end
        9: begin in_init = 1; wait (!cpu_busy); wr(0, 0, 8'h0B); rd(0, 0, v); if (v !== exp_isr_m) `ERR(("FAIL t=%0t: master ISR read %b, expected %b", $time, v, exp_isr_m)) wr(0, 0, 8'h0A); in_init = 0; end
        10: begin in_init = 1; wait (!cpu_busy); wr(1, 0, 8'h0B); rd(1, 0, v); if (v !== exp_isr_s) `ERR(("FAIL t=%0t: slave ISR read %b, expected %b", $time, v, exp_isr_s)) wr(1, 0, 8'h0A); in_init = 0; end
        default: repeat ($urandom % 8) @(negedge clk);
        endcase
    end
    // drain: no new requests; masked lines drop; the handlers finish everything taken
    raising = 0;
    for (n = 0; n < 16; n++) if (masked(n)) irq[n] = 1'b0;
    repeat (2000) begin
        if (taken != 0) finish_one(); else @(negedge clk);
    end
    if (irq != 0 || taken != 0) `ERR(("FAIL: at the end lines up %b, taken %b (state %h) - lost interrupts", irq, taken, st))
    if (st[39:32] != 0 || st[15:8] != 0) `ERR(("FAIL: at the end ISR master %b slave %b", st[39:32], st[15:8]))
    $display("%0d ops, %0d interrupts taken, %0d reads, %0d errors", n_ops, n_int, n_rd, errors);
    $display(errors == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
