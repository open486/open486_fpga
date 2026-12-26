// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_defs.vh: core 3's micro-op record and its codes (docs/CORE3_PIPELINE.md section 10a). Included by every
// core 3 module (the include guard keeps the macros defined once per compilation unit).
`ifndef C3_DEFS_VH
`define C3_DEFS_VH
// the x87 FPU's crossings (c3_fpu): two-flop synchronizers when it has its own clock (FPU_OLD: fpu.v in clk_fpu; a
// simulation's C3_FPCLK); else fpu3 runs on the CPU's clock and one register a crossing does
`ifdef FPU_OLD
`define C3_FPU_ASYNC
`endif
`ifdef C3_FPCLK
`define C3_FPU_ASYNC
`endif
// FPU3N on the CPU's clock: c3_fpx drives fpu3n directly (start / opcode / the first load piece from the CF head, the
// store pieces' acknowledge combinational), and the crossings take no register
`ifdef FPU3N
`ifndef C3_FPU_ASYNC
`define C3_FPX_DIRECT
`endif
`endif
// A micro-op is one `UW`-bit vector; the same layout from the micro-op queue to W (stages carry the fields they
// use; synthesis drops the rest). Registers are 4-bit numbers: 0-7 the general registers, 8-15 the microcode
// temporaries T0-T7. Fields:
//   CLS class, OP ALU function / sub-kind, SZ operand size (0 = 8, 1 = 16, 2 = 32), SSZ MOVZX / MOVSX source size
//   (C_MUL / C_DIV: the write size), SX sign-extend, RD / RDH / WR destination register (RDH: AH..BH), RA / RAH / RAV
//   operand A register (the destination's old value when the write is partial), RB / RBH / RBV operand B register,
//   BSEL operand B source (B_REG, B_IMM, B_MEM), AMEM operand A is the loaded value (read-modify-write), RX / XV
//   base register (A1's port X), RY / YV index register (port Y), SC scale, XM port X masked to a selector's table
//   offset, A16 16-bit address arithmetic (two A1 cycles: the offset, then the segment base), MEM access (M_NONE /
//   M_LD / M_ST / M_RMW), MLEN its length in bytes, SPW the micro-op also steps register SPR (X + SPD, computed in
//   A1: ESP for the stack, ESI / EDI for strings), ERL its result can be computed in A1 (early), EYI early operand 2
//   is IMM (else port Y), FW writes the flags, CC condition, LAST the instruction's last micro-op, SER serializing
//   (the front end restarts after it commits), SR segment / control register number, ILEN instruction length, T16
//   16-bit branch target (wrap), CCL shift count from CL (operand B), BIG load of more than 4 bytes, PM protected
//   mode (segment loads read a descriptor), XC the exit / loop check (C_STR, C_LOOP), C16 the count is CX, YB port Y
//   is a byte (XLAT: AL), SDB store data is operand B (not the result), DISP displacement (+ segment base when
//   A16 = 0), SB segment base (A16), IMM immediate, TGT branch target, NXT the next instruction's EIP.
`define U_CLS   5:0
`define U_OP    10:6
`define U_SZ    12:11
`define U_SSZ   14:13
`define U_SX    15
`define U_RD    19:16
`define U_RDH   20
`define U_WR    21
`define U_RA    25:22
`define U_RAH   26
`define U_RAV   27
`define U_RB    31:28
`define U_RBH   32
`define U_RBV   33
`define U_BSEL  35:34
`define U_AMEM  36
`define U_RX    40:37
`define U_XV    41
`define U_RY    45:42
`define U_YV    46
`define U_SC    48:47
`define U_XM    49
`define U_A16   50
`define U_MEM   52:51
`define U_MLEN  56:53
`define U_SPW   57
`define U_SPR   61:58
`define U_SPD   79:62
`define U_SPDS  79
`define U_ERL   80
`define U_EYI   81
`define U_FW    82
`define U_CC    86:83
`define U_LAST  87
`define U_SER   88
`define U_SR    91:89
`define U_ILEN  95:92
`define U_T16   96
`define U_CCL   97
`define U_BIG   98
`define U_PM    99
`define U_XC    102:100
`define U_C16   103
`define U_YB    104
`define U_SDB   105
`define U_DISP  137:106
`define U_SB    169:138
`define U_IMM   201:170
`define U_TGT   233:202
`define U_NXT   265:234
`define U_PRV   266      // (step 3) privileged: CPL 0 only (else #GP(0))
`define U_UA    276:267  // (step 3) a microcoded micro-op's ROM address (a walk restarts there)
`define U_MC    277      // ... it is microcoded (U_UA valid)
`define U_SYS   278      // (step 3) a system access (LIN / IVT / DESC): a supervisor one at CPL 3
`define U_PT    279      // (step 4) the front end predicted a jump after this instruction (to PTG): E checks it
`define U_PTG   311:280  // (step 4) ... the predicted next EIP
`define U_PJ    312      // (cyc) ... PT, and the front end went on at the jump's own target (TGT): D2's redirect of a
                         // relative JMP / CALL the BTB did not predict (PTG unused)
`define U_SOFT  313      // (cyc) a serializing micro-op after which D2 goes on without a restart (MOV to DS / ES / FS /
                         //  GS, POPF; not when D1 stopped behind it or the fetch stopped at a page marker)
`define U_SEG   316:314  // (seglim) the segment of a memory access (ES CS SS DS FS GS), and
`define U_SCK   317      // ... its limit and type are checked (not: descriptor, TSS, IDT / IVT and linear accesses)
`define UW 318

// forwarding record (A2, M, E, W -> A1; W -> A2 / M operand refresh):
//   { valid, wr, rd[3:0], result ok, spw, spr[3:0], result[31:0], step value[31:0] }
`define SW      76
`define S_V     75
`define S_WR    74
`define S_RD    73:70
`define S_OK    69
`define S_SPW   68
`define S_SPR   67:64
`define S_RES   63:32
`define S_SPV   31:0

// classes
`define C_NOP    6'd0
`define C_ALU    6'd1     // fast ALU (c3_alu) function OP on A (or the loaded value: AMEM) and B; shifts: count IMM or CL (CCL)
`define C_MOV    6'd2     // result = B (MOV, PUSH, POP, MOV r/m, Sreg)
`define C_MOVX   6'd3     // result = B extended from SSZ (SX: signed) - MOVZX, MOVSX, CBW, CWDE
`define C_MUL    6'd4     // slow unit: OP 0 IMUL r, r/m (A * B), 1 IMUL r, r/m, imm (B * IMM), 2 MUL (A * B unsigned, wide),
                          //  3 IMUL (A * B signed, wide), 4 AAD (AL + AH * IMM)
`define C_LEA    6'd5     // result = the effective address
`define C_JCC    6'd6
`define C_JMP    6'd7     // near: TGT (relative) or B (indirect: OP 1)
`define C_CALL   6'd8     // near: pushes NXT; target TGT (OP 0) or B (OP 1)
`define C_RET    6'd9     // near: target = the loaded value
`define C_SETCC  6'd10
`define C_FLAG   6'd11    // OP: F_CLC ... F_INT
`define C_HLT    6'd12
`define C_OUT    6'd13    // port IMM (OP 0) or DX (B, OP 1), data A
`define C_IN     6'd14    // port IMM (OP 0) or DX (B, OP 1) -> RD (merged with A by SZ)
`define C_LGDT   6'd15    // OP 0 LGDT, 1 LIDT
`define C_MOVCR  6'd16    // CR[SR] = B
`define C_MOVSR  6'd17    // Sreg[SR] = B (selector), descriptor loaded (PM)
`define C_FARJ   6'd18    // CS:EIP = IMM[15:0]:TGT (OP 0) or B[15:0]:A (OP 1), descriptor loaded (PM)
`define C_UD     6'd19    // not implemented: stops the simulation when it commits
`define C_DIV    6'd20    // slow unit: OP 0 DIV, 1 IDIV (dividend { hi latched by C_DIVH, A }, divisor B), 2 AAM (AL / IMM)
`define C_HI     6'd21    // result = the slow unit's high half (MUL: product high, DIV: remainder)
`define C_SLOW   6'd22    // slow unit: cpu_alu function OP (RCL RCR SHLD SHRD DAA DAS AAA AAS BT* BSF BSR BSWAP)
`define C_RDFL   6'd23    // result = EFLAGS (PUSHF; LAHF: the low byte into AH, RDH)
`define C_WRFL   6'd24    // EFLAGS from B: OP 0 SAHF, 1 POPF 16, 2 POPF 32
`define C_LOOP   6'd25    // count A - 1 -> RD (unless JCXZ); taken (TGT) by XC: X_LOOP, X_LOOPE, X_LOOPNE, X_ZERO (JCXZ)
`define C_STR    6'd26    // string / REP step: result A - 1 (the count), store data B (SDB), exit (to NXT) by XC
`define C_SIGN   6'd27    // CWD / CDQ: result = B's sign (size SZ) in every bit, merged into A
`define C_CMOV   6'd28    // result = condition CC ? B : A (CMPXCHG)
`define C_CPUID  6'd29    // result = CPUID leaf A's register OP (0 EBX, 1 ECX, 2 EDX, 3 EAX)
`define C_SALC   6'd30    // AL = CF ? FF : 00
`define C_DIVH   6'd31    // the slow unit latches A as the dividend's high half
`define C_BOUND  6'd32    // A (signed) within [B, the loaded upper bound]: out of range -> #BR (step 3 delivers it)
`define C_EXC    6'd33    // an exception that build step 3 delivers (IMM = vector): stops the simulation when it commits
// ---- build step 3 (memory side) ----
`define C_INVLPG 6'd34    // OP 0: INVLPG m: the linear address (A1) -> W drops the page's TLB set; OP 1: INVD / WBINVD
                          // (W clears the caches; write-through: nothing to write back) - both serializing
`define C_PFC    6'd35    // the code fetch stopped at a page it could not translate (marker 14): W walks it (cm_lin in
                          // c3_mem) and restarts at NXT - ILEN, or takes the page fault; never commits, no retire record
`define C_CHK    6'd36    // (step 3) a system operation in E (OP: c3_exec's list): a check (a failure raises its exception,
                          // x_ev) and / or a result (descriptor / TSS addresses, gate fields)
`define C_UBR    6'd37    // (step 3) a microcode branch: serializing in D2 (it waits); W commits it and D2 goes on at the
`define C_TBL    6'd38    // (step 3) a microcode word that D2 replaces with the instruction's own (table) micro-op
                          // word after it or, when E's condition OP (result bit 0) holds, at IMM (a microcode address)
// ---- build step 5: x87 ----
`define C_FPU    6'd39    // (step 5) an x87 micro-op (c3_fpu at W). IMM: [10:0] { ESC[2:0], ModR/M }, 11 op16, 12 first (the
                          // START), 13 a load piece (its data to the FPU), 14 a store piece (data from the FPU), 15 FNSTSW AX,
                          // 16 a waiting instruction (#MF check), 17 FWAIT, 18 may change the masks / ES (FLDCW FLDENV
                          // FRSTOR), 19 the piece is a word, 20 a store-class instruction
// ---- end step 5 ----
`define F_EVF 5'd8        // (step 3) protected-mode event entry: TF NT VM RF = 0; IF = 0 for an interrupt gate (A[8] = 0)
// ---- end step 3 ----

`define F_CLC 5'd0
`define F_STC 5'd1
`define F_CMC 5'd2
`define F_CLD 5'd3
`define F_STD 5'd4
`define F_CLI 5'd5
`define F_STI 5'd6
`define F_INT 5'd7        // event entry (real mode INT n): IF = TF = AC = 0

// exit / loop checks (XC)
`define X_NONE   3'd0
`define X_ZERO   3'd1     // count == 0: exit before the first element (REP start); C_LOOP: JCXZ
`define X_CNT    3'd2     // count == 1 (it becomes 0)
`define X_CNTE   3'd3     // ... or ZF == 0 (REPE)
`define X_CNTNE  3'd4     // ... or ZF == 1 (REPNE)
`define X_LOOP   3'd5     // C_LOOP: taken if count != 1
`define X_LOOPE  3'd6     // ... and ZF
`define X_LOOPNE 3'd7     // ... and ~ZF

// operand B source
`define B_REG 2'd0
`define B_IMM 2'd1
`define B_MEM 2'd2

// memory access
`define M_NONE 2'd0
`define M_LD   2'd1
`define M_ST   2'd2
`define M_RMW  2'd3

// ALU functions (cpu_alu codes; c3_alu does ADD .. NOT and the shifts / rotates SHL SHR SAR ROL ROR)
`define A_ADD 5'd0
`define A_OR  5'd1
`define A_ADC 5'd2
`define A_SBB 5'd3
`define A_AND 5'd4
`define A_SUB 5'd5
`define A_XOR 5'd6
`define A_CMP 5'd7
`define A_INC 5'd8
`define A_DEC 5'd9
`define A_NEG 5'd10
`define A_NOT 5'd11
`define A_ROL 5'd12
`define A_ROR 5'd13
`define A_RCL 5'd14
`define A_RCR 5'd15
`define A_SHL 5'd16
`define A_SHR 5'd17
`define A_SAR 5'd18
`define A_SHLD 5'd19
`define A_SHRD 5'd20
`define A_DAA 5'd21
`define A_DAS 5'd22
`define A_AAA 5'd23
`define A_AAS 5'd24
`define A_BT  5'd25
`define A_BSF 5'd29
`define A_BSR 5'd30
`define A_BSWAP 5'd31

// register numbers
`define R_T0 4'd8
`define R_T1 4'd9
`define R_T2 4'd10
`define R_T3 4'd11
`endif
