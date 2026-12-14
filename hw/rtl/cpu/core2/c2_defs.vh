// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// core 2: micro-op encodings (docs/CORE2_DESIGN.md)
// operand sizes
localparam [1:0] SZ8 = 2'd0, SZ16 = 2'd1, SZ32 = 2'd2;
// micro-op classes
localparam [5:0] C_BAD  = 6'd0,  C_NOP  = 6'd1,  C_ALU  = 6'd2,  C_MOV  = 6'd3,  C_LEA  = 6'd4,  C_EXT  = 6'd5,
                 C_FLAG = 6'd6,  C_JCC  = 6'd7,  C_JMP  = 6'd8,  C_JMPF = 6'd9,  C_OUT  = 6'd10, C_HLT  = 6'd11,
                 C_PUSH = 6'd12, C_CALL = 6'd13, C_ADDNF = 6'd14, C_JMPR = 6'd15, C_MOVS = 6'd16, C_RDS = 6'd17,
                 C_XT   = 6'd18, C_SETCC = 6'd19, C_IN  = 6'd20, C_MD   = 6'd21, C_POP  = 6'd22, C_LAHF = 6'd23,
                 C_WRF  = 6'd24, C_LOOP = 6'd25, C_CMPX = 6'd26, C_AAM  = 6'd27, C_BOUND = 6'd28,
                 C_SADV = 6'd29, C_REPCK = 6'd30, C_REPEND = 6'd31,
                 C_JMPFR = 6'd32, C_CPUID = 6'd33, C_SALC = 6'd34, C_INTO = 6'd35,
                 C_ESC  = 6'd36, C_RDCR = 6'd37, C_WRCR = 6'd38,
                 C_DLD  = 6'd39, C_SEGW = 6'd40, C_LGDT = 6'd41,
                 C_GLD  = 6'd42, C_GATE = 6'd43, C_GCHK = 6'd44, C_INVLPG = 6'd45, C_LARX = 6'd46,   // LAR / LSL / VERR / VERW
                 C_RDSYS = 6'd47, C_SYSW = 6'd48, C_GPF = 6'd49,
                 C_RCHK = 6'd50, C_SEGNULL = 6'd51,
                 C_CCHK = 6'd52, C_CGATE = 6'd53,
                 C_RSEG = 6'd54, C_IOCHK = 6'd55,
                 C_TSS  = 6'd56;    // task switch steps (fn: 0 start, 1 new TSS check, 2 TR, 3 CR3, 4 LDTR)
                    // real-style segment write (V86), I/O permission bitmap check   // far CALL / JMP: code target check, call gate check   // return CS check, null data segments above the new CPL   // read a system register / LLDT LTR LMSW / #GP(0)   // IDT gate load, gate check, interrupt target CS check   // descriptor load, segment check + write, LGDT / LIDT                 // x87 ESC (fn 0) / FWAIT (fn 1): serializing, run by W
// memory access of a micro-op
localparam [2:0] M_NONE = 3'd0, M_LD = 3'd1,     // load into operand B
                 M_LDA  = 3'd2,                  // load into operand A
                 M_ST   = 3'd3,                  // store (no load)
                 M_RMW  = 3'd4;                  // load into A, store the result to the same address
// address modes
localparam [1:0] AM_EA = 2'd0,                   // ModR/M effective address (base + index * scale + disp), address size
                 AM_STK = 2'd1,                  // SS:ESP + disp, stack size
                 AM_LIN = 2'd2,                  // disp is the linear address (the IVT, the IDT)
                 AM_DESC = 2'd3;                 // the descriptor of the selector in B (GDT / LDT) + disp
// ALU operations (cpu_alu)
localparam [4:0] A_ADD = 5'd0, A_OR = 5'd1, A_ADC = 5'd2, A_SBB = 5'd3, A_AND = 5'd4, A_SUB = 5'd5, A_XOR = 5'd6, A_CMP = 5'd7,
                 A_INC = 5'd8, A_DEC = 5'd9, A_NEG = 5'd10, A_NOT = 5'd11,
                 A_ROL = 5'd12, A_SHL = 5'd16, A_SAR = 5'd18, A_SHLD = 5'd19, A_SHRD = 5'd20,
                 A_DAA = 5'd21, A_DAS = 5'd22, A_AAA = 5'd23, A_AAS = 5'd24,
                 A_BT = 5'd25, A_BSF = 5'd29, A_BSR = 5'd30, A_BSWAP = 5'd31;
// register numbers: 0-7 general, 8-11 the microcode temporaries
localparam [3:0] R_T0 = 4'd8, R_T1 = 4'd9, R_T2 = 4'd10, R_T3 = 4'd11, R_T4 = 4'd12, R_T5 = 4'd13, R_T6 = 4'd14, R_T7 = 4'd15;
