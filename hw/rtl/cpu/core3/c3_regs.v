// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_regs: core 3's architectural registers (docs/CORE3_PIPELINE.md section 10): the 8 general registers and the 8
// microcode temporaries T0-T7, the segment registers with their descriptor caches, EFLAGS. Written only by W
// (c3_commit) at commit; read by A1 (operands, through its forwarding), by D2 (segment bases, selectors, sizes, DF)
// and by the testbench's lockstep trace (cpu_core3 exposes r[], sel[], sd[]).
module c3_regs(
    input               clk,
    input               rst_n,
    // W's writes
    input               wr_en,              // register RD: the full 32-bit value (E merges partial writes)
    input       [3:0]   wr_idx,
    input       [31:0]  wr_val,
    input               sp_en,              // the step register (ESP / ESI / EDI; a write of the same register by wr_* wins)
    input       [3:0]   sp_idx,
    input       [31:0]  sp_val,
    input               fl_en,              // EFLAGS (the whole image, as E computed it)
    input       [31:0]  fl_val,
    input               sg_en,              // segment register load
    input       [2:0]   sg_idx,
    input       [15:0]  sg_sel,
    input       [63:0]  sg_desc,
    input       [5:0]   segnull,            // (step 3) selector 0, descriptor not present (an outer return's ES DS FS GS)
    // (step 3) the instruction-boundary checkpoint: the restart point after a fault / walk mid-instruction
    input               ckpt,               // an instruction (or a string element) ends: the shadow takes the new values
    input               undo,               // a restart at the instruction's start: EAX..EDI and EFLAGS back from the shadow
    // read
    output      [511:0] gpr,                // { T7 .. T0, EDI, ESI, EBP, ESP, EBX, EDX, ECX, EAX }
    output      [95:0]  sels,
    output      [383:0] descs,
    output      [31:0]  eflags,
    output      [31:0]  ef_ck               // (step 3) the checkpoint's EFLAGS (E reloads its copy at an undo)
);
reg  [31:0] r   [0:15];
reg  [15:0] sel [0:5];
reg  [63:0] sd  [0:5];
reg  [31:0] ef;
// (step 3) the shadow of EAX..EDI and EFLAGS as the last instruction (string element) left them. A multi-micro-op
// instruction may commit register writes before a later micro-op faults or walks; W then restarts the instruction
// with these restored (stores already done stay done, as on the 486 / QEMU). Memory-side state is not undone.
reg  [31:0] sh  [0:7];
reg  [31:0] shf;
reg  [15:0] shs;                            // ... and SS (an event's stack switch loads SS before its pushes)
reg  [63:0] shd;
wire [31:0] efn = fl_en ? ((fl_val & 32'h00277FD5) | 32'h00000002) : ef;
function [31:0] nxt(input [3:0] k, input [31:0] old);
    nxt = (wr_en && wr_idx == k) ? wr_val : (sp_en && sp_idx == k) ? sp_val : old;
endfunction
integer i;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        for(i = 0; i < 16; i = i + 1) r[i] <= 32'd0;
`ifdef CPU586
        r[2] <= 32'h0000052C;                  // (CPU586) EDX: the Pentium's signature (family 5 model 2 stepping C)
`else
        r[2] <= 32'h00000480;                  // EDX: the 486 signature after reset (as core 2)
`endif
        for(i = 0; i < 6; i = i + 1) begin sel[i] <= 16'd0; sd[i] <= 64'h0000_9300_0000_FFFF; end
        sel[1] <= 16'hF000; sd[1] <= 64'hFF00_9BFF_0000_FFFF;     // CS base FFFF0000
        ef <= 32'h00000002;
        for(i = 0; i < 8; i = i + 1) sh[i] <= 32'd0;
`ifdef CPU586
        sh[2] <= 32'h0000052C; shf <= 32'h00000002; shs <= 16'd0; shd <= 64'h0000_9300_0000_FFFF;
`else
        sh[2] <= 32'h00000480; shf <= 32'h00000002; shs <= 16'd0; shd <= 64'h0000_9300_0000_FFFF;
`endif
    end
    else if(undo) begin
        for(i = 0; i < 8; i = i + 1) r[i] <= sh[i];
        ef <= shf; sel[2] <= shs; sd[2] <= shd;
    end
    else begin
        if(ckpt) begin
            for(i = 0; i < 8; i = i + 1) sh[i] <= nxt(i[3:0], r[i]);
            shf <= efn;
            shs <= (sg_en && sg_idx == 3'd2) ? sg_sel : sel[2];
            shd <= (sg_en && sg_idx == 3'd2) ? sg_desc : sd[2];
        end
        if(sp_en) r[sp_idx] <= sp_val;
        if(wr_en) r[wr_idx] <= wr_val;
        ef <= efn;
        if(sg_en) begin sel[sg_idx] <= sg_sel; sd[sg_idx] <= sg_desc; end
        for(i = 0; i < 6; i = i + 1) if(segnull[i]) begin sel[i] <= 16'd0; sd[i][47] <= 1'b0; end
    end
end
genvar g;
generate for(g = 0; g < 16; g = g + 1) begin : rd_gpr assign gpr[g*32 +: 32] = r[g]; end endgenerate
generate for(g = 0; g < 6; g = g + 1) begin : rd_seg assign sels[g*16 +: 16] = sel[g]; assign descs[g*64 +: 64] = sd[g]; end endgenerate
assign eflags = ef;
assign ef_ck  = shf;
endmodule
