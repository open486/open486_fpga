// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_decode: stages D1 and D2 of core 3, the microcode sequencer and the micro-op queue (docs/CORE3_PIPELINE.md
// sections 4, 10a).
//
// D1 (the temporary front end, until step 4's predecode bits): the instruction at the ring's read position. A prefix
// byte (or 0F) is taken alone, one a cycle, into the prefix registers; otherwise the instruction's length (opcode,
// ModR/M, SIB, displacement, immediate - without prefixes, at most 11 bytes) is decoded from the 12-byte window and
// the bytes, the length and the field offsets go to D2's registers - with, in parallel, whether the instruction is
// microcoded and its routine's entry address (`d2_mc`, `d2_ent`).
// D2, a table instruction: one micro-op, written into the 4-entry micro-op queue.
// D2, a microcoded instruction: the first cycle reads the routine's first word from the microcode ROM (c3_urom,
// block RAM, registered output); then one word a cycle is expanded with the instruction's parts (registers, sizes,
// effective address, immediates) into a micro-op and queued. The next word's address comes from the word (next /
// loop back / ENTER's counted copy loop); `last` ends the instruction. Everything that decides D2's progress is a
// register (the queue count, `d2_mc`, the ROM's output register).
// Everything D2 folds in from the architectural state (segment bases into displacements, GDTR / IDTR, CR0, the
// selectors, CS / SS sizes) is written only by serializing micro-ops: after one is decoded D2 stops until it has
// committed and the front end has restarted (`ser_pend`, cleared by the restart). DF is D2's own copy (`ddf`, for
// the string steps): CLD / STD set it as D2 decodes them, a restart reloads it from EFLAGS; POPF / IRET serialize.
// The front end stops on a full queue (its registered count); the back end never stops it otherwise.
`include "c3_defs.vh"
`include "c3_uentry.vh"
module c3_decode(
    input               clk,
    input               rst_n,
    input               flush,
    // F
    input       [95:0]  win,
    input       [23:0]  wme,                // (sys100 C5) bytes 3, 1, 0 of win from their own muxes (ment only)
    input       [11:0]  wmk,                // (step 4) the window's mk bits (a predicted-taken instruction ends here)
    input               w0px,               // (85 MHz timing) the window's byte 0 is a prefix byte (c3_fetch's flag)
    input               tqf,                // (step 4) the target queue is full (as fend: decode what is there)
    input               mka,                // (cyc) a predicted jump ends in the ring (as fend)
    input               tqp,                // (cyc) a predicted jump's target has not started (a C_PFC takes its EIP)
    input               wst,                // (step 4) byte 0 is a predicted target's first byte: EIP from tq1
    input       [31:0]  tq1_eip,
    input       [25:0]  tq1_hi1,
    input       [31:0]  tq2_eip,            // (step 4) the predicted target of the instruction in D2 (when it has mk)
    output              tq2_pop,
    output reg  [31:0]  dg_dc,              // (snapshot) D1 / D2 state for c3_dbg (DEBUG_SNAP)
    output reg          fe_rs,              // (step 4) front-end restart (a mark not at an instruction's end): F, D1, D2
    output reg  [31:0]  fe_eip,             // ... at this EIP
    output reg          fe_bad,             // (cyc) ... a bad prediction: the BTB entries of the instruction's lines go
    output reg          fe_call,            // (cyc) ... D2's redirect of a CALL: push fe_nxt on the return stack
    output reg  [31:0]  fe_nxt,
    output reg          fe_ret,             // (cyc) ... D2's redirect of a RET
    output      [2:0]   ras_sp,             // (cyc) D2's return-stack pointer (F's follows it at a restart)
    input       [5:0]   gh_e,               // (cyc) E's taken-jump history (D2's at a W restart)
    output reg  [5:0]   gh_d,               // (cyc) D2's: the predicted / redirected taken jumps it sent (F's at fe_rs)
    input       [5:0]   cnt,
    input               fend,
    input               fpf,
    input               ev_go,              // (step 3) with flush: run the event delivery routine (W's ev_vec / ev_ret)
    input       [7:0]   ev_vec,
    input       [31:0]  ev_ret,
    input       [15:0]  ev_err,
    input               ev_herr,
    input               ubr_go, ubr_t,      // (step 3) a microcode branch committed: go on (taken: at ubr_a)
    input       [9:0]   ubr_a,
    input               rsu,                // (step 3) with flush: restart the routine at rsu_a
    input       [9:0]   rsu_a,                // (step 3) the front's end is marker 14: the code translation missed
    output      [3:0]   consume,
    input       [31:0]  rs_eip,             // the restart EIP (with flush)
    // architectural state (stable while decoded micro-ops are in flight: written by serializing ones)
    input               code32,             // CS.D
    input               stack32,            // SS.B
    input               pe,                 // CR0.PE
    input       [31:0]  cr0, cr2, cr3,
    input       [31:0]  gdtr_base, idtr_base,
    input       [191:0] sbase,              // segment bases ES CS SS DS FS GS (32 bits each)
    input       [95:0]  sels,               // selectors
    input               halted,
    input               df,
    input               vm,                 // (step 3) EFLAGS.VM (IRET's routine)
    input       [1:0]   cpl, iopl,          // (step 3) the I/O permission check
    input       [31:0]  tr_base,
    input       [191:0] drs,                // (step 3) DR0 DR1 DR2 DR3 DR6 DR7 (MOV r, DRn)
    input       [15:0]  ldtr_sel, tr_sel, gdtr_limit, idtr_limit,                 // EFLAGS.DF (committed: D2 reloads its copy at a restart)
`ifdef CPU586
    input       [63:0]  tsc,                // (CPU586) the time-stamp counter (c3_commit): RDTSC / RDMSR 10h read it here
    input               cr4_tsd,            // (CPU586) CR4.TSD (MOV r32, CR4)
`endif
    // micro-op queue -> A1
    input               q_pop,
    output      [`UW-1:0] q_head,
    output              q_any,
    output              d_idle              // nothing decoded or queued (for the memory unit's code walks)
);
localparam [2:0] ES = 3'd0, CS = 3'd1, SS = 3'd2, DS = 3'd3, FS = 3'd4, GS = 3'd5;

//==============================================================================================================
// D1
//==============================================================================================================
reg         p66, p67, psv, p0f, plk;
reg  [2:0]  ps;
reg  [1:0]  prep;
reg  [3:0]  pcnt;
// EIP of the byte at the read position. The take is late in the cycle (after the length decode), so only the low
// 6 bits add it; the upper bits choose between two registers, the value and the value + 1 (no carry chain after it).
// The carry out of the low bits goes into the upper ones a cycle later (e_lo[6]: pending), off the take's path.
reg  [6:0]  e_lo;
reg  [25:0] e_hi, e_hi1;
// (step 4) at a predicted target (`wst`) the position is the target queue's head instead (D1's registers load it)
wire [6:0]  c_lo   = wst ? { 1'b0, tq1_eip[5:0] } : e_lo;
wire [25:0] c_hi   = wst ? tq1_eip[31:6] : e_hi;
wire [25:0] c_hi1  = wst ? tq1_hi1 : e_hi1;
wire [31:0] d1_eip = { c_lo[6] ? c_hi1 : c_hi, c_lo[5:0] };
reg         pmk;                        // (step 4) a prefix byte taken had a mark (the instruction is a bad prediction)
// (step 4) restarts: a W restart (flush) or the front end's own (fe_rs)
wire        rsx = flush || fe_rs;
wire [31:0] rse = flush ? rs_eip : fe_eip;
wire [6:0]  lo_sum;
reg         d1_stop;                    // an instruction was taken from a short ring before a marker: wait for a restart

wire [7:0]  w0 = win[7:0], w1 = win[15:8], w2 = win[23:16], w3 = win[31:24];
wire        op32 = code32 ^ p66;
wire        a32  = code32 ^ p67;
// (85 MHz timing) the prefix compare of w0 is made when the byte enters the ring (c3_fetch: w0px)
wire        isp  = ~p0f && w0px;

// has a ModR/M byte
function hm1(input [7:0] o);
    casez(o)
    8'b00???0??, 8'h62, 8'h63, 8'h69, 8'h6B, 8'b1000????, 8'hC0, 8'hC1, 8'hC4, 8'hC5, 8'hC6, 8'hC7,
    8'b110100??, 8'b11011???, 8'hF6, 8'hF7, 8'hFE, 8'hFF: hm1 = 1'b1;
    default: hm1 = 1'b0;
    endcase
endfunction
function hm2(input [7:0] o);
    casez(o)
    8'b000000??, 8'b00100???, 8'b1001????, 8'hA3, 8'hA4, 8'hA5, 8'hAB, 8'hAC, 8'hAD, 8'hAF, 8'b1011????,
    8'hC0, 8'hC1, 8'hC7: hm2 = 1'b1;
    default: hm2 = 1'b0;
    endcase
endfunction
// immediate bytes (moffs and far pointers count as immediates)
function [2:0] il1(input [7:0] o, input [7:0] m, input o32, input a32_);
    reg [2:0] iv;
    begin
        iv = o32 ? 3'd4 : 3'd2;
        casez(o)
        8'b00???100, 8'h6A, 8'h6B, 8'b0111????, 8'h80, 8'h82, 8'h83, 8'hA8, 8'b10110???, 8'hC0, 8'hC1, 8'hC6,
        8'hCD, 8'hD4, 8'hD5, 8'b11100???, 8'hEB: il1 = 3'd1;
        8'b00???101, 8'h68, 8'h69, 8'h81, 8'hA9, 8'b10111???, 8'hC7, 8'hE8, 8'hE9: il1 = iv;
        8'hC2, 8'hCA: il1 = 3'd2;
        8'hC8: il1 = 3'd3;
        8'b101000??: il1 = a32_ ? 3'd4 : 3'd2;
        8'h9A, 8'hEA: il1 = o32 ? 3'd6 : 3'd4;
        8'hF6: il1 = m[5:4] == 2'b00 ? 3'd1 : 3'd0;
        8'hF7: il1 = m[5:4] == 2'b00 ? iv : 3'd0;
        default: il1 = 3'd0;
        endcase
    end
endfunction
function [2:0] il2(input [7:0] o, input o32);
    casez(o)
    8'b1000????: il2 = o32 ? 3'd4 : 3'd2;
    8'hA4, 8'hAC, 8'hBA: il2 = 3'd1;
    default: il2 = 3'd0;
    endcase
endfunction
// microcoded instructions: { microcoded, entry address }
// (sys100 Y1) each entry in its own case arm: the protected-mode (q) and I/O permission variants were chosen after the
// table, by comparing its 10-bit result (runs/sys100/round8/ment: equal to the old one for every input)
function [10:0] ment(input f, input [7:0] o, input [7:0] m, input [7:0] lv, input [1:0] rep, input pe_, input vm_, input io_);
    reg r, q;
    begin
        r = m[7:6] == 2'b11; q = pe_ && !vm_; ment = 11'd0;
        if(!f) casez(o)
        8'h07, 8'h17, 8'h1F:  ment = { 1'b1, q ? `UE_POPSEGP : `UE_POPSEG };
        8'h60:                ment = { 1'b1, `UE_PUSHA };
        8'h61:                ment = { 1'b1, `UE_POPA };
        8'h62:                if(!r) ment = { 1'b1, `UE_BOUND };
        8'h6C, 8'h6D:         ment = { 1'b1, io_ ? (rep != 2'd0 ? `UE_IOCREPINS : `UE_IOCINS) : rep != 2'd0 ? `UE_REPINS : `UE_INS };
        8'h6E, 8'h6F:         ment = { 1'b1, io_ ? (rep != 2'd0 ? `UE_IOCREPOUTS : `UE_IOCOUTS) : rep != 2'd0 ? `UE_REPOUTS : `UE_OUTS };
        8'b1110_01??:         if(io_) ment = { 1'b1, `UE_IOCI };        // (step 3) I/O permission: a check routine first
        8'b1110_11??:         if(io_) ment = { 1'b1, `UE_IOCD };
        8'hEA:                if(q) ment = { 1'b1, `UE_JMPFP };
        8'h86, 8'h87:         ment = { 1'b1, r ? `UE_XCHGRR : `UE_XCHGRM };
        8'h8E:                if(m[5:3] <= 3'd5 && m[5:3] != 3'd1 && (!r || q)) ment = { 1'b1, !q ? `UE_MOVSRM : r ? `UE_MOVSRRP : `UE_MOVSRMP };
        8'h8F:                if(!r) ment = { 1'b1, `UE_POPM };
        8'b10010???:          if(o[2:0] != 3'd0) ment = { 1'b1, `UE_XCHGA };
        8'h9A:                ment = { 1'b1, q ? `UE_CALLFP : `UE_CALLF };
        8'hA4, 8'hA5:         ment = { 1'b1, rep != 2'd0 ? `UE_REPMOVS : `UE_MOVS };
        8'hA6, 8'hA7:         ment = { 1'b1, rep == 2'd3 ? `UE_REPECMPS : rep == 2'd2 ? `UE_REPNECMPS : `UE_CMPS };
        8'hAA, 8'hAB:         if(rep != 2'd0) ment = { 1'b1, `UE_REPSTOS };       // (STOS / LODS alone: the table)
        8'hAC, 8'hAD:         if(rep != 2'd0) ment = { 1'b1, `UE_REPLODS };
        8'hAE, 8'hAF:         ment = { 1'b1, rep == 2'd3 ? `UE_REPESCAS : rep == 2'd2 ? `UE_REPNESCAS : `UE_SCAS };
        8'hC4, 8'hC5:         if(!r) ment = { 1'b1, q ? `UE_LXSP : `UE_LXS };
        8'hC8:                ment = { 1'b1, lv[4:0] == 5'd0 ? `UE_ENTER0 : lv[4:0] == 5'd1 ? `UE_ENTER1 : `UE_ENTERN };
        8'hC9:                ment = { 1'b1, `UE_LEAVE };
        8'hCA:                ment = { 1'b1, q ? `UE_RETFIP : `UE_RETFI };
        8'hCB:                ment = { 1'b1, q ? `UE_RETFP : `UE_RETF };
        8'hCC, 8'hCD:         if(!pe_) ment = { 1'b1, `UE_INT };
        8'hCE:                ment = { 1'b1, pe_ ? `UE_INTOP : `UE_INTO };
        8'hCF:                ment = { 1'b1, !pe_ ? `UE_IRET : vm_ ? `UE_IRETV : `UE_IRETP };
        8'h63:                if(pe_ && !vm_) ment = { 1'b1, r ? `UE_ARPLR : `UE_ARPLM };
        8'hD7:                ment = { 1'b1, `UE_XLAT };
        8'hF6: case(m[5:3])
            3'd4: ment = { 1'b1, r ? `UE_MUL8R : `UE_MUL8M };
            3'd5: ment = { 1'b1, r ? `UE_IMUL8R : `UE_IMUL8M };
            3'd6: ment = { 1'b1, r ? `UE_DIV8R : `UE_DIV8M };
            3'd7: ment = { 1'b1, r ? `UE_IDIV8R : `UE_IDIV8M };
            default: ;
            endcase
        8'hF7: case(m[5:3])
            3'd4: ment = { 1'b1, r ? `UE_MULR : `UE_MULM };
            3'd5: ment = { 1'b1, r ? `UE_IMULR : `UE_IMULM };
            3'd6: ment = { 1'b1, r ? `UE_DIVR : `UE_DIVM };
            3'd7: ment = { 1'b1, r ? `UE_IDIVR : `UE_IDIVM };
            default: ;
            endcase
        8'hFF: if(!r) case(m[5:3])
            3'd2: ment = { 1'b1, `UE_CALLM };
            3'd3: ment = { 1'b1, q ? `UE_CALLFMP : `UE_CALLFM };
            3'd5: ment = { 1'b1, q ? `UE_JMPFMP : `UE_JMPFM };
            3'd6: ment = { 1'b1, `UE_PUSHM };
            default: ;
            endcase
        default: ;
        endcase
        else casez(o)
        8'hA1, 8'hA9:                 ment = { 1'b1, q ? `UE_POPSEGP : `UE_POPSEG };
        8'hA2:                        ment = { 1'b1, `UE_CPUID };
        8'h00:                        if(pe_ && !vm_) case(m[5:3])                      // (step 3)
            3'd2: ment = { 1'b1, r ? `UE_LLDTR : `UE_LLDTM };
            3'd3: ment = { 1'b1, r ? `UE_LTRR : `UE_LTRM };
            3'd4: ment = { 1'b1, r ? `UE_VERRR : `UE_VERRM };
            3'd5: ment = { 1'b1, r ? `UE_VERWR : `UE_VERWM };
            default: ;
            endcase
        8'h01:                        if(!r && m[5:4] == 2'b00) ment = { 1'b1, m[3] ? `UE_SIDT : `UE_SGDT };
        8'h02:                        if(pe_ && !vm_) ment = { 1'b1, r ? `UE_LARR : `UE_LARM };
        8'h03:                        if(pe_ && !vm_) ment = { 1'b1, r ? `UE_LSLR : `UE_LSLM };
        8'hA3:                        if(!r) ment = { 1'b1, `UE_BTM };
        8'hA5, 8'hAD:                 ment = { 1'b1, r ? `UE_SHDCLR : `UE_SHDCLM };
        8'hAB, 8'hB3, 8'hBB:          if(!r) ment = { 1'b1, `UE_BTSM };
        8'hB0, 8'hB1:                 ment = { 1'b1, r ? `UE_CMPXRR : `UE_CMPXRM };
        8'hB2, 8'hB4, 8'hB5:          if(!r) ment = { 1'b1, q ? `UE_LXSP : `UE_LXS };
        8'hC0, 8'hC1:                 ment = { 1'b1, r ? `UE_XADDRR : `UE_XADDRM };
        default: ;
        endcase
    end
endfunction

// ModR/M part: length with SIB and displacement, the displacement's size and offset
reg  [2:0]  ml, dsz;
reg         sibp;
always @(*) begin
    sibp = 1'b0; dsz = 3'd0;
    if(w1[7:6] == 2'b11) dsz = 3'd0;
    else if(a32) begin
        sibp = w1[2:0] == 3'd4;
        dsz  = w1[7:6] == 2'b01 ? 3'd1 : w1[7:6] == 2'b10 ? 3'd4 :
               ((sibp ? w2[2:0] : w1[2:0]) == 3'd5) ? 3'd4 : 3'd0;
    end
    else dsz = w1[7:6] == 2'b01 ? 3'd1 : w1[7:6] == 2'b10 ? 3'd2 : (w1[2:0] == 3'd6) ? 3'd2 : 3'd0;
    ml = 3'd1 + { 2'b00, sibp } + dsz;
end
wire        hm  = p0f ? hm2(w0) : hm1(w0);
wire [2:0]  il  = p0f ? il2(w0, op32) : il1(w0, w1, op32, a32);
wire [2:0]  mlx = hm ? ml : 3'd0;
wire [3:0]  L   = 4'd1 + { 1'b0, mlx } + { 1'b0, il };
// (step 3) LOCK is allowed only on the read-modify-write forms with a memory destination (as core 2)
`ifdef CPU586
function lockok(input f, input [7:0] op, input [7:0] mr);
    lockok = mr[7:6] != 2'b11 && (
        (~f && op[7:6] == 2'b00 && op[2:1] == 2'b00 && op[5:3] != 3'd7) ||
        (~f && op[7:2] == 6'b100000 && mr[5:3] != 3'd7) ||
        (~f && (op == 8'h86 || op == 8'h87)) ||
        (~f && (op == 8'hF6 || op == 8'hF7) && (mr[5:3] == 3'd2 || mr[5:3] == 3'd3)) ||
        (~f && (op == 8'hFE || op == 8'hFF) && (mr[5:3] == 3'd0 || mr[5:3] == 3'd1)) ||
        (f && (op == 8'hAB || op == 8'hB3 || op == 8'hBB || op == 8'hB0 || op == 8'hB1 || op == 8'hC0 || op == 8'hC1)) ||
        (f && op == 8'hBA && mr[5:3] >= 3'd5) ||
        (f && op == 8'hC7 && mr[5:3] == 3'd1));                // (CPU586) LOCK CMPXCHG8B m64
endfunction
`else
function lockok(input f, input [7:0] op, input [7:0] mr);
    lockok = mr[7:6] != 2'b11 && (
        (~f && op[7:6] == 2'b00 && op[2:1] == 2'b00 && op[5:3] != 3'd7) ||
        (~f && op[7:2] == 6'b100000 && mr[5:3] != 3'd7) ||
        (~f && (op == 8'h86 || op == 8'h87)) ||
        (~f && (op == 8'hF6 || op == 8'hF7) && (mr[5:3] == 3'd2 || mr[5:3] == 3'd3)) ||
        (~f && (op == 8'hFE || op == 8'hFF) && (mr[5:3] == 3'd0 || mr[5:3] == 3'd1)) ||
        (f && (op == 8'hAB || op == 8'hB3 || op == 8'hBB || op == 8'hB0 || op == 8'hB1 || op == 8'hC0 || op == 8'hC1)) ||
        (f && op == 8'hBA && mr[5:3] >= 3'd5));
endfunction
`endif
wire        iochk = pe && (vm || cpl > iopl);         // (step 3) I/O instructions check the TSS's permission bitmap
`ifdef CPU586
// (CPU586) RDTSC / RDMSR / WRMSR and CMPXCHG8B m64 are microcoded but not in ment() (its cone is the worst path into
// d2_ent0): D2's table sends one always-taken C_UBR to the routine - a trampoline - and the instruction goes on in
// microcode when it commits (d2_tr: the table's micro-op does not end the instruction)
wire        tr1   = p0f && (w0 == 8'h30 || w0 == 8'h31 || w0 == 8'h32 || (w0 == 8'hC7 && w1[7:6] != 2'b11 && w1[5:3] == 3'd1));
`endif
wire [10:0] me0 = ment(p0f, wme[7:0], wme[15:8], wme[23:16], prep, pe, vm, iochk);   // (sys100 C5: = w0, w1, w3)
// ---- build step 5 (x87): an ESC instruction with more than one memory piece (registered into D2: fx_rem) ----
wire [4:0]  f1_n;
fpu_decode fdec1(.opcode({ w0[2:0], w1 }), .op16(~op32), .n(f1_n), .word_mask(), .load(), .store(), .ctrl(), .ax());
wire        f1_multi = ~p0f && ~plk && w0[7:3] == 5'b11011 && w1[7:6] != 2'b11 && f1_n > 5'd1 && ~cr0[2] && ~cr0[3];
// ---- end step 5 ----
wire [10:0] me  = me0;
// (cyc) XCHG r32, r32 (87 /r, 91-97 with a 32-bit operand size): one table micro-op, not the routine
wire        x32c = ~p0f && op32 && ((w0 == 8'h87 && w1[7:6] == 2'b11) || (w0[7:3] == 5'b10010 && w0[2:0] != 3'd0));

// D2 registers (D1 loads them)
reg         d2_v;
reg  [95:0] d2_b;
reg  [31:0] d2_pos;                     // EIP of the opcode byte (after the prefixes)
reg  [31:0] d2_ps0, p_eip;              // (winfix) EIP of the instruction's first byte (its first prefix: p_eip, D1's
                                        // at that prefix) - not d2_pos - d2_pc: a prefix can end a (wrongly) predicted
                                        // taken jump, the opcode then comes from the predicted target (D1's EIP from tq1)
reg  [3:0]  d2_L, d2_pc;                // length without prefixes; prefix bytes
reg         d2_p66, d2_p67, d2_psv, d2_p0f, d2_plk;
reg  [2:0]  d2_ps;
reg  [1:0]  d2_rep;
reg  [1:0]  d2_doff;                    // displacement at byte 1 / 2 / 3
reg  [2:0]  d2_dsz;
reg  [2:0]  d2_ioff;                    // immediate at byte 1-7
reg         d2_mcr;                     // microcoded (as D1's table says)
reg         d2_x32;                     // (cyc) ... but a 32-bit XCHG r, r: the table's one micro-op (RD and the register step)
`ifdef CPU586
reg         d2_tr;                      // (CPU586) a trampoline instruction (tr1): its table micro-op is a C_UBR, not its end
`endif
wire        d2_mc = d2_mcr && ~d2_x32;
reg  [9:0]  d2_ent;                     // ... its routine (an event's, a taken UBR's; the decoded one: d2_ent0)
reg         d2_us;                      // (step 3) d2_ent, not d2_ent0, is the entry: the decoded entry stays off the late selects
reg         ser_pend;
reg  [2:0]  qn;
reg         mc_st;                      // microcode: the ROM's output register holds the instruction's current word
reg  [9:0]  mc_a;                       // ... its address
// (sys100 R1) the instruction's own entry (`d2_ent0`): D1's table look-up behind D2's register (ring select -> table -> d2_ent0
// was 12 levels, -0.27 at 100 MHz). Only the ROM's first address needs it (rom_a); the two entries D2 itself asks for are flags.
(* keep = "true" *) reg [23:0] d2_mw;
(* keep = "true" *) reg [5:0]  d2_mi;   // { p0f, rep, pe, vm, iochk } as D1 saw them
wire [9:0]  d2_ent0;
reg         d2_cm, d2_en;               // the entry is UE_CALLM / UE_ENTERN
reg         d2_rsu, d2_lkb;              // (d2_lkb: a LOCK prefix where it is not allowed - #UD)                     // (step 3) ... the routine restarts at rsu_a0, not its entry
// (step 3) a walk restarted a microcoded micro-op (rsu with flush): the instruction's routine goes on at its address
reg         rsu_p;
reg  [9:0]  rsu_a0;
always @(posedge clk)
    if(!rst_n) rsu_p <= 1'b0;
    else if(flush) begin rsu_p <= rsu && ~ev_go; if(rsu) rsu_a0 <= rsu_a; end
    else if(goi) rsu_p <= 1'b0;
reg  [4:0]  mc_cnt;                     // ENTER's copy loop: count left
reg  [7:0]  ent_l;                      // (-124 .. -2: the rest is ones)
wire [31:0] ent_d = { 24'hFFFFFF, ent_l };                      // ... the next frame pointer's displacement (- i * operand bytes)
reg  [17:0] pspd;                       // RETF n: the step of the selector's pop (operand bytes + n)
reg         ddf;                        // DF as of the instruction in D2
wire [`UWW-1:0] rq;                     // the ROM's output register
wire        f_last = rq[`UF_LAST];
reg         evh;                            // (step 3) D2 runs an event routine: D1 waits
reg         d2_cpf, d2_pfm;                 // (step 3) C_PFC: no bytes / the bytes end at an untranslated page
// (doomfix) D2's instruction was taken from a short ring before the CS limit marker. D1 stops after a short take
// (d1_stop) until a restart - right before the page marker (the walk may bring more bytes) - but no byte will ever
// come after the limit marker, so once D2 holds the instruction and it is complete (d2_L <= d2_cnt: registers) D1 goes
// on with the next one from the ring. Before, nothing restarted D1 unless that instruction was serializing: code in
// the last 11 bytes of a segment stopped the core for good (Doom: DOS/4GW's segment 0090 ends `pop si; pop di;
// leave; retf` 9 bytes before its limit - LEAVE committed, the RETF was never decoded, a pending interrupt waited).
reg         d2_lim;
reg  [3:0]  d2_cnt;                         // (step 3) ... the bytes there (15: 12 or more)
wire        pfc_now = d2_cpf || (d2_pfm && d2_L > d2_cnt);       // (step 3) the instruction is incomplete: C_PFC
// (step 4) the prediction marks of the instruction in D2 (registers): mk at its last byte = predicted taken (the micro-op
// carries PT / PTG); a mark anywhere else, on a prefix, or on a microcoded instruction = a bad prediction (a stale or
// aliased BTB entry): D2 sends nothing and restarts the front end at the instruction (fe_rs, the BTB cleared)
reg  [11:0] d2_mk;
reg         d2_pbad;
reg         d2_lgp;                     // (cslgp) D2: #GP(0) - the fetch passed the CS limit (no bytes)
wire [3:0]  d2_Lm  = d2_L - 4'd1;
wire        mk_last = d2_mk[d2_Lm];
// mk_low = d2_mk & ((1 << d2_Lm) - 1): the marks before the last byte (mk_low_a below: any of them)
// (desk1) an incomplete instruction (C_PFC: its bytes end at a page the fetch could not translate) with a mark on one of
// the bytes it has: the mark is not at its end (that would make it complete), so the prediction was bad - the bytes
// after the mark, and the page the fetch stopped at, are the predicted target's. Before, the C_PFC went out and W
// walked that wrong-path page: Win95's VMM took #PF at C000282C / C0002473 (CR2 = a ring-3 msvcrt target, a jump
// there aliasing the VMM's address in the BTB) -> "fatal exception 0E"; a walk that succeeds but leaves the fetch
// stopped (a supervisor target from ring 3) restarts the same C_PFC for ever: a core that commits nothing.
// mk_have = d2_mk & ((1 << d2_cnt) - 1) (d2_cnt 15: all 12; mk_have_a below: any of them)
// (85 MHz timing) |mk_low and |mk_have from d2_mkp, the prefix-OR of the marks registered with them (d2_mkp[k] =
// |d2_mk[k:0]), one 16:1 select each by d2_L / d2_cnt: the (1 << n) - 1 masks were carry chains in front of bad_now ->
// own_d2 -> emit (the queue's write enable). The tables give exactly the masks' values for every 4-bit n:
//   mk_low:  d2_L 0 (Lm = 15) and 13-15: all marks; 1: none; 2-12: d2_mkp[d2_L - 2]
//   mk_have: d2_cnt 0: none; 1-12: d2_mkp[d2_cnt - 1]; 13-15: all marks
reg  [11:0] d2_mkp;
// (callm) CALL r/m with a memory operand is two micro-ops of the ROM (load, call); it is predicted as the other near jumps are:
// the mark is good, and its last micro-op carries PT / PTG and pushes the return stack
wire        callm   = d2_mc && d2_cm && ~d2_us;
wire [15:0] mklow_t  = { {3{d2_mkp[11]}}, d2_mkp[10:0], 1'b0, d2_mkp[11] };
wire [15:0] mkhave_t = { {3{d2_mkp[11]}}, d2_mkp[11:0], 1'b0 };
wire        mk_low_a  = mklow_t[d2_L];
wire        mk_have_a = mkhave_t[d2_cnt];
function [11:0] pfor12(input [11:0] m);
    integer b;
    begin pfor12[0] = m[0]; for (b = 1; b < 12; b = b + 1) pfor12[b] = pfor12[b-1] | m[b]; end
endfunction
`ifdef CPU586
wire        bad_now = d2_v && (pfc_now ? (d2_pbad || mk_have_a) : (d2_pbad || mk_low_a || (mk_last && ((d2_mc && ~callm) || d2_tr))));
wire        pt_now  = mk_last && (~d2_mc || (callm && f_last)) && ~d2_tr;
`else
wire        bad_now = d2_v && (pfc_now ? (d2_pbad || mk_have_a) : (d2_pbad || mk_low_a || (mk_last && d2_mc && ~callm)));
wire        pt_now  = mk_last && (~d2_mc || (callm && f_last));
`endif
wire        own_d2  = d2_v && (qn == 3'd4 || ser_pend || halted || (d2_mc && ~mc_st && ~pfc_now) || bad_now || fe_rs);
wire        emit    = d2_v && ~own_d2 && ~flush;
reg  [4:0]  fx_rem;                         // (step 5) an x87 instruction's pieces still to go after D2's micro-op
wire        fx_more = fx_rem != 5'd0;
`ifdef CPU586
wire        d2_end  = emit && ((d2_mc ? f_last : (~fx_more && ~d2_tr)) || pfc_now);  // (CPU586: not a trampoline's C_UBR)
`else
wire        d2_end  = emit && ((d2_mc ? f_last : ~fx_more) || pfc_now);      // the instruction's last micro-op goes out
`endif
wire        d2_free = ~d2_v || d2_end;
wire [11:0] cmask   = (12'd1 << cnt[3:0]) - 12'd1;              // (used when cnt < 12)
wire        mk_in   = |(wmk & cmask);
wire        avail   = cnt >= 6'd12 || ((fend || tqf || mka) && cnt != 6'd0 && ~d1_stop);
// ---- build step 3 (memory side): the code fetch stopped at an untranslated page (marker 14, `fpf`) ----
// An instruction taken from the short ring then is checked in D2 (registers: its length against the bytes there):
// incomplete -> a C_PFC micro-op (W walks the page and restarts at the instruction); complete -> it is made
// serializing (D1 stops after a short take; the restart refetches what follows it). An empty ring -> C_PFC.
// (C3h6) ... or the limit marker after a prefix D1 took with a mark (pmk): a stale BTB entry (here a 32-bit PM jump at
// the same bits 22:0) ended on the prefix and sent the fetch to a target past the CS limit - no byte will come, so the
// prefix's instruction never reached D2 and nothing restarted the front end (real mode: Quake's DOS extender, after a
// run had trained the BTB from its 1001xxxx code, `66` at 1B6B:0DFE). The same path as the page marker's: D2 gets
// d2_pbad and restarts the front end at the prefix (a bad prediction, the BTB cleared).
// (cslgp) ... or the limit marker with no bytes before it and no prefix: the fetch went past the CS limit - #GP(0) at
// that EIP (C_EXC), as core 2 (ao486) raises it. Windows 98's VMM sets ring-0 CS's limit to FF000FFF and runs code
// above it on purpose: a RET / JMP there faults and its #GP handler takes over. Without it D1 waited for bytes that
// never come (the Win98 boot / shutdown hang, C3l2d / C3l3d snapshots). A wrong-path target is flushed before W.
wire        d1_pfz  = (fpf || fend) && cnt == 6'd0 && ~d1_stop && d2_free && ~rsx && ~halted && ~evh;
wire        d1_lgp  = fend && ~fpf && ~pmk;           // (cslgp) the limit case of d1_pfz
// ---- end step 3 ----
wire        gop     = ~rsx && avail && isp && ~halted && ~evh;
wire        goi     = ~rsx && avail && ~isp && d2_free && ~halted && ~evh;
assign consume = gop ? 4'd1 : goi ? L : 4'd0;
assign lo_sum  = { 1'b0, c_lo[5:0] } + { 3'd0, consume };

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        { p66, p67, psv, p0f, plk } <= 5'd0; ps <= 3'd0; prep <= 2'd0; pcnt <= 4'd0; e_lo <= 7'h30; e_hi <= 26'h3FF; e_hi1 <= 26'h400; d1_stop <= 1'b0;
        d2_v <= 1'b0; evh <= 1'b0; pmk <= 1'b0;
    end
    else if(rsx) begin
        { p66, p67, psv, p0f, plk } <= 5'd0; ps <= 3'd0; prep <= 2'd0; pcnt <= 4'd0; e_lo <= { 1'b0, rse[5:0] }; e_hi <= rse[31:6]; e_hi1 <= rse[31:6] + 26'd1; d1_stop <= 1'b0;
        pmk <= 1'b0;
        if(flush) begin d2_v <= ev_go; evh <= ev_go; end    // (step 3: an event's routine; D1 waits for the routine's restart)
        else d2_v <= 1'b0;                                  // (step 4: fe_rs drops D2's instruction; cyc: after a redirect
                                                            //  it is the one after the jump)
    end
    else begin
        e_lo <= lo_sum;
        // (at a target: the queue's EIP has no pending carry - the add is on e_hi1 alone, the target's select after it)
        if(wst) begin e_hi <= tq1_eip[31:6]; e_hi1 <= tq1_hi1; end
        else if(e_lo[6]) begin e_hi <= e_hi1; e_hi1 <= e_hi1 + 26'd1; end
        if(gop) begin
            pcnt <= pcnt + 4'd1; if(wmk[0]) pmk <= 1'b1;
            case(w0)
            8'h26: begin psv <= 1'b1; ps <= 3'd0; end
            8'h2E: begin psv <= 1'b1; ps <= 3'd1; end
            8'h36: begin psv <= 1'b1; ps <= 3'd2; end
            8'h3E: begin psv <= 1'b1; ps <= 3'd3; end
            8'h64: begin psv <= 1'b1; ps <= 3'd4; end
            8'h65: begin psv <= 1'b1; ps <= 3'd5; end
            8'h66: p66 <= 1'b1;
            8'h67: p67 <= 1'b1;
            8'hF0: plk <= 1'b1;
            8'hF2: prep <= 2'd2;
            8'hF3: prep <= 2'd3;
            default: p0f <= 1'b1;
            endcase
        end
        if(goi) begin
            { p66, p67, psv, p0f, plk } <= 5'd0; ps <= 3'd0; prep <= 2'd0; pcnt <= 4'd0; pmk <= 1'b0;
            // (step 4: not when the target queue is full or a predicted jump ends in the ring: the bytes up to it are
            //  complete - what follows the jump is another piece of code)
            if(cnt < 6'd12 && ~tqf && ~mk_in) d1_stop <= 1'b1;
        end
        if(d1_pfz) d1_stop <= 1'b1;                                                     // (step 3)
        else if(~goi && d2_v && d2_lim && d2_L <= d2_cnt) d1_stop <= 1'b0;             // (doomfix)
        if(goi || d1_pfz) d2_v <= 1'b1; else if(d2_end) d2_v <= 1'b0;
    end
end
always @(posedge clk) if(gop && pcnt == 4'd0) p_eip <= d1_eip;                   // (winfix: the first prefix's EIP)
always @(posedge clk) if(flush && ev_go) begin                              // (step 3: the event routine - as INT vec)
    d2_cpf <= 1'b0; d2_pfm <= 1'b0; d2_lim <= 1'b0; d2_cnt <= 4'd15; d2_b <= { 80'd0, ev_vec, 8'hCD }; d2_pos <= ev_ret; d2_L <= 4'd0; d2_pc <= 4'd0;
    d2_p66 <= 1'b0; d2_p67 <= 1'b0; d2_psv <= 1'b0; d2_ps <= 3'd0; d2_p0f <= 1'b0; d2_plk <= 1'b0; d2_rep <= 2'd0;
    d2_doff <= 2'd2; d2_dsz <= 3'd0; d2_ioff <= 3'd1;
    d2_mcr <= 1'b1; d2_x32 <= 1'b0; d2_ent <= pe ? `UE_EVP : `UE_INT; d2_us <= 1'b1; d2_cm <= 1'b0; d2_en <= 1'b0; d2_rsu <= rsu; d2_lkb <= 1'b0;
    d2_mk <= 12'd0; d2_mkp <= 12'd0; d2_pbad <= 1'b0; d2_lgp <= 1'b0;
`ifdef CPU586
    d2_tr <= 1'b0;
`endif
end
else if(d1_pfz) begin                                       // (step 3: C_PFC, no instruction bytes)
    d2_cpf <= ~pmk && ~d1_lgp; d2_pfm <= ~pmk && ~d1_lgp; d2_lgp <= d1_lgp; d2_lim <= 1'b0; d2_cnt <= 4'd0; d2_pos <= tqp ? tq1_eip : d1_eip; d2_L <= 4'd0; d2_pc <= tqp ? 4'd0 : pcnt; d2_mcr <= 1'b0; d2_x32 <= 1'b0; d2_lkb <= 1'b0;
    d2_mk <= 12'd0; d2_mkp <= 12'd0; d2_pbad <= pmk; d2_ps0 <= p_eip;
`ifdef CPU586
    d2_tr <= 1'b0;
`endif
    // (winfix) a predicted jump ended on a prefix D1 took (pmk): not C_PFC at the target - a bad prediction, D2's
    // restart at the prefix (BTB cleared)
end
else if(goi) begin
    d2_cpf <= 1'b0; d2_pfm <= fpf; d2_lim <= fend && ~fpf; d2_cnt <= cnt >= 6'd12 ? 4'd15 : cnt[3:0];       // (step 3)
    d2_lgp <= 1'b0; d2_b <= win; d2_pos <= d1_eip; d2_L <= L; d2_pc <= pcnt; d2_mk <= wmk; d2_mkp <= pfor12(wmk); d2_pbad <= pmk; d2_ps0 <= pcnt != 4'd0 ? p_eip : d1_eip;
    d2_p66 <= p66; d2_p67 <= p67; d2_psv <= psv; d2_ps <= ps; d2_p0f <= p0f; d2_plk <= plk; d2_rep <= prep;
    d2_doff <= w0[7:2] == 6'b101000 && ~p0f ? 2'd1 : sibp ? 2'd3 : 2'd2;      // (A0-A3: moffs, read as the immediate)
    d2_dsz <= hm ? dsz : 3'd0;
    d2_ioff <= 3'd1 + mlx;
    d2_mcr <= me[10] || rsu_p; d2_x32 <= x32c && ~rsu_p; d2_us <= 1'b0; d2_mw <= wme; d2_mi <= { p0f, prep, pe, vm, iochk };
    d2_cm <= ~p0f && w0 == 8'hFF && w1[5:3] == 3'd2 && w1[7:6] != 2'b11; d2_en <= ~p0f && w0 == 8'hC8 && w3[4:1] != 4'd0; d2_rsu <= rsu_p; d2_lkb <= plk && !lockok(p0f, w0, w1);
`ifdef CPU586
    d2_tr <= tr1 && ~(plk && !lockok(p0f, w0, w1));
`endif
end
`ifdef CPU586
else if(ubr_go && ubr_t) begin d2_ent <= ubr_a; d2_us <= 1'b1; d2_rsu <= 1'b0; d2_mcr <= 1'b1; end    // (CPU586: a trampoline goes on in microcode)
`else
else if(ubr_go && ubr_t) begin d2_ent <= ubr_a; d2_us <= 1'b1; d2_rsu <= 1'b0; end                                      // (step 3: a taken microcode branch)
`endif

// ---- build step 5 (x87): the piece sequence of an ESC instruction (one micro-op a piece, piece k at EA + its offset) ----
reg  [4:0]  fk;                             // the piece D2 emits
reg  [31:0] fbase;                          // piece 0's displacement (dval)
reg  [6:0]  fxo;                            // the piece's offset from it (at most 108 bytes)
always @(posedge clk or negedge rst_n)
    if(!rst_n) fx_rem <= 5'd0;
    else if(flush) fx_rem <= 5'd0;
    else if(goi) fx_rem <= f1_multi ? f1_n - 5'd1 : 5'd0;
    else if(emit && fx_more) fx_rem <= fx_rem - 5'd1;
// ---- end step 5 ----

//==============================================================================================================
// (step 4) the front-end restart

//==============================================================================================================
// D2: the instruction's parts
//==============================================================================================================
wire [7:0]  o    = d2_b[7:0];
wire [7:0]  m    = d2_b[15:8];
wire [7:0]  sib  = d2_b[23:16];
wire [1:0]  mod  = m[7:6];
wire [2:0]  rgf  = m[5:3];
wire [2:0]  rmf  = m[2:0];
wire        o32  = code32 ^ d2_p66;
wire        x32  = code32 ^ d2_p67;
wire [1:0]  szv  = o32 ? 2'd2 : 2'd1;
wire [1:0]  asz  = x32 ? 2'd2 : 2'd1;
wire [1:0]  ssz  = stack32 ? 2'd2 : 2'd1;
wire [3:0]  bv   = o32 ? 4'd4 : 4'd2;   // operand bytes
wire [31:0] nxt  = d2_pos + { 28'd0, d2_L };
wire [3:0]  ilen = d2_L + d2_pc;
// displacement / immediate
wire [31:0] dwin = d2_doff == 2'd1 ? d2_b[39:8] : d2_doff == 2'd2 ? d2_b[47:16] : d2_b[55:24];
wire [31:0] dval = d2_dsz == 3'd1 ? { {24{dwin[7]}}, dwin[7:0] } : d2_dsz == 3'd2 ? { {16{dwin[15]}}, dwin[15:0] } :
                   d2_dsz == 3'd4 ? dwin : 32'd0;
wire [31:0] iwin = d2_b[{ d2_ioff, 3'b000 } +: 32];
wire [31:0] i8   = { 24'd0, iwin[7:0] };
wire [31:0] i8s  = { {24{iwin[7]}}, iwin[7:0] };
wire [31:0] imv  = o32 ? iwin : { 16'd0, iwin[15:0] };
// branch targets: D2 writes the displacement; the queue's read adds the next EIP (16-bit operand size wraps, T16)
wire [31:0] tg8  = { {24{d2_b[15]}}, d2_b[15:8] };
wire [31:0] tgv  = o32 ? d2_b[39:8] : { {16{d2_b[23]}}, d2_b[23:8] };
// (cyc) D2's redirect: a relative JMP / CALL (EB, E9, E8) that the BTB did not predict (no mark at its end) restarts
// the front end at its target the cycle after D2 sends it (the instruction D2 holds then is dropped); the micro-op
// carries PT + PJ (E checks the target, W trains the BTB as before). A CALL also pushes its return address on F's
// return stack. Target = EIP + length + displacement (one carry chain), 16-bit operand size wraps.
wire        jr_op   = ~d2_p0f && (o == 8'hEB || o == 8'hE9 || o == 8'hE8);
wire [31:0] jr_d    = o[1] ? tg8 : tgv;
wire        jr_e    = ~d2_mc && jr_op && ~mk_last && ~d2_lkb && ~pfc_now && jr_d != 32'd0;  // (a jump to the next
wire        jr_now  = emit && jr_e;                                                          //  instruction: no restart)
wire [31:0] jr_s;
c3_add3 jradd(.a(d2_pos), .b({ 28'd0, d2_L }), .d(jr_d), .s(jr_s));
// (cyc) D2's return stack (8, circular, EIPs): every table CALL D2 sends pushes its next EIP, every RET pops. A RET the
// BTB did not predict restarts the front end at the top (as a JMP above; the micro-op carries PT, PTG = the top). At
// every restart F's return-stack pointer is set to D2's (F's pushes / pops on the wrong path are undone; the entries
// are not), and a redirected CALL writes its return address into F's stack there.
reg  [31:0] dras [0:7];
reg  [2:0]  dsp;
wire [31:0] dras_top = dras[dsp - 3'd1];
assign      ras_sp   = dsp;
wire        call_op = ((~d2_p0f && ~d2_mc && (o == 8'hE8 || (o == 8'hFF && rgf == 3'd2 && mod == 2'b11))) || (callm && f_last)) && ~d2_lkb && ~pfc_now;
wire        ret_op  = ~d2_p0f && ~d2_mc && (o == 8'hC3 || o == 8'hC2) && ~d2_lkb && ~pfc_now;
wire        rr_e    = ret_op && ~mk_last;
wire        rr_now  = emit && rr_e;
always @(posedge clk or negedge rst_n)
    if(!rst_n) dsp <= 3'd0;
    else if(emit && call_op) dsp <= dsp + 3'd1;
    else if(emit && ret_op) dsp <= dsp - 3'd1;
always @(posedge clk) if(emit && call_op) dras[dsp] <= nxt;
always @(posedge clk or negedge rst_n)
    if(!rst_n) begin fe_rs <= 1'b0; fe_bad <= 1'b0; fe_call <= 1'b0; fe_ret <= 1'b0; end
    else begin
        fe_rs   <= (bad_now || jr_now || rr_now) && ~fe_rs && ~flush;
        fe_bad  <= bad_now && ~fe_rs && ~flush;
        fe_call <= jr_now && ~o[0] && ~fe_rs && ~flush;
        fe_ret  <= rr_now && ~fe_rs && ~flush;
        fe_eip  <= jr_now ? (o32 ? jr_s : { 16'd0, jr_s[15:0] }) : rr_now ? dras_top : d2_ps0;     // (winfix: bad -> the first prefix)
        fe_nxt  <= nxt;
    end

// memory operand: base (port X), index (port Y), scale, default segment
reg         mxv, myv, mss;
reg  [2:0]  mrx, mry;
reg  [1:0]  msc;
always @(*) begin
    mxv = 1'b0; myv = 1'b0; mss = 1'b0; mrx = 3'd0; mry = 3'd0; msc = 2'd0;
    if(x32) begin
        if(rmf == 3'd4) begin
            msc = sib[7:6]; myv = sib[5:3] != 3'd4; mry = sib[5:3];
            mxv = ~(sib[2:0] == 3'd5 && mod == 2'b00); mrx = sib[2:0];
        end
        else if(!(mod == 2'b00 && rmf == 3'd5)) begin mxv = 1'b1; mrx = rmf; end
        mss = mxv && (mrx == 3'd4 || mrx == 3'd5);
    end
    else begin
        case(rmf)
        3'd0: begin mxv = 1'b1; mrx = 3'd3; myv = 1'b1; mry = 3'd6; end      // bx+si
        3'd1: begin mxv = 1'b1; mrx = 3'd3; myv = 1'b1; mry = 3'd7; end      // bx+di
        3'd2: begin mxv = 1'b1; mrx = 3'd5; myv = 1'b1; mry = 3'd6; mss = 1'b1; end
        3'd3: begin mxv = 1'b1; mrx = 3'd5; myv = 1'b1; mry = 3'd7; mss = 1'b1; end
        3'd4: begin mxv = 1'b1; mrx = 3'd6; end
        3'd5: begin mxv = 1'b1; mrx = 3'd7; end
        3'd6: if(mod != 2'b00) begin mxv = 1'b1; mrx = 3'd5; mss = 1'b1; end
        default: begin mxv = 1'b1; mrx = 3'd3; end
        endcase
    end
end
wire [2:0]  mseg = d2_psv ? d2_ps : mss ? SS : DS;
wire [31:0] msb  = sbase[{ mseg, 5'd0 } +: 32];
wire [2:0]  sseg = d2_psv ? d2_ps : DS;                  // string source / XLAT segment
wire [31:0] ssrc = sbase[{ sseg, 5'd0 } +: 32];
wire        m16r = ~x32 && (mxv || myv);                 // 16-bit offset arithmetic with registers: A1's two steps
wire [31:0] mdisp = (x32 || m16r) ? dval : { 16'd0, dval[15:0] };     // (+ SB: at the queue's read, or A1's step 2)
wire [31:0] moff  = x32 ? iwin : { 16'd0, iwin[15:0] };
// ---- build step 5 (x87): the instruction's class (fpu_decode), the current piece's displacement and size ----
wire [4:0]  fd_n;
wire [26:0] fd_wm;
wire        fd_load, fd_store, fd_ctrl, fd_ax;
fpu_decode fdec2(.opcode({ o[2:0], m }), .op16(~o32), .n(fd_n), .word_mask(fd_wm), .load(fd_load), .store(fd_store), .ctrl(fd_ctrl), .ax(fd_ax));
wire        fx_mem  = mod != 2'b11 && fd_n != 5'd0;
wire        fx_wrd  = fd_wm[fk];
reg         fz;                             // (16-bit offsets without registers: the running offset wraps at 64K)
wire [31:0] fsum    = fbase + { 25'd0, fxo };                  // (registers only; the wrap: fz)
wire [31:0] fx_disp = fk == 5'd0 ? mdisp : { fz ? 16'd0 : fsum[31:16], fsum[15:0] };
wire [6:0]  fx_inc  = fx_wrd ? 7'd2 : 7'd4;
wire        fx_wild = mod != 2'b11 && ((o[2:0] == 3'd1 && (rgf == 3'd4 || rgf == 3'd5)) || (o[2:0] == 3'd5 && rgf == 3'd4));
always @(posedge clk)
    if(goi || flush) fk <= 5'd0;
    else if(emit && fx_more) begin
        fk <= fk + 5'd1;
        if(fk == 5'd0) begin fbase <= dval; fxo <= fx_inc; fz <= ~(x32 || m16r); end
        else fxo <= fxo + fx_inc;
    end
// ---- end step 5 ----
wire [31:0] ssb   = sbase[{ SS, 5'd0 } +: 32];
wire [31:0] esb   = sbase[{ ES, 5'd0 } +: 32];
`ifdef CPU586
wire [31:0] crv   = rgf == 3'd4 ? { 29'd0, cr4_tsd, 2'd0 } : rgf == 3'd0 ? cr0 : rgf == 3'd2 ? cr2 : cr3;   // (CPU586: CR4)
`else
wire [31:0] crv   = rgf == 3'd0 ? cr0 : rgf == 3'd2 ? cr2 : cr3;
`endif
wire [15:0] fsel  = o32 ? d2_b[55:40] : d2_b[39:24];      // far pointer selector
wire [31:0] foff  = o32 ? d2_b[39:8] : { 16'd0, d2_b[23:8] };
wire [15:0] cssel = sels[16 +: 16];
// the instruction's segment register (POP / MOV Sreg, LxS)
wire [2:0]  isreg = d2_p0f ? (o == 8'hA1 || o == 8'hB4 ? FS : o == 8'hB2 ? SS : GS) :
                    o == 8'h8E ? rgf : o == 8'hC4 ? ES : o == 8'hC5 ? DS : { 1'b0, o[4:3] };

// byte operation (for MOVZX / MOVSX: a byte source)
function bytop(input of, input [7:0] op);
    casez({ of, op })
    9'b0_00???0?0, 9'b0_00???100, 9'h080, 9'h082, 9'h084, 9'h086, 9'h088, 9'h08A, 9'h0A0, 9'h0A2, 9'h0A8,
    9'b0_10110???, 9'h0C0, 9'h0C6, 9'h0D0, 9'h0D2, 9'h0E4, 9'h0E6, 9'h0EC, 9'h0EE, 9'h0F6, 9'h0FE,
    9'h06C, 9'h06E, 9'h0A4, 9'h0A6, 9'h0AA, 9'h0AC, 9'h0AE,
    9'b1_1001????, 9'h1B6, 9'h1BE, 9'h1B0, 9'h1C0: bytop = 1'b1;
    default: bytop = 1'b0;
    endcase
endfunction
wire        byt = bytop(d2_p0f, o);
wire [3:0]  el  = byt ? 4'd1 : bv;      // string element bytes

//==============================================================================================================
// D2: the table (one micro-op)
//==============================================================================================================
reg  [`UW-1:0] u;
reg  [1:0]  osz;

// negated byte counts (1 / 2 / 4 / 8) as constants: no subtractor on D2's way to the queue
function [17:0] neg18(input [3:0] n);
    case(n) 4'd1: neg18 = 18'h3FFFF; 4'd2: neg18 = 18'h3FFFE; 4'd4: neg18 = 18'h3FFFC; default: neg18 = 18'h3FFF8; endcase
endfunction
function [31:0] neg32(input [3:0] n); neg32 = { {14{1'b1}}, neg18(n) }; endfunction
task memop(input [1:0] kind, input [3:0] len);
    begin
        u[`U_MEM] = kind; u[`U_MLEN] = len;
        u[`U_XV] = mxv; u[`U_RX] = { 1'b0, mrx }; u[`U_YV] = myv; u[`U_RY] = { 1'b0, mry }; u[`U_SC] = msc;
        u[`U_A16] = m16r; u[`U_DISP] = mdisp; u[`U_SB] = msb; u[`U_SEG] = mseg; u[`U_SCK] = 1'b1;
    end
endtask
// the stack: push (dir 0) / pop (dir 1) of `n` bytes, ESP stepped by `step` (pop: n + RET's immediate)
task stackop(input pop, input [3:0] n, input [17:0] step);
    begin
        u[`U_MEM] = pop ? `M_LD : `M_ST; u[`U_MLEN] = n; u[`U_XV] = 1'b1; u[`U_RX] = 4'd4;
        u[`U_SPW] = 1'b1; u[`U_SPR] = 4'd4; u[`U_SPD] = pop ? step : neg18(step[3:0]);
        u[`U_A16] = ~stack32; u[`U_SB] = ssb; u[`U_SEG] = SS; u[`U_SCK] = 1'b1;
        u[`U_DISP] = pop ? 32'd0 : neg32(n);
    end
endtask
// (quake) also clears what an earlier decode of the instruction set: C_UD raises #UD only with U_OP = 0 (c3_exec), so a
// LOCK #UD after a full decode (step 3) committed instead (silently dropped on the board; "NOT BUILT YET" in sim)
task ud;
    begin u[`U_CLS] = `C_UD; u[`U_SER] = 1'b1; u[`U_IMM] = { 15'd0, d2_p0f, o, m };
          u[`U_OP] = 5'd0; u[`U_MEM] = `M_NONE; u[`U_WR] = 1'b0; u[`U_SPW] = 1'b0; u[`U_FW] = 1'b0; end
endtask
// register operands: ModR/M rm / reg fields as registers of the operation's size
wire [3:0]  rmR = byt ? { 2'b00, rmf[1:0] } : { 1'b0, rmf };
wire        rmH = byt && rmf[2];
wire [3:0]  rgR = byt ? { 2'b00, rgf[1:0] } : { 1'b0, rgf };
wire        rgH = byt && rgf[2];
task dst(input [3:0] r, input h);   // destination (also operand A: a partial write keeps the rest)
    begin u[`U_RD] = r; u[`U_RDH] = h; u[`U_WR] = 1'b1; u[`U_RA] = r; u[`U_RAH] = h; u[`U_RAV] = 1'b1; end
endtask
task srca(input [3:0] r, input h);
    begin u[`U_RA] = r; u[`U_RAH] = h; u[`U_RAV] = 1'b1; end
endtask
task srcb(input [3:0] r, input h);
    begin u[`U_RB] = r; u[`U_RBH] = h; u[`U_RBV] = 1'b1; u[`U_BSEL] = `B_REG; end
endtask
task early(input xv, input [3:0] rx, input yv, input [3:0] ry, input eyi);   // computable in A1 (32-bit only)
    if(osz == 2'd2) begin u[`U_ERL] = 1'b1; u[`U_XV] = xv; u[`U_RX] = rx; u[`U_YV] = yv; u[`U_RY] = ry; u[`U_EYI] = eyi; end
endtask
task slow(input [4:0] op);
    begin u[`U_CLS] = `C_SLOW; u[`U_OP] = op; u[`U_FW] = 1'b1; end
endtask

reg         ser;
always @(*) begin
    u = {`UW{1'b0}};
    u[`U_NXT] = nxt; u[`U_ILEN] = ilen; u[`U_LAST] = 1'b1; u[`U_T16] = ~o32; u[`U_PM] = pe;
    osz = szv;
    casez({ d2_p0f, o })
    // ALU r/m, r and r, r/m
    9'b0_00???0??: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = { 2'b00, o[5:3] }; u[`U_FW] = 1'b1;
        if(mod == 2'b11) begin
            if(o[1]) begin dst(rgR, rgH); srcb(rmR, rmH); early(1'b1, rgR, 1'b1, rmR, 1'b0); end
            else     begin dst(rmR, rmH); srcb(rgR, rgH); early(1'b1, rmR, 1'b1, rgR, 1'b0); end
            if(o[5:3] == 3'd7) u[`U_WR] = 1'b0;
            if(o[5:3] == 3'd2 || o[5:3] == 3'd3 || o[5:3] == 3'd7) u[`U_ERL] = 1'b0;     // (ADC / SBB need flags)
        end
        else if(o[1]) begin
            dst(rgR, rgH); u[`U_BSEL] = `B_MEM; memop(`M_LD, byt ? 4'd1 : bv);
            if(o[5:3] == 3'd7) u[`U_WR] = 1'b0;
        end
        else begin
            u[`U_AMEM] = 1'b1; srcb(rgR, rgH); memop(o[5:3] == 3'd7 ? `M_LD : `M_RMW, byt ? 4'd1 : bv);
        end
    end
    // ALU AL / eAX, imm
    9'b0_00???10?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = { 2'b00, o[5:3] }; u[`U_FW] = 1'b1;
        dst(4'd0, 1'b0); u[`U_BSEL] = `B_IMM; u[`U_IMM] = byt ? i8 : imv;
        if(o[5:3] == 3'd7) u[`U_WR] = 1'b0;
        if(o[5:3] != 3'd2 && o[5:3] != 3'd3 && o[5:3] != 3'd7) early(1'b1, 4'd0, 1'b0, 4'd0, 1'b1);
    end
    // PUSH Sreg / POP Sreg (microcode), DAA DAS AAA AAS
    9'b0_000??110: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = { 16'd0, sels[{ o[4:3], 4'd0 } +: 16] };
        stackop(1'b0, bv, { 14'd0, bv });
    end
    9'b0_00100111, 9'b0_00101111: begin u[`U_SZ] = 2'd0; slow(o[3] ? `A_DAS : `A_DAA); dst(4'd0, 1'b0); end
    9'b0_00110111, 9'b0_00111111: begin u[`U_SZ] = 2'd1; slow(o[3] ? `A_AAS : `A_AAA); dst(4'd0, 1'b0); end
    // group 1: ALU r/m, imm
    9'b0_100000??: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = { 2'b00, rgf }; u[`U_FW] = 1'b1;
        u[`U_BSEL] = `B_IMM; u[`U_IMM] = (o == 8'h81) ? imv : (o == 8'h83) ? i8s : i8;
        if(mod == 2'b11) begin
            dst(rmR, rmH);
            if(rgf == 3'd7) u[`U_WR] = 1'b0;
            if(rgf != 3'd2 && rgf != 3'd3 && rgf != 3'd7) early(1'b1, rmR, 1'b0, 4'd0, 1'b1);
        end
        else begin u[`U_AMEM] = 1'b1; memop(rgf == 3'd7 ? `M_LD : `M_RMW, byt ? 4'd1 : bv); end
    end
    // TEST r/m, r
    9'b0_1000010?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = `A_AND; u[`U_FW] = 1'b1; srcb(rgR, rgH);
        if(mod == 2'b11) srca(rmR, rmH);
        else begin u[`U_AMEM] = 1'b1; memop(`M_LD, byt ? 4'd1 : bv); end
    end
    // TEST AL / eAX, imm
    9'b0_1010100?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = `A_AND; u[`U_FW] = 1'b1; srca(4'd0, 1'b0);
        u[`U_BSEL] = `B_IMM; u[`U_IMM] = byt ? i8 : imv;
    end
    // group 3: TEST / NOT / NEG r/m (MUL / DIV: microcode)
    9'b0_1111011?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU;
        case(rgf)
        3'd0, 3'd1: begin
            u[`U_OP] = `A_AND; u[`U_FW] = 1'b1; u[`U_BSEL] = `B_IMM; u[`U_IMM] = byt ? i8 : imv;
            if(mod == 2'b11) srca(rmR, rmH); else begin u[`U_AMEM] = 1'b1; memop(`M_LD, byt ? 4'd1 : bv); end
        end
        3'd2, 3'd3: begin
            u[`U_OP] = rgf[0] ? `A_NEG : `A_NOT; u[`U_FW] = rgf[0];
            if(mod == 2'b11) dst(rmR, rmH); else begin u[`U_AMEM] = 1'b1; memop(`M_RMW, byt ? 4'd1 : bv); end
        end
        default: ud;
        endcase
    end
    // INC / DEC r
    9'b0_0100????: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_ALU; u[`U_OP] = o[3] ? `A_DEC : `A_INC; u[`U_FW] = 1'b1;
        dst({ 1'b0, o[2:0] }, 1'b0); early(1'b1, { 1'b0, o[2:0] }, 1'b0, 4'd0, 1'b1); u[`U_IMM] = 32'd1;
    end
    // group 4 / 5
    9'b0_1111111?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        case(rgf)
        3'd0, 3'd1: begin
            u[`U_CLS] = `C_ALU; u[`U_OP] = rgf[0] ? `A_DEC : `A_INC; u[`U_FW] = 1'b1; u[`U_IMM] = 32'd1;
            if(mod == 2'b11) begin dst(rmR, rmH); early(1'b1, rmR, 1'b0, 4'd0, 1'b1); end
            else begin u[`U_AMEM] = 1'b1; memop(`M_RMW, byt ? 4'd1 : bv); end
        end
        3'd2: if(~byt && mod == 2'b11) begin       // CALL r (CALL [m]: microcode)
            u[`U_CLS] = `C_CALL; u[`U_OP] = 5'd1; srcb({ 1'b0, rmf }, 1'b0); stackop(1'b0, bv, { 14'd0, bv });
        end else ud;
        3'd4: if(~byt) begin                        // JMP r/m
            u[`U_CLS] = `C_JMP; u[`U_OP] = 5'd1;
            if(mod == 2'b11) srcb({ 1'b0, rmf }, 1'b0); else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, bv); end
        end else ud;
        3'd6: if(~byt && mod == 2'b11) begin       // PUSH r (PUSH [m]: microcode)
            u[`U_CLS] = `C_MOV; srcb({ 1'b0, rmf }, 1'b0); stackop(1'b0, bv, { 14'd0, bv });
        end else ud;
        default: ud;
        endcase
    end
    // MOV r/m, r
    9'b0_1000100?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_MOV; srcb(rgR, rgH);
        if(mod == 2'b11) begin dst(rmR, rmH); early(1'b1, rgR, 1'b0, 4'd0, 1'b0); end
        else memop(`M_ST, byt ? 4'd1 : bv);
    end
    // MOV r, r/m
    9'b0_1000101?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_MOV; dst(rgR, rgH);
        if(mod == 2'b11) begin srcb(rmR, rmH); early(1'b1, rmR, 1'b0, 4'd0, 1'b0); end
        else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, byt ? 4'd1 : bv); end
    end
    // MOV r/m, imm
    9'b0_1100011?: if(rgf == 3'd0) begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_MOV;
        u[`U_BSEL] = `B_IMM; u[`U_IMM] = byt ? i8 : imv;
        if(mod == 2'b11) begin dst(rmR, rmH); early(1'b0, 4'd0, 1'b0, 4'd0, 1'b1); end
        else memop(`M_ST, byt ? 4'd1 : bv);
    end else ud;
    // MOV r8, imm8 / MOV r, imm
    9'b0_10110???: begin
        osz = 2'd0; u[`U_SZ] = 2'd0; u[`U_CLS] = `C_MOV; dst({ 2'b00, o[1:0] }, o[2]);
        u[`U_BSEL] = `B_IMM; u[`U_IMM] = i8;
    end
    9'b0_10111???: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; dst({ 1'b0, o[2:0] }, 1'b0); u[`U_BSEL] = `B_IMM; u[`U_IMM] = imv;
        early(1'b0, 4'd0, 1'b0, 4'd0, 1'b1);
    end
    // MOV AL / eAX, moffs and back
    9'b0_101000??: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_MOV;
        u[`U_MLEN] = byt ? 4'd1 : bv; u[`U_DISP] = moff; u[`U_SB] = ssrc; u[`U_SEG] = sseg; u[`U_SCK] = 1'b1;
        if(o[1]) begin srcb(4'd0, 1'b0); u[`U_MEM] = `M_ST; end
        else begin dst(4'd0, 1'b0); u[`U_BSEL] = `B_MEM; u[`U_MEM] = `M_LD; end
    end
    // MOV r/m, Sreg
    9'b0_10001100: if(rgf <= 3'd5) begin
        u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = { 16'd0, sels[{ rgf, 4'd0 } +: 16] };
        if(mod == 2'b11) begin u[`U_SZ] = szv; dst({ 1'b0, rmf }, 1'b0); end
        else begin u[`U_SZ] = 2'd1; memop(`M_ST, 4'd2); end
    end else ud;
    // MOV Sreg, r (MOV Sreg, [m]: microcode; MOV CS: #UD)
    9'b0_10001110: if(rgf <= 3'd5 && rgf != CS && mod == 2'b11) begin
        u[`U_CLS] = `C_MOVSR; u[`U_SR] = rgf; u[`U_SZ] = 2'd1; srcb({ 1'b0, rmf }, 1'b0); u[`U_SER] = 1'b1;
        if(vm) u[`U_OP] = 5'd4;                 // (step 3) V86 mode: selector * 16
        else if(pe) begin
            u[`U_MEM] = `M_LD; u[`U_MLEN] = 4'd8; u[`U_BIG] = 1'b1;
            u[`U_XV] = 1'b1; u[`U_RX] = { 1'b0, rmf }; u[`U_XM] = 1'b1; u[`U_DISP] = gdtr_base;
        end
    end else ud;
    // LEA
    9'b0_10001101: if(mod != 2'b11) begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_LEA; dst({ 1'b0, rgf }, 1'b0);
        u[`U_XV] = mxv; u[`U_RX] = { 1'b0, mrx }; u[`U_YV] = myv; u[`U_RY] = { 1'b0, mry }; u[`U_SC] = msc;
        u[`U_A16] = ~x32; u[`U_DISP] = (x32 || m16r) ? dval : { 16'd0, dval[15:0] };
        // (cyc) early in A1 when it is an add of two parts: base + displacement, or base + index (scale 1, no
        // displacement bytes) - the early ALU's adder (A1 takes the displacement from DISP for C_LEA); E computes it
        // again from the address (three parts: E only)
        if(x32 && mxv && (~myv || (msc == 2'd0 && d2_dsz == 3'd0))) early(1'b1, { 1'b0, mrx }, myv, { 1'b0, mry }, ~myv);
    end else ud;
    // POP r/m (register form; memory: microcode)
    9'b0_10001111: if(mod == 2'b11 && rgf == 3'd0) begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; dst({ 1'b0, rmf }, 1'b0); u[`U_BSEL] = `B_MEM; stackop(1'b1, bv, { 14'd0, bv });
        if(rmf == 3'd4) u[`U_SPW] = 1'b0;
    end else ud;
    // MOVZX / MOVSX
    9'b1_1011?11?: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOVX; u[`U_SSZ] = { 1'b0, o[0] }; u[`U_SX] = o[3]; dst({ 1'b0, rgf }, 1'b0);
        if(mod == 2'b11) begin
            if(o[0]) srcb({ 1'b0, rmf }, 1'b0); else srcb({ 2'b00, rmf[1:0] }, rmf[2]);
        end
        else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, o[0] ? 4'd2 : 4'd1); end
    end
    // CBW / CWDE, CWD / CDQ
    9'b0_10011000: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOVX; u[`U_SSZ] = o32 ? 2'd1 : 2'd0; u[`U_SX] = 1'b1; dst(4'd0, 1'b0); srcb(4'd0, 1'b0);
    end
    9'b0_10011001: begin u[`U_SZ] = szv; u[`U_CLS] = `C_SIGN; dst(4'd2, 1'b0); srcb(4'd0, 1'b0); end
    // WAIT / FWAIT: with CR0.MP and TS #NM (step 3), else a C_FPU micro-op (step 5: W waits / #MF, c3_fpu)
    9'b0_10011011: if(cr0[1] && cr0[3]) begin u[`U_CLS] = `C_EXC; u[`U_SER] = 1'b1; u[`U_IMM] = 32'd7; end   // (step 3) #NM
                   else begin u[`U_CLS] = `C_FPU; u[`U_IMM] = 32'h0002_0000; end
    // ESC with CR0.EM or TS: #NM (a fault, step 3); else (step 5) one C_FPU micro-op a memory piece (piece 0 carries the
    // START; register forms: one), see C_FPU in c3_defs.vh
    9'b0_11011???: if(cr0[2] || cr0[3]) begin u[`U_CLS] = `C_EXC; u[`U_SER] = 1'b1; u[`U_IMM] = 32'd7; end
                   else begin
                       u[`U_CLS] = `C_FPU; u[`U_LAST] = ~fx_more;
                       u[`U_IMM] = { 11'd0, fd_store, fx_wrd, fx_wild, 1'b0, ~fd_ctrl, fd_ax, fx_mem && fd_store, fx_mem && fd_load,
                                     fk == 5'd0, ~o32, o[2:0], m };
                       if(fx_mem) begin memop((fd_load ? `M_LD : `M_ST), (fx_wrd ? 4'd2 : 4'd4)); u[`U_DISP] = fx_disp; end
                       if(fd_ax) begin u[`U_SZ] = 2'd1; u[`U_WR] = 1'b1; u[`U_RD] = 4'd0; end
                   end
    // PUSHF / POPF / SAHF / LAHF
    9'b0_10011100: begin u[`U_SZ] = szv; u[`U_CLS] = `C_RDFL; stackop(1'b0, bv, { 14'd0, bv }); end
    9'b0_10011101: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_WRFL; u[`U_OP] = o32 ? 5'd2 : 5'd1; u[`U_BSEL] = `B_MEM; u[`U_SER] = 1'b1;
        stackop(1'b1, bv, { 14'd0, bv });
    end
    9'b0_10011110: begin u[`U_SZ] = 2'd0; u[`U_CLS] = `C_WRFL; u[`U_OP] = 5'd0; srcb(4'd0, 1'b1); end
    9'b0_10011111: begin u[`U_SZ] = 2'd0; u[`U_CLS] = `C_RDFL; dst(4'd0, 1'b1); end
    // PUSH r / POP r / PUSH imm
    9'b0_01010???: begin u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; srcb({ 1'b0, o[2:0] }, 1'b0); stackop(1'b0, bv, { 14'd0, bv }); end
    9'b0_01011???: begin
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; dst({ 1'b0, o[2:0] }, 1'b0); u[`U_BSEL] = `B_MEM; stackop(1'b1, bv, { 14'd0, bv });
        if(o[2:0] == 3'd4) u[`U_SPW] = 1'b0;     // POP ESP: the loaded value is the new ESP
    end
    9'b0_01101000: begin u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = imv; stackop(1'b0, bv, { 14'd0, bv }); end
    9'b0_01101010: begin u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = i8s; stackop(1'b0, bv, { 14'd0, bv }); end
    9'b1_1010?000: begin                        // PUSH FS / GS
        u[`U_SZ] = szv; u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = { 16'd0, sels[{ o[3] ? GS : FS, 4'd0 } +: 16] };
        stackop(1'b0, bv, { 14'd0, bv });
    end
    // jumps, calls, returns, loops
    9'b0_0111????: begin u[`U_CLS] = `C_JCC; u[`U_CC] = o[3:0]; u[`U_TGT] = tg8; end
    9'b1_1000????: begin u[`U_CLS] = `C_JCC; u[`U_CC] = o[3:0]; u[`U_TGT] = tgv; end
    9'b0_11101011: begin u[`U_CLS] = `C_JMP; u[`U_TGT] = tg8; end
    9'b0_11101001: begin u[`U_CLS] = `C_JMP; u[`U_TGT] = tgv; end
    9'b0_11101000: begin u[`U_SZ] = szv; u[`U_CLS] = `C_CALL; u[`U_TGT] = tgv; stackop(1'b0, bv, { 14'd0, bv }); end
    9'b0_11000011: begin u[`U_SZ] = szv; u[`U_CLS] = `C_RET; stackop(1'b1, bv, { 14'd0, bv }); end
    9'b0_11000010: begin u[`U_SZ] = szv; u[`U_CLS] = `C_RET; stackop(1'b1, bv, { 14'd0, bv } + { 2'd0, d2_b[23:8] }); end
    9'b0_111000??: begin                        // LOOPNE LOOPE LOOP JCXZ
        u[`U_CLS] = `C_LOOP; u[`U_SZ] = asz; u[`U_C16] = ~x32; u[`U_TGT] = tg8; u[`U_OP] = `A_DEC;
        u[`U_XC] = o[1:0] == 2'd0 ? `X_LOOPNE : o[1:0] == 2'd1 ? `X_LOOPE : o[1:0] == 2'd2 ? `X_LOOP : `X_ZERO;
        if(o[1:0] == 2'd3) srca(4'd1, 1'b0); else dst(4'd1, 1'b0);
    end
    9'b0_11101010: begin                        // JMP ptr16:16 / ptr16:32
        u[`U_CLS] = `C_FARJ; u[`U_IMM] = { 16'd0, fsel }; u[`U_TGT] = foff; u[`U_SER] = 1'b1;
        if(vm) u[`U_OP] = 5'd7;                 // (step 3) V86 mode: real-style CS
        else if(pe) begin u[`U_MEM] = `M_LD; u[`U_MLEN] = 4'd8; u[`U_BIG] = 1'b1; u[`U_DISP] = { 16'd0, fsel & 16'hFFF8 }; u[`U_SB] = gdtr_base; end
    end
    // shifts / rotates (RCL / RCR: the slow unit)
    9'b0_1100000?, 9'b0_110100??: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz;
        u[`U_CLS] = `C_ALU; u[`U_OP] = rgf == 3'd6 ? 5'd16 : rgf == 3'd7 ? 5'd18 : 5'd12 + { 2'd0, rgf }; u[`U_FW] = 1'b1;
        if(rgf == 3'd2 || rgf == 3'd3) u[`U_CLS] = `C_SLOW;
        u[`U_IMM] = o[4] ? 32'd1 : i8;
        if(o[4] && o[1]) begin u[`U_CCL] = 1'b1; srcb(4'd1, 1'b0); end
        if(mod == 2'b11) dst(rmR, rmH); else begin u[`U_AMEM] = 1'b1; memop(`M_RMW, byt ? 4'd1 : bv); end
    end
    // SHLD / SHRD r/m, r, imm8
    9'b1_1010?10?: begin
        u[`U_SZ] = szv; slow(o[3] ? `A_SHRD : `A_SHLD); srcb({ 1'b0, rgf }, 1'b0);
        u[`U_IMM] = i8;                         // (the CL forms: microcode)
        if(mod == 2'b11) dst({ 1'b0, rmf }, 1'b0); else begin u[`U_AMEM] = 1'b1; memop(`M_RMW, bv); end
    end
    // BT / BTS / BTR / BTC r, r (memory: microcode) and r/m, imm8
    9'b1_101??011: begin
        u[`U_SZ] = szv; slow(`A_BT + { 3'd0, o[4:3] }); srcb({ 1'b0, rgf }, 1'b0);
        if(o[4:3] == 2'd0) srca({ 1'b0, rmf }, 1'b0); else dst({ 1'b0, rmf }, 1'b0);
    end
    9'b1_10111010: if(rgf[2]) begin
        u[`U_SZ] = szv; slow(`A_BT + { 3'd0, rgf[1:0] }); u[`U_BSEL] = `B_IMM; u[`U_IMM] = i8 & (o32 ? 32'd31 : 32'd15);
        if(mod == 2'b11) begin if(rgf[1:0] == 2'd0) srca({ 1'b0, rmf }, 1'b0); else dst({ 1'b0, rmf }, 1'b0); end
        else begin u[`U_AMEM] = 1'b1; memop(rgf[1:0] == 2'd0 ? `M_LD : `M_RMW, bv); end
    end else ud;
    // BSF / BSR, BSWAP
    9'b1_1011110?: begin
        u[`U_SZ] = szv; slow(o[0] ? `A_BSR : `A_BSF); dst({ 1'b0, rgf }, 1'b0);
        if(mod == 2'b11) srcb({ 1'b0, rmf }, 1'b0); else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, bv); end
    end
    9'b1_11001???: begin u[`U_SZ] = 2'd2; slow(`A_BSWAP); u[`U_FW] = 1'b0; dst({ 1'b0, o[2:0] }, 1'b0); end
    // IMUL r, r/m, imm and IMUL r, r/m
    9'b0_011010?1: begin
        u[`U_SZ] = szv; u[`U_SSZ] = szv; u[`U_CLS] = `C_MUL; u[`U_OP] = 5'd1; u[`U_FW] = 1'b1; dst({ 1'b0, rgf }, 1'b0);
        u[`U_IMM] = o[1] ? i8s : imv;
        if(mod == 2'b11) srcb({ 1'b0, rmf }, 1'b0); else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, bv); end
    end
    9'b1_10101111: begin
        u[`U_SZ] = szv; u[`U_SSZ] = szv; u[`U_CLS] = `C_MUL; u[`U_OP] = 5'd0; u[`U_FW] = 1'b1; dst({ 1'b0, rgf }, 1'b0);
        if(mod == 2'b11) srcb({ 1'b0, rmf }, 1'b0); else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, bv); end
    end
    // AAM / AAD, SALC (XLAT: microcode)
    9'b0_11010100: begin u[`U_SZ] = 2'd0; u[`U_SSZ] = 2'd1; u[`U_CLS] = `C_DIV; u[`U_OP] = 5'd2; u[`U_FW] = 1'b1; dst(4'd0, 1'b0);
                         u[`U_BSEL] = `B_IMM; u[`U_IMM] = i8; end
    9'b0_11010101: begin u[`U_SZ] = 2'd1; u[`U_SSZ] = 2'd1; u[`U_CLS] = `C_MUL; u[`U_OP] = 5'd4; u[`U_FW] = 1'b1; dst(4'd0, 1'b0);
                         u[`U_BSEL] = `B_IMM; u[`U_IMM] = i8; end
    9'b0_11010110: begin u[`U_SZ] = 2'd0; u[`U_CLS] = `C_SALC; dst(4'd0, 1'b0); end
    // SETcc
    9'b1_1001????: begin
        osz = 2'd0; u[`U_SZ] = 2'd0; u[`U_CLS] = `C_SETCC; u[`U_CC] = o[3:0];
        if(mod == 2'b11) dst(rmR, rmH); else memop(`M_ST, 4'd1);
    end
    // STOS / LODS (REP: microcode)
    9'b0_1010101?, 9'b0_1010110?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_MOV;
        u[`U_MEM] = o[2] ? `M_LD : `M_ST; u[`U_MLEN] = el; u[`U_XV] = 1'b1; u[`U_RX] = o[2] ? 4'd6 : 4'd7;
        u[`U_SPW] = 1'b1; u[`U_SPR] = u[`U_RX]; u[`U_SPD] = ddf ? neg18(el) : { 14'd0, el };
        u[`U_A16] = ~x32; u[`U_SB] = o[2] ? ssrc : esb; u[`U_SEG] = o[2] ? sseg : ES; u[`U_SCK] = 1'b1;
        if(o[2]) begin dst(4'd0, 1'b0); u[`U_BSEL] = `B_MEM; end else srcb(4'd0, 1'b0);
    end
    // flags, NOP, HLT
    9'b0_10010000: u[`U_CLS] = `C_NOP;
    // (cyc) XCHG r32, r32 / XCHG eAX, r32: RD = B (E, a MOV), and the other register = X + 0 by the register step (A1)
    9'b0_10000111, 9'b0_10010???: if(o32 && (o[4] || mod == 2'b11)) begin
        u[`U_SZ] = 2'd2; u[`U_CLS] = `C_MOV;
        if(o[4]) begin dst(4'd0, 1'b0); srcb({ 1'b0, o[2:0] }, 1'b0); u[`U_RX] = 4'd0; u[`U_SPR] = { 1'b0, o[2:0] }; end
        else     begin dst(rmR, 1'b0); srcb(rgR, 1'b0); u[`U_RX] = rmR; u[`U_SPR] = rgR; end
        u[`U_XV] = 1'b1; u[`U_SPW] = 1'b1; u[`U_SPD] = 18'd0; u[`U_A16] = 1'b0;
        u[`U_ERL] = 1'b1; u[`U_YV] = 1'b1; u[`U_RY] = u[`U_SPR];        // early: the result is Y (the other register)
    end else ud;
    9'b0_11111000: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_CLC; end
    9'b0_11111001: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_STC; end
    9'b0_11110101: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_CMC; end
    9'b0_11111100: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_CLD; end
    9'b0_11111101: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_STD; end
    9'b0_11111010: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_CLI; end
    9'b0_11111011: begin u[`U_CLS] = `C_FLAG; u[`U_OP] = `F_STI; end
    9'b0_11110100: begin u[`U_CLS] = `C_HLT; u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1; end
    // INT3 / INT n in protected mode (step 3): W raises the event (a trap: it pushes NXT); real mode: microcode
    9'b0_1100110?: begin u[`U_CLS] = `C_EXC; u[`U_SER] = 1'b1; u[`U_IMM] = { 15'd0, o[0], 7'd0, 1'b1, o[0] ? d2_b[15:8] : 8'd3 }; end   // (lar4: error-code bit 0 marks INT n, CD)
    // OUT / IN
    9'b0_1110011?, 9'b0_1110111?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_OUT; srca(4'd0, 1'b0);
        if(o[3]) begin u[`U_OP] = 5'd1; srcb(4'd2, 1'b0); end else u[`U_IMM] = i8;
    end
    9'b0_1110010?, 9'b0_1110110?: begin
        osz = byt ? 2'd0 : szv; u[`U_SZ] = osz; u[`U_CLS] = `C_IN; dst(4'd0, 1'b0);
        if(o[3]) begin u[`U_OP] = 5'd1; srcb(4'd2, 1'b0); end else u[`U_IMM] = i8;
    end
    // LGDT / LIDT
    9'b1_00000001: if((rgf == 3'd2 || rgf == 3'd3) && mod != 2'b11) begin
        u[`U_CLS] = `C_LGDT; u[`U_OP] = { 4'd0, rgf[0] }; u[`U_SZ] = szv; u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1;
        memop(`M_LD, 4'd6); u[`U_BIG] = 1'b1;
    end
    else if(rgf == 3'd7 && mod != 2'b11) begin                  // INVLPG m (step 3: the address, no access)
        u[`U_CLS] = `C_INVLPG; u[`U_SER] = 1'b1; memop(`M_NONE, 4'd0); u[`U_PRV] = 1'b1;
    end
    else if(rgf == 3'd4) begin                                  // (step 3) SMSW
        u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = cr0;
        if(mod == 2'b11) begin u[`U_SZ] = szv; dst(rmR, 1'b0); end
        else begin u[`U_SZ] = 2'd1; memop(`M_ST, 4'd2); end
    end
    else if(rgf == 3'd6) begin                                  // (step 3) LMSW
        u[`U_SZ] = 2'd1; u[`U_CLS] = `C_MOVCR; u[`U_OP] = 5'd3; u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1;
        if(mod == 2'b11) srcb(rmR, 1'b0); else begin u[`U_BSEL] = `B_MEM; memop(`M_LD, 4'd2); end
    end else ud;
    // INVD / WBINVD (step 3: W's cache-clear request)
    9'b1_0000100?: begin u[`U_CLS] = `C_INVLPG; u[`U_OP] = 5'd1; u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1; end
    // (step 3) SLDT / STR (protected mode); LLDT LTR VERR VERW: microcode (D1)
    9'b1_00000000: if(pe && ~vm && rgf[2:1] == 2'b00) begin
        u[`U_CLS] = `C_MOV; u[`U_BSEL] = `B_IMM; u[`U_IMM] = { 16'd0, rgf[0] ? tr_sel : ldtr_sel };
        if(mod == 2'b11) begin u[`U_SZ] = szv; dst(rmR, 1'b0); end
        else begin u[`U_SZ] = 2'd1; memop(`M_ST, 4'd2); end
    end else ud;
    // (step 3) CLTS
    9'b1_00000110: begin u[`U_CLS] = `C_MOVCR; u[`U_OP] = 5'd2; u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1; end
    // (step 3) MOV r32, DRn / MOV DRn, r32
    9'b1_00100001: begin
        u[`U_SZ] = 2'd2; u[`U_CLS] = `C_MOV; dst({ 1'b0, rmf }, 1'b0); u[`U_BSEL] = `B_IMM; u[`U_PRV] = 1'b1;
        u[`U_IMM] = rgf[2] ? (rgf[0] ? drs[160 +: 32] : drs[128 +: 32]) : drs[{ rgf[1:0], 5'd0 } +: 32];
    end
    9'b1_00100011: begin
        u[`U_SZ] = 2'd2; u[`U_CLS] = `C_MOVCR; u[`U_OP] = 5'd1; u[`U_SR] = rgf; srcb({ 1'b0, rmf }, 1'b0);
        u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1;
    end
    // MOV r32, CRn / MOV CRn, r32
`ifdef CPU586
    9'b1_00100000: if(rgf == 3'd0 || rgf == 3'd2 || rgf == 3'd3 || rgf == 3'd4) begin      // (CPU586: CR4)
`else
    9'b1_00100000: if(rgf == 3'd0 || rgf == 3'd2 || rgf == 3'd3) begin
`endif
        u[`U_SZ] = 2'd2; u[`U_CLS] = `C_MOV; dst({ 1'b0, rmf }, 1'b0); u[`U_BSEL] = `B_IMM; u[`U_IMM] = crv; u[`U_PRV] = 1'b1;
    end else ud;
`ifdef CPU586
    9'b1_00100010: if(rgf == 3'd0 || rgf == 3'd2 || rgf == 3'd3 || rgf == 3'd4) begin      // (CPU586: CR4; E: #GP(0) on bits but TSD)
`else
    9'b1_00100010: if(rgf == 3'd0 || rgf == 3'd2 || rgf == 3'd3) begin
`endif
        u[`U_SZ] = 2'd2; u[`U_CLS] = `C_MOVCR; u[`U_SR] = rgf; srcb({ 1'b0, rmf }, 1'b0); u[`U_SER] = 1'b1; u[`U_PRV] = 1'b1;
    end else ud;
`ifdef CPU586
    // (CPU586) RDTSC / RDMSR / WRMSR, CMPXCHG8B m64: the trampoline (tr1) - an always-taken C_UBR (OP 12) to the routine,
    // serializing as UBRs are, not the instruction's end; when it commits D2 goes on at the routine (d2_mcr)
    9'b1_0011000?, 9'b1_00110010: begin
        u[`U_CLS] = `C_UBR; u[`U_OP] = 5'd12; u[`U_SZ] = 2'd2; u[`U_SER] = 1'b1; u[`U_LAST] = 1'b0;
        u[`U_IMM] = { 22'd0, o[1] ? `UE_RDMSR : o[0] ? `UE_RDTSC : `UE_WRMSR };
    end
    9'b1_11000111: if(mod != 2'b11 && rgf == 3'd1) begin
        u[`U_CLS] = `C_UBR; u[`U_OP] = 5'd12; u[`U_SZ] = 2'd2; u[`U_SER] = 1'b1; u[`U_LAST] = 1'b0;
        u[`U_IMM] = { 22'd0, `UE_CX8 };
    end else ud;
`endif
    default: ud;
    endcase
    if(d2_lkb) ud;                              // (step 3) LOCK on anything but a read-modify-write of memory: #UD
    // ---- step 3 (memory side): the code translation missed (see D1) ----
    if(d2_lgp) begin                            // (cslgp) #GP(0) at the instruction (C_EXC IMM: error pushed, vector 13)
        u = {`UW{1'b0}}; u[`U_CLS] = `C_EXC; u[`U_SER] = 1'b1; u[`U_IMM] = 32'h0000_020D; u[`U_NXT] = d2_pos; u[`U_ILEN] = d2_pc;
        u[`U_PM] = pe; u[`U_LAST] = 1'b1;
    end
    else if(d2_cpf || (d2_pfm && d2_L > d2_cnt)) begin
        u = {`UW{1'b0}}; u[`U_CLS] = `C_PFC; u[`U_SER] = 1'b1; u[`U_NXT] = d2_pos; u[`U_ILEN] = d2_pc; u[`U_PM] = pe; u[`U_LAST] = 1'b1;
    end
    // (quake) on the instruction's last micro-op only (as the microcode path, below): an x87 instruction's pieces are
    // several table micro-ops, and a serializing restart after the first (at the next instruction) dropped the others
    else if(d2_pfm && d2_cnt != 4'd15 && u[`U_LAST]) u[`U_SER] = 1'b1;
    // (cyc) no restart after these (W lets D2 go on): the fetched bytes do not depend on what they change
    u[`U_SOFT] = u[`U_SER] && ~d2_pfm && ~d1_stop && ~d2_lkb &&
                 ((u[`U_CLS] == `C_MOVSR && u[`U_SR] != 3'd1 && u[`U_SR] != 3'd2) ||
                  (u[`U_CLS] == `C_WRFL && (u[`U_OP] == 5'd1 || u[`U_OP] == 5'd2)));
    // ---- end step 3 ----
    ser = u[`U_SER];
end

//==============================================================================================================
// D2: the microcode sequencer and the word's expansion
//==============================================================================================================
reg  [8:0]  ivt0;                       // the real-mode vector's address (IDTR base + 4 * vector), registered in
reg  [31:0] ivt_a, ivt_a2, mdn, mdn2;         // the routine's first cycle; the EA's displacement + operand bytes (EAN)
wire        f_jmp = rq[`UF_JMP], f_rpt = rq[`UF_RPT];
wire [7:0]  vecn  = o == 8'hCC ? 8'd3 : o == 8'hCE ? 8'd4 : d2_b[15:8];
wire        loopb = f_jmp || (f_rpt && mc_cnt > 5'd1);
wire [15:0] rcn = rq[`UF_CNST];             // (step 3) the word's constant (SYSV's select)
`ifdef CPU586
// (CPU586) SYSV 8: TSC[31:0], and D2 latches TSC[63:32] as it sends that word; SYSV 9: the latched half - EDX:EAX are
// one cycle's count (no tear at a low-half wrap)
reg  [31:0] tsc_hs;
always @(posedge clk) if(emit && d2_mc && rq[`UF_IMM] == 4'd10 && rcn[3] && ~rcn[0]) tsc_hs <= tsc[63:32];
`endif
wire [10:0] d2_me  = ment(d2_mi[5], d2_mw[7:0], d2_mw[15:8], d2_mw[23:16], d2_mi[4:3], d2_mi[2], d2_mi[1], d2_mi[0]);
assign      d2_ent0 = d2_me[9:0];
// synthesis translate_off
reg  [9:0]  ent0_x;                     // the entry as it was, looked up in D1
always @(posedge clk) begin
    if(goi) begin ent0_x <= me[9:0]; end
    if(rom_en && ~mc_st && ~d2_rsu && ~d2_us && d2_ent0 !== ent0_x) $display("[c3] ERROR %0t entry %h %h", $time, d2_ent0, ent0_x);
    if(rst_n && d2_v && d2_mcr && ~d2_us && (d2_cm !== (ent0_x == `UE_CALLM) || d2_en !== (ent0_x == `UE_ENTERN)))
        $display("[c3] ERROR %0t entry flags %b %b, %h", $time, d2_cm, d2_en, ent0_x);
end
// synthesis translate_on
wire [9:0]  rom_a = ~mc_st ? (d2_rsu ? rsu_a0 : d2_us ? d2_ent : d2_ent0) : loopb ? rq[`UF_NXT] : mc_a + 10'd1;
wire        rom_en = d2_v && d2_mc && (~mc_st || emit);
c3_urom urom(.clk(clk), .en(rom_en), .addr(rom_a), .q(rq));
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin mc_st <= 1'b0; ddf <= 1'b0; end
    else if(flush) begin mc_st <= 1'b0; ddf <= df; end
    else if(fe_rs) mc_st <= 1'b0;
    else begin
        if(goi || (ubr_go && ubr_t)) mc_st <= 1'b0; else if(d2_v && d2_mc) mc_st <= 1'b1;
        if(emit && ~d2_mc && o == 8'hFC && ~d2_p0f) ddf <= 1'b0;
        if(emit && ~d2_mc && o == 8'hFD && ~d2_p0f) ddf <= 1'b1;
    end
end
wire [31:0] mdn_s  = mdisp + { 28'd0, bv };
`ifdef CPU586
wire [31:0] mdn2_s = mdisp + ((d2_p0f && o == 8'hC7) ? 32'd4 : 32'd2);     // (CPU586) CMPXCHG8B's high dword: EA + 4
`else
wire [31:0] mdn2_s = mdisp + 32'd2;
`endif
always @(posedge clk) begin
    if(rom_en) mc_a <= rom_a;
    if(d2_v && d2_mc && ~mc_st) begin
        mc_cnt <= d2_b[28:24] - 5'd1; ent_l <= 8'd0 - { 4'd0, bv }; pspd <= { 14'd0, bv } + { 2'd0, d2_b[23:8] };
        ivt_a  <= idtr_base + (pe ? { 21'd0, vecn, 3'b000 } : { 22'd0, vecn, 2'b00 });    // (protected mode: 8-byte gates;
        ivt_a2 <= idtr_base + (pe ? { 21'd0, vecn, 3'b100 } : { 22'd0, vecn, 2'b10 });    //  the second half at +4)
        // (cyc: one 32-bit add, the 16-bit wrap a mask after it - one carry chain, not two)
        mdn    <= mdn_s & { {16{x32 || m16r}}, 16'hFFFF };
        mdn2   <= mdn2_s & { {16{x32 || m16r}}, 16'hFFFF };
    end
    else if(emit && f_rpt && mc_cnt > 5'd1) begin mc_cnt <= mc_cnt - 5'd1; ent_l <= ent_l - { 4'd0, bv }; end
end

// a register code -> { register, high byte } (byte registers for an 8-bit micro-op)
function [4:0] rmap(input [4:0] c, input b8);
    case(c)
    5'd16:   rmap = b8 ? { 2'b00, rgf[1:0], rgf[2] } : { 1'b0, rgf, 1'b0 };
    5'd17:   rmap = b8 ? { 2'b00, rmf[1:0], rmf[2] } : { 1'b0, rmf, 1'b0 };
    5'd18:   rmap = { 1'b0, o[2:0], 1'b0 };
    5'd19:   rmap = 5'b0000_1;
    default: rmap = { c[3:0], 1'b0 };
    endcase
endfunction
function [3:0] nby(input [1:0] s); nby = s == 2'd0 ? 4'd1 : s == 2'd1 ? 4'd2 : 4'd4; endfunction
reg  [`UW-1:0] x;
reg  [1:0]  xs;
reg  [3:0]  xn;
reg  [4:0]  rdm, ram, rbm;
always @(*) begin
    x = {`UW{1'b0}};
    x[`U_NXT] = nxt; x[`U_ILEN] = ilen; x[`U_T16] = ~o32; x[`U_PM] = pe; x[`U_C16] = ~x32;
    case(rq[`UF_SZ])
    3'd0: xs = 2'd0;
    3'd1: xs = 2'd1;
    3'd2: xs = 2'd2;
    3'd3: xs = byt ? 2'd0 : szv;
    3'd4: xs = szv;
    3'd5: xs = asz;
    default: xs = ssz;
    endcase
    xn = nby(xs);
    x[`U_CLS] = rq[`UF_CLS]; x[`U_OP] = rq[`UF_OP]; x[`U_SZ] = xs;
    x[`U_SSZ] = xs == 2'd0 ? 2'd1 : xs;                     // (MUL / DIV: the write size; 8 bits write AX)
    if(rq[`UF_CLS] == `C_WRFL && o32 && rq[`UF_OP] == 5'd1) x[`U_OP] = 5'd2;        // (IRETD: POPF 32)
    if(rq[`UF_CLS] == `C_WRFL && o32 && rq[`UF_OP] == 5'd4) x[`U_OP] = 5'd5;        // (step 3: IRETD, protected mode)
    if(rq[`UF_CLS] == `C_MOVX) begin x[`U_SSZ] = szv; x[`U_SX] = 1'b1; end    // (the operand, sign-extended)
    if(rq[`UF_CLS] == `C_SLOW && rq[`UF_OP] == 5'd25) x[`U_OP] = `A_BT + { 3'd0, o[4:3] };
    if(rq[`UF_CLS] == `C_SLOW && rq[`UF_OP] == `A_SHLD) x[`U_OP] = o[3] ? `A_SHRD : `A_SHLD;
    x[`U_SX] = rq[`UF_SX];
    rdm = rmap(rq[`UF_RD], xs == 2'd0); ram = rmap(rq[`UF_RA], xs == 2'd0); rbm = rmap(rq[`UF_RB], xs == 2'd0);
    x[`U_RD] = rdm[4:1]; x[`U_RDH] = rdm[0]; x[`U_WR] = rq[`UF_WR];
    x[`U_RA] = ram[4:1]; x[`U_RAH] = ram[0]; x[`U_RAV] = rq[`UF_RAV];
    x[`U_RB] = rbm[4:1]; x[`U_RBH] = rbm[0]; x[`U_RBV] = rq[`UF_RBV];
    x[`U_BSEL] = rq[`UF_BSEL]; x[`U_AMEM] = rq[`UF_AMEM];
    x[`U_FW] = rq[`UF_FW]; x[`U_CC] = rq[`UF_CC]; x[`U_XC] = rq[`UF_XC]; x[`U_SDB] = rq[`UF_SDB];
    x[`U_SR] = rq[`UF_SRS] ? isreg : rq[`UF_SR];
    x[`U_SER] = rq[`UF_SER]; x[`U_LAST] = rq[`UF_LAST];
    x[`U_SYS] = rq[`UF_AM] == 4'd7 || rq[`UF_AM] == 4'd10 || rq[`UF_AM] == 4'd13 ||        // (step 3) supervisor accesses
                rq[`UF_SUP];        // (faultrs) an inner stack's micro-ops only - not a same-level far CALL / INT's frame
                                    //  (the whole routine was: U = 0 in #PF's error code, no U/S, R/W checks at CPL 3)
    x[`U_UA] = mc_a; x[`U_MC] = ~d2_en;       // (step 3: ENTER's copy loop counts in D2 - not restartable)
    case(rq[`UF_IMM])
    4'd0:    x[`U_IMM] = { 16'd0, rq[`UF_CNST] };
    4'd1:    x[`U_IMM] = byt ? i8 : imv;
    4'd2:    x[`U_IMM] = nxt;
    4'd3:    x[`U_IMM] = { 16'd0, cssel };
    4'd4:    x[`U_IMM] = { 16'd0, d2_b[23:8] };
    4'd5:    x[`U_IMM] = o32 ? 32'd5 : 32'd4;
    4'd6:    x[`U_IMM] = { 16'd0, fsel };
`ifdef CPU586
    4'd10:   if(rcn[3]) x[`U_IMM] = rcn[0] ? tsc_hs : tsc[31:0];          // (CPU586) SYSV 8 / 9: the TSC
             else case(rcn[2:0])
`else
    4'd10:   case(rcn[2:0])                         // (step 3) SYSV: GDTR / IDTR limit, base (16-bit: 24 bits),
`endif
             3'd0: x[`U_IMM] = { 16'd0, gdtr_limit };            //  SS's base
             3'd1: x[`U_IMM] = o32 ? gdtr_base : { 8'd0, gdtr_base[23:0] };
             3'd2: x[`U_IMM] = { 16'd0, idtr_limit };
             3'd4: x[`U_IMM] = sbase[64 +: 32];
             3'd5: x[`U_IMM] = tr_base;
             3'd6: x[`U_IMM] = { 16'd0, tr_sel };
             default: x[`U_IMM] = o32 ? idtr_base : { 8'd0, idtr_base[23:0] };
             endcase
    4'd7:    x[`U_IMM] = { 24'd0, vecn };                   // (step 3) VEC: INT's / the event's vector
    4'd8:    x[`U_IMM] = { 16'd0, ev_err };                 // (step 3) ERR: the event's error code
    default: x[`U_IMM] = { 16'd0, sels[{ rq[`UF_SR], 4'd0 } +: 16] };    // (step 3) SSEL: segment register SR's selector
    endcase
    if(rq[`UF_CLS] == `C_UBR) x[`U_IMM] = { 22'd0, rq[`UF_NXT] };    // (step 3) the branch target
    if(rq[`UF_CLS] == `C_FARJ && (rq[`UF_OP] == 5'd2 || (rq[`UF_OP] == 5'd6 && rq[`UF_SZ] == 3'd2))) x[`U_T16] = 1'b0;
    if(rq[`UF_CLS] == `C_FARJ && rq[`UF_OP] == 5'd4) x[`U_T16] = 1'b1;
    if(rq[`UF_CLS] == `C_FARJ) x[`U_TGT] = foff;
    // (step 3) V86 mode: segment loads as selector * 16 (OP 4), far transfers real-style (FARJ 0 -> 7, 1 -> 5)
    if(vm && rq[`UF_CLS] == `C_MOVSR && rq[`UF_OP] == 5'd0) x[`U_OP] = 5'd4;
    if(vm && rq[`UF_CLS] == `C_FARJ && rq[`UF_OP] == 5'd0) x[`U_OP] = 5'd7;
    if(vm && rq[`UF_CLS] == `C_FARJ && rq[`UF_OP] == 5'd1) x[`U_OP] = 5'd5;
    if(d2_pfm && d2_cnt != 4'd15 && rq[`UF_LAST]) x[`U_SER] = 1'b1;      // (step 3: complete, before an untranslated page)
    // early results (32-bit register micro-ops)
    if(rq[`UF_ERL] && xs == 2'd2) begin
        x[`U_ERL] = 1'b1;
        if(rq[`UF_CLS] == `C_MOV) begin x[`U_XV] = 1'b1; x[`U_RX] = rbm[4:1]; end
        else begin x[`U_XV] = 1'b1; x[`U_RX] = ram[4:1]; x[`U_EYI] = rq[`UF_BSEL] == `B_IMM; x[`U_YV] = rq[`UF_BSEL] == `B_REG; x[`U_RY] = rbm[4:1]; end
    end
    // memory
    x[`U_MEM] = rq[`UF_MEM];
    case(rq[`UF_MLEN])
    3'd0:    x[`U_MLEN] = xn;
    3'd1:    x[`U_MLEN] = 4'd2;
    3'd2:    begin x[`U_MLEN] = 4'd8; x[`U_BIG] = 1'b1; end
    3'd3:    x[`U_MLEN] = 4'd4;
    default: x[`U_MLEN] = el;
    endcase
    case(rq[`UF_AM])
    4'd1, 4'd2, 4'd14: begin                // EA, EA + operand bytes, EA + 2 (step 3: SGDT / SIDT)
        x[`U_XV] = mxv; x[`U_RX] = { 1'b0, mrx }; x[`U_YV] = myv; x[`U_RY] = { 1'b0, mry }; x[`U_SC] = msc;
        x[`U_A16] = m16r; x[`U_DISP] = rq[`UF_AM] == 4'd2 ? mdn : rq[`UF_AM] == 4'd14 ? mdn2 : mdisp; x[`U_SB] = msb;
        x[`U_SEG] = mseg; x[`U_SCK] = 1'b1;
        if(rq[`UF_CLS] == `C_LEA) begin x[`U_A16] = ~x32; x[`U_DISP] = (x32 || m16r) ? dval : { 16'd0, dval[15:0] }; x[`U_SB] = 32'd0; end
    end
    4'd3, 4'd4, 4'd11: begin                // PUSH, POP, STEP
        x[`U_XV] = 1'b1; x[`U_RX] = 4'd4; x[`U_SPW] = 1'b1; x[`U_SPR] = 4'd4; x[`U_A16] = ~stack32; x[`U_SB] = ssb; x[`U_SEG] = SS; x[`U_SCK] = 1'b1;
        x[`U_SPD] = rq[`UF_AM] == 4'd3 ? neg18(xn) : rq[`UF_POPI] ? pspd : { 14'd0, xn };
        x[`U_DISP] = rq[`UF_AM] == 4'd3 ? neg32(xn) : 32'd0;
    end
    4'd5, 4'd6: begin                       // string source / destination
        x[`U_XV] = 1'b1; x[`U_RX] = rq[`UF_AM] == 4'd5 ? 4'd6 : 4'd7; x[`U_SPW] = 1'b1; x[`U_SPR] = x[`U_RX];
        x[`U_SPD] = ddf ? neg18(el) : { 14'd0, el };
        x[`U_A16] = ~x32; x[`U_SB] = rq[`UF_AM] == 4'd5 ? ssrc : esb;
        x[`U_SEG] = rq[`UF_AM] == 4'd5 ? sseg : ES; x[`U_SCK] = 1'b1;
    end
    4'd7: x[`U_DISP] = rq[`UF_CNST] == 16'd2 ? ivt_a2 : ivt_a;       // the real-mode vector table (linear)
    4'd8: begin                             // ENTER: [eBP - i * size] (stack address size)
        x[`U_XV] = 1'b1; x[`U_RX] = 4'd5; x[`U_A16] = ~stack32; x[`U_SB] = ssb; x[`U_SEG] = SS; x[`U_SCK] = 1'b1;
        x[`U_DISP] = ent_d;
    end
    4'd9: begin                             // BT* m, r: T1 + T0 * operand bytes
        x[`U_XV] = 1'b1; x[`U_RX] = `R_T1; x[`U_YV] = 1'b1; x[`U_RY] = `R_T0; x[`U_SC] = o32 ? 2'd2 : 2'd1;
        x[`U_A16] = ~x32; x[`U_SB] = msb; x[`U_SEG] = mseg; x[`U_SCK] = 1'b1;
    end
    4'd12: begin                            // XLAT: seg:[eBX + T0]
        x[`U_XV] = 1'b1; x[`U_RX] = 4'd3; x[`U_YV] = 1'b1; x[`U_RY] = `R_T0; x[`U_A16] = ~x32; x[`U_SB] = ssrc; x[`U_SEG] = sseg; x[`U_SCK] = 1'b1;
    end
    4'd13: begin                            // (step 3) LIN: a linear address, base register + CNST (WR ? RA : RD)
        x[`U_XV] = 1'b1; x[`U_RX] = rq[`UF_WR] ? ram[4:1] : rdm[4:1]; x[`U_DISP] = { 16'd0, rq[`UF_CNST] };
    end
    4'd10: if(pe && !vm) begin              // a descriptor (protected mode)
        x[`U_MEM] = `M_LD; x[`U_MLEN] = 4'd8; x[`U_BIG] = 1'b1;
        if(rq[`UF_BSEL] == `B_IMM) begin x[`U_DISP] = { 16'd0, fsel & 16'hFFF8 }; x[`U_SB] = gdtr_base; end
        else begin x[`U_XV] = 1'b1; x[`U_RX] = rbm[4:1]; x[`U_XM] = 1'b1; x[`U_DISP] = gdtr_base; end
    end
    default: ;
    endcase
    if(rq[`UF_AM] == 4'd11) x[`U_MEM] = `M_NONE;
    if(rq[`UF_EVE] && ~ev_herr) begin x[`U_CLS] = `C_NOP; x[`U_MEM] = `M_NONE; x[`U_SPW] = 1'b0; x[`U_XV] = 1'b0; end   // (step 3)
    // (cyc) a routine's last micro-op loading DS / ES / FS / GS (MOV sreg in protected mode, POP sreg): no restart
    x[`U_SOFT] = x[`U_SER] && x[`U_LAST] && ~d2_pfm && ~d1_stop && ~d2_rsu && ~d2_us &&
                 x[`U_CLS] == `C_MOVSR && x[`U_SR] != 3'd1 && x[`U_SR] != 3'd2;
end
wire _unused_iv = &{ 1'b0, ivt0, 1'b0 };

//==============================================================================================================
// the micro-op queue (4 entries)
//==============================================================================================================
reg  [1:0]  qw, qr;
// (C_TBL: the table's micro-op; a LOCK prefix where it is not allowed: the table's #UD, then D2 waits for the flush)
wire [`UW-1:0] uo0 = (d2_mc && ~pfc_now && rq[`UF_CLS] != `C_TBL && ~d2_lkb) ? x : u;
// (step 4) a predicted-taken instruction (one micro-op from the table): PT, PTG = D2's target queue head
// (desk1) an x87 instruction of several pieces: on its last piece only (PT on an earlier one: E saw a non-jump PT and
// restarted at NXT - the rest of the instruction was lost; and the target queue was popped once a piece)
wire        pt_e = pt_now && ~pfc_now && ~fx_more;
wire [`UW-1:0] uo  = { uo0[`U_SCK], uo0[`U_SEG], uo0[`U_SOFT], jr_e, pt_e ? tq2_eip : rr_e ? dras_top : 32'd0, pt_e || jr_e || rr_e, uo0[`U_PT-1:0] };
assign tq2_pop = emit && pt_e;
// (cyc) the taken-jump history as D2 sees it: a predicted-taken micro-op or D2's own redirect shifts in two bits of
// the jump's last byte (the same bits as F and E: the PHT index of the next jumps)
wire [3:0]  gh_end = nxt[3:0] - 4'd1;
always @(posedge clk or negedge rst_n)
    if(!rst_n) gh_d <= 6'd0;
    else if(flush) gh_d <= gh_e;
    else if(emit && (pt_e || jr_e || rr_e)) gh_d <= { gh_d[3:0], gh_end[1:0] ^ gh_end[3:2] };
// (85 MHz timing) the queue in two halves, each written on its own copy of emit (one emit net drove ~420 LUT RAM
// write enables)
(* keep = "true" *) wire emit_q0 = d2_v && ~own_d2 && ~flush;
(* keep = "true" *) wire emit_q1 = d2_v && ~own_d2 && ~flush;
localparam QH = `UW / 2;
reg  [QH-1:0]     q0 [0:3];
reg  [`UW-QH-1:0] q1 [0:3];
always @(posedge clk) if(emit_q0) q0[qw] <= uo[QH-1:0];
always @(posedge clk) if(emit_q1) q1[qw] <= uo[`UW-1:QH];
assign q_head = { q1[qr], q0[qr] };
assign q_any  = qn != 3'd0;
assign d_idle = ~d2_v && qn == 3'd0;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin qw <= 2'd0; qr <= 2'd0; qn <= 3'd0; ser_pend <= 1'b0; end
    else if(flush) begin qw <= 2'd0; qr <= 2'd0; qn <= 3'd0; ser_pend <= 1'b0; end
    else begin
        if(emit) qw <= qw + 2'd1;
        if(q_pop) qr <= qr + 2'd1;
        qn <= qn + { 2'd0, emit } - { 2'd0, q_pop };
        if(emit && uo[`U_SER]) ser_pend <= 1'b1;
        else if(ubr_go) ser_pend <= 1'b0;
    end
end

`ifdef DEBUG_SNAP
// (C3h6, snapshot dword 53) D1 / D2: the ring's bytes, the fetch's end markers, D1's stop / prefix state, D2's waits
// (fetch hang: now in the hardware too - it was simulation-only)
always @(posedge clk)
    dg_dc <= { cnt, fend, fpf, tqf, mka, d1_stop, pmk, pcnt, d2_v, own_d2, bad_now, d2_lim, d2_L, d2_cnt,
               ser_pend, qn == 3'd4, evh, fe_rs };
`endif
// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c3fe") && (flush || (~fe_rs && (bad_now || jr_now || rr_now))))
    $display("[c3 FE] %0t %s eip %h", $time, flush ? "W flush" : bad_now ? "bad" : jr_now ? "jr" : "rr", d2_pos);
always @(posedge clk) if(rst_n && $test$plusargs("c3dec") && emit)
    $display("[c3 D2] %0t eip %h len %0d op %h %h cls %0d mem %0d %s%0d", $time, d2_pos - { 28'd0, d2_pc }, ilen, o, m, uo[`U_CLS], uo[`U_MEM],
             d2_mc ? "uc " : "", mc_a);
always @(posedge clk) if(rst_n && $test$plusargs("c3d1") && cnt != 6'd0 && ~goi && ~gop)
    $display("[c3 D1] %0t wait: cnt %0d tqf %b fend %b stop %b d2v %b own_d2 %b bad %b isp %b halt %b evh %b rsx %b", $time, cnt, tqf, fend,
             d1_stop, d2_v, own_d2, bad_now, isp, halted, evh, rsx);
// (quake) a bad prediction on a prefix whose restart differs from the pre-winfix one (target - prefixes): the cases
// fa6c249 fixed - each was an unchecked restart into wrong code before it
always @(posedge clk) if(rst_n && bad_now && d2_pbad && ~fe_rs && ~flush && d2_ps0 != d2_pos - { 28'd0, d2_pc })
    $display("[c3 pfxbad] %0t restart %h (pre-fix: %h) pc %0d", $time, d2_ps0, d2_pos - { 28'd0, d2_pc }, d2_pc);
// synthesis translate_on
wire _unused = &{ 1'b0, d2_rep, d2_plk, w2, 1'b0 };
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) isp the old way (w0's compares) whenever the ring has a byte
wire        isp_o = ~p0f && (w0 == 8'h26 || w0 == 8'h2E || w0 == 8'h36 || w0 == 8'h3E || w0 == 8'h64 || w0 == 8'h65 ||
                             w0 == 8'h66 || w0 == 8'h67 || w0 == 8'hF0 || w0 == 8'hF2 || w0 == 8'hF3 || w0 == 8'h0F);
integer t85_np = 0;
always @(negedge clk) if (rst_n && cnt != 6'd0 && isp !== isp_o && t85_np < 20) begin
    t85_np = t85_np + 1;
    $display("[t85] ERROR c3_decode isp %b, old %b (w0 %h) at %0t", isp, isp_o, w0, $time);
end
// synthesis translate_on
`endif
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) |mk_low / |mk_have the old way (the (1 << n) - 1 masks), whenever D2 holds an instruction
wire [11:0] mk_low_o  = d2_mk & ((12'd1 << d2_Lm) - 12'd1);
wire [11:0] mk_have_o = d2_mk & ((12'd1 << d2_cnt) - 12'd1);
integer t85_n = 0;
always @(negedge clk) if (rst_n && d2_v && (mk_low_a !== |mk_low_o || mk_have_a !== |mk_have_o || d2_mkp !== pfor12(d2_mk)) && t85_n < 20) begin
    t85_n = t85_n + 1;
    $display("[t85] ERROR c3_decode marks: low %b / %b, have %b / %b (L %0d cnt %0d mk %h) at %0t", mk_low_a, |mk_low_o,
             mk_have_a, |mk_have_o, d2_L, d2_cnt, d2_mk, $time);
end
// synthesis translate_on
`endif
endmodule
