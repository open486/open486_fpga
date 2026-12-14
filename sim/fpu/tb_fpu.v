// fpu.v against x87 programs run on the host (tools/fpu_programs.py).
//   iverilog -g2005 -o tb tb_fpu.v ../../hw/rtl/fpu/fpu*.v && vvp tb +prog=programs.txt
// The testbench is the CPU: it starts each instruction, feeds / collects the memory
// pieces (fpu_decode), and compares the status word, AX (FNSTSW AX) and the 108-byte
// operand area with the host's; after an instruction that leaves ES set it executes
// FNCLEX, as the host runner does. At the end of each program it compares an FNSAVE
// image. Instruction / data pointers (environment dwords 3..6) are not compared: the
// host's are its own addresses.
// +tol=N (transcendental tests): register values may differ by up to N units in the
// last place (same sign, finite), and C1 is not compared.
// +ovl (#53, #56): show the FPU the next instruction's opcode while one finishes, as core 2 does, when the next is
// one the FPU may take beside pending fast-path results (FLD, FADD / FMUL / FSUB / FSUBR) - results may then still be
// in flight while it executes. An instruction that leaves results in flight is not checked by itself; the next
// check (after the FPU is idle) covers it, against the host's sequential result.
`timescale 1ns/1ps
module tb_fpu;

reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0;

reg         start = 0;
reg  [10:0] opcode;
reg  [31:0] din;
reg         din_valid = 0;
reg         dout_ack = 0;
wire [31:0] dout;
wire        out_valid, busy, idle, ax_we, ferr, unimpl;
wire [15:0] ax, status;

`ifdef FPU3N
fpu3n dut (.clk(clk)
`elsif FPU3
fpu3 dut (.clk(clk)
`else
fpu dut (.clk(clk)
`endif
         , .rst_n(rst_n), .start(start), .abort(1'b0), .opcode(opcode), .out_word(), .out_skip(), .op16(1'b0), .pm(1'b1),
         .ip(32'h1000), .cs(16'h0008), .dp(32'h2000), .ds(16'h0010),
         .din(din), .din_valid(din_valid), .dout(dout), .out_valid(out_valid), .dout_ack(dout_ack),
         .busy(busy), .idle(idle), .ax_we(ax_we), .ax(ax), .ferr(ferr), .status(status), .unimpl(unimpl));

wire [4:0]  n;
wire [26:0] wm;
wire        is_load, is_store, is_ctrl, is_ax;
fpu_decode dec (.opcode(opcode), .op16(1'b0), .n(n), .word_mask(wm), .load(is_load),
                .store(is_store), .ctrl(is_ctrl), .ax(is_ax));

reg [7:0]   mb [0:107];
reg [7:0]   mb2 [0:107];
reg [863:0] vin, vout, vimg;
reg [15:0]  esw, eax, gotax;
integer     ncyc;
integer     fd, rc, nprog, ninstr, nfail, maxfail, i, off, p, nimpl;
reg [8*8-1:0] tok;
reg [2:0]   e;
reg [7:0]   m;
reg [8*256-1:0] fname;
reg [10:0]  nxt;                                 // (+ovl) the next instruction's opcode, shown while waiting
reg         nxt_v;
integer     pos, rc2, novl;
reg [8*8-1:0] tok2;
reg [2:0]   e2;
reg [7:0]   m2;

// +tight: start as early as core 2 does - its start is registered from busy, and an x87 instruction's start is at
// least 2 cycles after the previous one's (W: start, retire); exec is entered #1 after an edge, busy low in that cycle
reg tight = 0;
initial tight = $test$plusargs("tight");
// +dinst: a one-dword load's operand comes with the start (core 2: A loaded it, #56 phase 4)
reg dinst = 0;
initial dinst = $test$plusargs("dinst");
task exec;                                       // run `opcode` on mb[]
    begin
        @(posedge clk); start <= 1;
        if (dinst && is_load && n == 1 && !wm[0]) begin din <= { mb[3], mb[2], mb[1], mb[0] }; din_valid <= 1; end
        @(posedge clk); start <= 0; din_valid <= 0;
        if (tight) #1;
        off = 0;
        if (is_load && !(dinst && n == 1 && !wm[0])) for (p = 0; p < n; p = p + 1) begin
            din <= { mb[off+3], mb[off+2], mb[off+1], mb[off] };
            din_valid <= 1;
            @(posedge clk); din_valid <= 0;
            off = off + (wm[p] ? 2 : 4);
        end
        if (!tight) @(posedge clk);
        ncyc = 2;
        if (nxt_v) begin opcode = nxt; novl = novl + 1; end
        while (busy) begin
            @(posedge clk); ncyc = ncyc + 1;
            if (tight) #1;
            if (ax_we) gotax = ax;
        end
        if (ax_we) gotax = ax;
        if ($test$plusargs("cyc")) $display("CYC %0d %h %0d", opcode[10:8], opcode[7:0], ncyc);
        // a store the FPU suppressed (unmasked exception): no pieces are offered
        if (is_store && out_valid) begin
            off = 0;
            for (p = 0; p < n; p = p + 1) begin
                while (!out_valid) @(posedge clk);
                mb[off] = dout[7:0]; mb[off+1] = dout[15:8];
                if (!wm[p]) begin mb[off+2] = dout[23:16]; mb[off+3] = dout[31:24]; end
                off = off + (wm[p] ? 2 : 4);
                dout_ack <= 1; @(posedge clk); dout_ack <= 0; #1;
            end
            @(posedge clk);
            if (tight) #1;
        end
        if (!tight) @(posedge clk);
    end
endtask

function cmp_byte(input integer idx, input [7:0] got, input [863:0] want, input env_ptrs);
    cmp_byte = (env_ptrs && idx >= 12 && idx < 28) ? 1'b1 : (got === want[863 - 8*idx -: 8]);
endfunction

reg ok;
integer tol, ri2, slot;
integer dut_ovl = 0, dut_fast = 0;               // fast-path issues; of them, with another result still in flight
integer dut_beside = 0;                          // instructions executed while fast-path results were pending
`ifndef FPU3N
always @(posedge clk) begin
    if (dut.fpi_v) begin dut_fast = dut_fast + 1; if (dut.fp_n > 4'd1) dut_ovl = dut_ovl + 1; end
    if (dut.xs == 5'd2 && !dut.x_drain && (dut.fp_n != 4'd0) && !(dut.fpi_v)) dut_beside = dut_beside + 1;
end
`endif
reg [79:0] gv, wv;

// ulp distance: the exponent and the fraction (without the explicit integer bit) as one number
function close(input [79:0] g, input [79:0] w);
    reg [79:0] lg, lw;
    begin
        lg = { 1'b0, g[78:64], 1'b0, g[62:0] };
        lw = { 1'b0, w[78:64], 1'b0, w[62:0] };
        if (g === w) close = 1'b1;
        else if (tol < 0 || g[79] != w[79] || g[78:64] == 15'h7FFF || w[78:64] == 15'h7FFF) close = 1'b0;
        else close = ((lg > lw) ? lg - lw : lw - lg) <= tol;
    end
endfunction
reg [15:0] itw;
reg [2:0]  itop;
initial begin
    if (!$value$plusargs("prog=%s", fname)) fname = "programs.txt";
    if (!$value$plusargs("maxfail=%d", maxfail)) maxfail = 10;
    if (!$value$plusargs("tol=%d", tol)) tol = -1;
    fd = $fopen(fname, "r");
    if (fd == 0) begin $display("cannot open %0s", fname); $finish; end
    nprog = 0; ninstr = 0; nfail = 0; nimpl = 0; novl = 0; nxt_v = 1'b0;
    repeat (3) @(posedge clk); rst_n = 1;
    while (!$feof(fd)) begin
        rc = $fscanf(fd, "%s", tok);
        if (rc != 1) ;
        else if (tok[7:0] == "P") begin
            opcode = { 3'd3, 8'hE3 }; exec;               // FNINIT
            nprog = nprog + 1;
        end else if (tok[7:0] == "I") begin
            rc = $fscanf(fd, "%d %h %h %h %h %h", e, m, vin, esw, eax, vout);
            for (i = 0; i < 108; i = i + 1) mb[i] = vin[863 - 8*i -: 8];
            opcode = { e, m };
            #1;
            gotax = 16'hxxxx;
            // (+ovl) the next line: an FLD m32 / m64 behind this one (not a store, not FNSTSW AX)?
            nxt_v = 1'b0;
            if ($test$plusargs("ovl") && !is_store && !is_ax) begin
                pos = $ftell(fd);
                rc2 = $fscanf(fd, "%s", tok2);
                if (rc2 == 1 && tok2[7:0] == "I") begin
                    rc2 = $fscanf(fd, "%d %h", e2, m2);
                    nxt = { e2, m2 };
                    // what core 2 would show while this one finishes and the FPU might take beside pending results:
                    // FLD m32 / m64 / ST(i), FADD / FMUL / FSUB / FSUBR (m32 / m64 real, register and P forms)
                    nxt_v = ((e2 == 3'd1 || e2 == 3'd5) && m2[7:6] != 2'b11 && m2[5:3] == 3'd0) ||
                            (e2 == 3'd1 && m2[7:6] == 2'b11 && m2[5:3] == 3'd0) ||
                            ((e2 == 3'd0 || e2 == 3'd4 || (e2 == 3'd6 && m2[7:6] == 2'b11)) &&
                             (m2[5:3] == 3'd0 || m2[5:3] == 3'd1 || m2[5:3] == 3'd4 || m2[5:3] == 3'd5));
                end
                rc2 = $fseek(fd, pos, 0);
            end
            exec;
            if (nxt_v) begin opcode = { e, m }; #1; end
            if (nxt_v && idle) nxt_v = 1'b0;               // nothing left running: check it as usual (FNCLEX too)
            ninstr = ninstr + 1;
            if (!nxt_v) while (!idle) @(posedge clk);       // (a pending result first: overlap)
`ifndef FPU3N
            if ($test$plusargs("utrace"))
                $display("  T0 %h T1 %h T2 %h T3 %h T4 %h T5 %h uq %0d utype %0d uflags %b",
                         dut.T[0], dut.T[1], dut.T[2], dut.T[3], dut.T[4], dut.T[5], dut.uq, dut.utype, dut.uflags);
            if ($test$plusargs("trace"))
                $display("  %0d %h: sw %h (want %h) top %0d empty %b  ST0 %h", e, m, status, esw,
                         dut.top, dut.empty, dut.regs[dut.rmap[dut.top]]);
`else
            if ($test$plusargs("trace"))
                $display("  %0d %h: sw %h (want %h) top %0d empty %b", e, m, status, esw, dut.ctl.top, dut.ctl.empty);
`endif
            if (unimpl) nimpl = nimpl + 1;
            ok = (tol >= 0) ? ((status & 16'hFDFF) === (esw & 16'hFDFF)) : (status === esw);
            if (nxt_v) ok = 1'b1;                       // (checked with the FLD that follows)
            if (is_ax) ok = ok && (gotax === eax);
            for (i = 0; i < 108; i = i + 1)
                if (!cmp_byte(i, mb[i], vout, e == 3'd1 && m[5:3] == 3'd6 && m[7:6] != 2'b11)) ok = 0;
            if (!ok) begin
                nfail = nfail + 1;
                if (nfail <= maxfail) begin
                    $display("FAIL prog %0d instr %0d: %0d %h  sw got %h want %h  ax got %h want %h",
                             nprog, ninstr, e, m, status, esw, gotax, eax);
                    $write("   mem got  "); for (i = 0; i < 28; i = i + 1) $write("%h", mb[i]); $write("\n");
                    $write("   mem want "); for (i = 0; i < 28; i = i + 1) $write("%h", vout[863-8*i -: 8]); $write("\n");
                end
            end
            if (status[7] && !nxt_v) begin opcode = { 3'd3, 8'hE2 }; #1; exec; end   // FNCLEX
        end else if (tok[7:0] == "S") begin
            rc = $fscanf(fd, "%h", vimg);
            opcode = { 3'd5, 8'h33 }; #1;                 // FNSAVE [mem]
            for (i = 0; i < 108; i = i + 1) mb[i] = 8'h00;
            exec;
            ok = 1;
            // tag word: bytes 8..9; TOP: status word bits 13..11 (bytes 4..5)
            itw  = { vimg[863 - 8*9 -: 8], vimg[863 - 8*8 -: 8] };
            itop = vimg[863 - 8*5 - 2 -: 3];
            for (i = 0; i < 28; i = i + 1)
                if (!cmp_byte(i, mb[i], vimg, 1'b1) && !(tol >= 0 && i == 5 && ((mb[i] ^ vimg[863 - 8*i -: 8]) & 8'hFD) == 0)) ok = 0;
            for (slot = 0; slot < 8; slot = slot + 1)
                if (itw[((itop + slot) % 8) * 2 +: 2] != 2'b11) begin
                    for (ri2 = 0; ri2 < 10; ri2 = ri2 + 1) begin
                        gv[ri2*8 +: 8] = mb[28 + slot*10 + ri2];
                        wv[ri2*8 +: 8] = vimg[863 - 8*(28 + slot*10 + ri2) -: 8];
                    end
                    if (!close(gv, wv)) ok = 0;
                end
            // FRSTOR round trip: restore the image, save again, it must not change
            for (i = 0; i < 108; i = i + 1) mb2[i] = mb[i];
            opcode = { 3'd5, 8'h23 }; #1; exec;           // FRSTOR [mem]
            opcode = { 3'd5, 8'h33 }; #1;                 // FNSAVE [mem]
            for (i = 0; i < 108; i = i + 1) mb[i] = 8'h00;
            exec;
            for (i = 0; i < 108; i = i + 1)
                if (mb[i] !== mb2[i] && !(i >= 12 && i < 28)) begin
                    if (ok && nfail < maxfail) $display("FAIL prog %0d: FRSTOR / FNSAVE round trip, byte %0d: %h -> %h", nprog, i, mb2[i], mb[i]);
                    ok = 0;
                end
            for (i = 0; i < 108; i = i + 1) mb[i] = mb2[i];
            if (!ok) begin
                nfail = nfail + 1;
                if (nfail <= maxfail) begin
                    $display("FAIL prog %0d: FNSAVE image", nprog);
                    $write("   got  "); for (i = 0; i < 108; i = i + 1) $write("%h", mb[i]); $write("\n");
                    $write("   want "); for (i = 0; i < 108; i = i + 1) $write("%h", vimg[863-8*i -: 8]); $write("\n");
                end
            end
        end
    end
    $display("%0d programs, %0d instructions, %0d failures (%0d hit unimplemented instructions)",
             nprog, ninstr, nfail, nimpl);
    $display("fast path: %0d operations, %0d of them with another in flight, %0d instructions run beside pending results%s",
             dut_fast, dut_ovl, dut_beside,
             $test$plusargs("ovl") ? "" : " (+ovl: next opcodes shown early, as core 2 does)");
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end

endmodule
