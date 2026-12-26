#!/usr/bin/env python3
"""Core 3 microcode: the routines of the instructions D2 does not decode into one micro-op by its table
(docs/CORE3_PIPELINE.md section 10a). Writes
    hw/rtl/cpu/core3/c3_urom.v      the ROM (a case table in a clocked block: block RAM, registered output)
    hw/rtl/cpu/core3/c3_uentry.vh   entry addresses (`UE_name) and the word's field positions (`UF_name)
Run it after editing a routine:  python3 tools/core3/ucode.py

A word is a micro-op template; D2 (c3_decode) fills in the instruction's parts (registers from ModR/M, sizes,
the effective address, immediates, NXT) by the field codes below and writes the micro-op into the queue, one word
a cycle. Sequencing: the next word is the next address, or `jmp` (a loop back: REP strings, until E's exit check
flushes the rest), or `rpt` (ENTER's copy loop: back while D2's count lasts). `last` ends the instruction.

Field codes:
  sz   B8 B16 B32 | OSZ (the instruction's operand size, 8 for a byte instruction) | OSZW (16 / 32) | ASZ (address
       size) | SSZ (stack size)
  regs 0-7 EAX..EDI, T0-T7 (8-15) | REG RM (ModR/M fields, byte registers for an 8-bit micro-op) | OPR (opcode
       bits 2:0) | AH
  am   address: EA (ModR/M) | EAN (EA + the operand size: a far pointer's selector, BOUND's upper bound) | PUSH |
       POP (+ RET's imm16 with popi) | SRC (seg:eSI, steps eSI by the element size, DF) | DST (ES:eDI, steps eDI)
       | IVT (real-mode vector table entry; +2 with cnst 2) | ENTF (ENTER: [eBP - i * size]) | BTA (T1 + T0 *
       operand bytes: BT* m, r) | DESC (protected mode: the descriptor of the selector in rb, or the far
       pointer's) | STEP (ESP + size, no access) | XLT (seg:[eBX + T0], XLAT)
  mlen SZ (the micro-op's size) | W2 (2 bytes) | Q8 (8) | D4 (4) | EL (the string element)
  imm  CNST | IMM (the instruction's immediate) | NXT | CSSEL (CS's selector) | IMM16 (the 16 bits after the
       opcode: RET n, ENTER's size) | BTSH (5 / 4: BT*'s dword / word shift) | FSEL (far pointer's selector)
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ----------------------------------------------------------------------------------------------- the word
CLS = dict(NOP=0, ALU=1, MOV=2, MOVX=3, MUL=4, LEA=5, JCC=6, JMP=7, CALL=8, RET=9, SETCC=10, FLAG=11, HLT=12, OUT=13,
           IN=14, LGDT=15, MOVCR=16, MOVSR=17, FARJ=18, UD=19, DIV=20, HI=21, SLOW=22, RDFL=23, WRFL=24, LOOP=25,
           STR=26, SIGN=27, CMOV=28, CPUID=29, SALC=30, DIVH=31, BOUND=32, EXC=33,
           INVLPG=34, PFC=35, CHK=36, UBR=37, TBL=38)
SZ = dict(B8=0, B16=1, B32=2, OSZ=3, OSZW=4, ASZ=5, SSZ=6)
REG = dict(EAX=0, ECX=1, EDX=2, EBX=3, ESP=4, EBP=5, ESI=6, EDI=7, T0=8, T1=9, T2=10, T3=11, T4=12, T5=13, T6=14, T7=15,
           REG=16, RM=17, OPR=18, AH=19)
BSEL = dict(REG=0, IMM=1, MEM=2)
AM = dict(NONE=0, EA=1, EAN=2, PUSH=3, POP=4, SRC=5, DST=6, IVT=7, ENTF=8, BTA=9, DESC=10, STEP=11, XLT=12, LIN=13, EA2=14)
MEM = dict(NONE=0, LD=1, ST=2, RMW=3)
MLEN = dict(SZ=0, W2=1, Q8=2, D4=3, EL=4)
IMM = dict(CNST=0, IMM=1, NXT=2, CSSEL=3, IMM16=4, BTSH=5, FSEL=6, VEC=7, ERR=8, SSEL=9, SYSV=10)
XC = dict(NONE=0, ZERO=1, CNT=2, CNTE=3, CNTNE=4)
FLAG = dict(CLC=0, STC=1, CMC=2, CLD=3, STD=4, CLI=5, STI=6, INT=7, EVF=8)
ALU = dict(ADD=0, OR=1, ADC=2, SBB=3, AND=4, SUB=5, XOR=6, CMP=7, INC=8, DEC=9, SHL=16, SHR=17, SAR=18)

# name, width (packed from bit 0 up in this order)
FIELDS = [('CLS', 6), ('OP', 5), ('SZ', 3), ('RD', 5), ('WR', 1), ('RA', 5), ('RAV', 1), ('RB', 5), ('RBV', 1),
          ('BSEL', 2), ('AMEM', 1), ('AM', 4), ('MEM', 2), ('MLEN', 3), ('FW', 1), ('CC', 4), ('XC', 3), ('SR', 3),
          ('SRS', 1), ('IMM', 4), ('CNST', 16), ('SER', 1), ('LAST', 1), ('JMP', 1), ('RPT', 1), ('NXT', 10),
          ('POPI', 1), ('SDB', 1), ('ERL', 1), ('SX', 1), ('EVE', 1), ('SUP', 1)]
WW = sum(w for _, w in FIELDS)

def U(cls, op=0, sz=None, rd=None, ra=None, rb=None, bsel='REG', amem=0, am='NONE', mem='NONE', mlen='SZ', fw=0,
      cc=0, xc='NONE', sr=0, srs=0, imm='CNST', cnst=0, ser=0, last=0, jmp=None, rpt=None, popi=0, sdb=0, erl=0,
      sx=0, label=None, base=None, bt=None, eve=0):
    """one micro-op; rd implies the write and (unless ra is given) ra = rd (a partial write keeps the rest)"""
    if sz is None: sz = 'B32' if cls in ('CHK', 'UBR') else 'OSZ'     # (system values: whole registers in any code size)
    w = dict(CLS=CLS[cls], OP=op if isinstance(op, int) else (ALU.get(op, None) if op in ALU else FLAG[op]),
             SZ=SZ[sz], RD=0, WR=0, RA=0, RAV=0, RB=0, RBV=0, BSEL=BSEL[bsel], AMEM=amem, AM=AM[am], MEM=MEM[mem],
             MLEN=MLEN[mlen], FW=fw, CC=cc, XC=XC[xc], SR=sr, SRS=srs, IMM=IMM[imm], CNST=cnst & 0xFFFF, SER=ser,
             LAST=last, JMP=0, RPT=0, NXT=0, POPI=popi, SDB=sdb, ERL=erl, SX=sx, EVE=eve, SUP=0)
    if base is not None: w['RD'] = REG[base]          # (AM LIN without a write: the base register)
    if rd is not None:
        w['RD'] = REG[rd]; w['WR'] = 1
        if ra is None: ra = rd
    if ra is not None: w['RA'] = REG[ra]; w['RAV'] = 1
    if rb is not None: w['RB'] = REG[rb]; w['RBV'] = 1
    return dict(w=w, label=label, jmp=jmp, rpt=rpt, bt=bt)

# ----------------------------------------------------------------------------------------------- the routines
R = {}
# (faultrs) SUP: the micro-op's accesses are supervisor ones at CPL 3 - an inner stack (a call gate's or an event's to an
# inner level, V86 mode's to ring 0), where CPL is still the old one. Same-level pushes of a far CALL / an INT through
# a ring 3 gate, and a far pointer's load, are user accesses (a 486 checks U/S and R/W for them and reports U = 1)
def sup(ws): return [dict(x, w=dict(x['w'], SUP=1)) for x in ws]
def mov_ld(rd, am, sz='OSZW', **k): return U('MOV', sz=sz, rd=rd, bsel='MEM', am=am, mem='LD', **k)
def mov_st(rb, am, sz='OSZW', **k): return U('MOV', sz=sz, rb=rb, am=am, mem='ST', **k)
def push_imm(imm, **k): return U('MOV', sz='OSZW', bsel='IMM', imm=imm, am='PUSH', mem='ST', **k)
def farj_r(**k): return U('FARJ', op=1, sz='OSZW', ra='T0', rb='T1', am='DESC', ser=1, last=1, **k)

R['PUSHM']  = [mov_ld('T0', 'EA'), mov_st('T0', 'PUSH', last=1)]
R['POPM']   = [mov_ld('T0', 'POP'), mov_st('T0', 'EA', last=1)]
R['CALLM']  = [mov_ld('T0', 'EA'), U('CALL', op=1, sz='OSZW', rb='T0', am='PUSH', mem='ST', last=1)]
R['JMPFM']  = [mov_ld('T0', 'EA'), mov_ld('T1', 'EAN', sz='B16'), farj_r()]
R['CALLFM'] = [mov_ld('T0', 'EA'), mov_ld('T1', 'EAN', sz='B16'), push_imm('CSSEL'), push_imm('NXT'), farj_r()]
R['CALLF']  = [push_imm('CSSEL'), push_imm('NXT'), U('FARJ', op=0, sz='OSZW', bsel='IMM', imm='FSEL', am='DESC', ser=1, last=1)]
R['RETF']   = [mov_ld('T0', 'POP'), mov_ld('T1', 'POP'), farj_r()]
R['RETFI']  = [mov_ld('T0', 'POP'), mov_ld('T1', 'POP', popi=1), farj_r()]
R['IRET']   = [mov_ld('T0', 'POP'), mov_ld('T1', 'POP'), mov_ld('T2', 'POP'),
               U('WRFL', op=1, sz='OSZW', rb='T2'), farj_r()]          # (op 1 POPF 16; D2 makes it 2 for 32 bits)
def lin_ld(rd, ra, cnst=0, sz='B32', mlen='SZ', **k): return U('MOV', sz=sz, rd=rd, ra=ra, bsel='MEM', am='LIN', mem='LD', cnst=cnst, mlen=mlen, **k)
def pushv(sz, **k): return U('MOV', sz=sz, bsel='IMM', am='PUSH', mem='ST', **k)
def pushr(sz, rb): return U('MOV', sz=sz, rb=rb, am='PUSH', mem='ST')
# (step 3) IRET in protected mode: T0 EIP, T1 CS, T2 EFLAGS (T4 / T5 the code descriptor's address / high dword);
# to an outer level T6 ESP, T7 SS (T3 its descriptor's address); to V86 mode (IRETD at CPL 0, VM in the image)
clr = lambda r, **k: U('MOV', sz='B32', rd=r, bsel='IMM', cnst=0, **k)
R['IRETP']  = [U('UBR', op=5, bt='nt', ser=1), clr('T2'), clr('T6'),
               mov_ld('T0', 'POP'), mov_ld('T1', 'POP'), mov_ld('T2', 'POP'), U('UBR', op=6, ra='T2', bt='v86', ser=1),
               U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4), U('CHK', op=9, ra='T5', rb='T1'),
               U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),      # (lar4) CS's accessed bit, as a 486
               U('UBR', op=4, rb='T1', bt='outer', ser=1),
               U('WRFL', op=4, sz='OSZW', rb='T2'),
               U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
               mov_ld('T6', 'POP', label='outer'), mov_ld('T7', 'POP'), U('CHK', op=10, rd='T3', ra='T7', rb='T1'),
               U('WRFL', op=4, sz='OSZW', rb='T2'),
               U('MOVSR', op=3, sz='B16', rb='T7', sr=2, base='T3', am='LIN', mem='LD', mlen='Q8'),
               lin_ld('T5', 'T3', 4), U('CHK', op=27, ra='T5', base='T3', cnst=4, am='LIN', mem='ST'), U('UBR', op=14, ra='T5', bt='ss32', ser=1),     # (stallw) the new SS's B bit:
               U('MOV', sz='B16', rd='ESP', rb='T6'),                                   # B = 0 loads SP only (ESP[31:16]
               U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),                                                             #  stays, as x86)
               U('MOV', sz='B32', rd='ESP', rb='T6', label='ss32'),
               U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
               mov_ld('T6', 'POP', label='v86'), mov_ld('T7', 'POP')] + \
              sum([[mov_ld('T3', 'POP'), U('MOVSR', op=4, sz='B16', rb='T3', sr=r)] for r in (0, 3, 4, 5)], []) + [
               U('WRFL', op=6, sz='B32', rb='T2'), U('MOVSR', op=4, sz='B16', rb='T7', sr=2),
               U('MOV', sz='B32', rd='ESP', rb='T6'),
               U('FARJ', op=4, sz='B32', ra='T0', rb='T1', ser=1, last=1),
               U('MOV', sz='B32', rd='T6', bsel='IMM', imm='SYSV', cnst=5, label='nt'), clr('T1'),   # (a nested task's
               lin_ld('T1', 'T6', sz='B16'), U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4),   #  return: the link)
               U('CHK', op=16, ra='T5', rb='T1', cnst=2), dict(U('MOV', sz='B32', rd='T2', bsel='IMM', cnst=0x0001), jmp='@TSW')]
# IRET in V86 mode (IOPL 3; else WRFL's #GP(0))
R['IRETV']  = [mov_ld('T0', 'POP'), mov_ld('T1', 'POP'), mov_ld('T2', 'POP'),
               U('WRFL', op=1, sz='OSZW', rb='T2'), U('FARJ', op=5, sz='OSZW', ra='T0', rb='T1', ser=1, last=1)]
R['INT']    = [U('CHK', op=0, imm='VEC'), mov_ld('T0', 'IVT', sz='B16'), mov_ld('T1', 'IVT', sz='B16', cnst=2),
               U('RDFL', sz='B16', am='PUSH', mem='ST'), U('FLAG', op='INT'),
               U('MOV', sz='B16', bsel='IMM', imm='CSSEL', am='PUSH', mem='ST'),
               U('MOV', sz='B16', bsel='IMM', imm='NXT', am='PUSH', mem='ST'),
               U('FARJ', op=1, sz='B16', ra='T0', rb='T1', ser=1, last=1)]
# INTO: a jump to the next instruction when OF is clear (it flushes the rest), else INT 4
R['INTO']   = [U('JCC', cc=1)] + [dict(x) for x in R['INT']]
R['INTOP']  = [U('JCC', cc=1), U('EXC', cnst=0x104, ser=1, last=1)]     # (protected mode: W raises #OF, a trap)
# protected-mode event delivery (W's ev_vec / ev_err / ev_herr / ev_ret = NXT; docs/CORE3_BUILD.md, Step 3).
# T0 / T1 the gate, T2 the code selector, T3 the offset, T4 the code descriptor's address, T5 its high dword;
# to an inner level: T6 the TSS field / the stack descriptor's address, T7 the new ESP then the old SS, T5 the old ESP.
def ev_frame(sz):
    return [U('RDFL', op=1, sz=sz, am='PUSH', mem='ST'), pushv(sz, imm='SSEL', sr=1), pushv(sz, imm='NXT'),
            pushv(sz, imm='ERR', eve=1), U('FLAG', op='EVF', ra='T1'),
            U('FARJ', op=2, sz=sz, ra='T3', rb='T2', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
R['EVP'] = [U('CHK', op=1, imm='VEC'), mov_ld('T0', 'IVT', sz='B32', mlen='D4'), mov_ld('T1', 'IVT', sz='B32', mlen='D4', cnst=2),
            U('CHK', op=2, ra='T1', imm='VEC'), U('UBR', op=0, ra='T1', bt='task', ser=1),
            U('CHK', op=3, rd='T2', ra='T0'), U('CHK', op=4, rd='T3', ra='T0', rb='T1'), U('CHK', op=5, rd='T4', ra='T2'),
            lin_ld('T5', 'T4', 4), U('CHK', op=6, ra='T5', rb='T2'), U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),      # (lar4) CS's accessed bit
            U('UBR', op=2, ra='T5', bt='inner', ser=1), U('UBR', op=1, ra='T1', bt='s32', ser=1)] + \
           ev_frame('B16') + [dict(x, label='s32') if k == 0 else x for k, x in enumerate(ev_frame('B32'))] + [
            # to an inner level: the new stack from the TSS
           ] + sup([
            U('CHK', op=7, rd='T6', rb='T5', label='inner'), lin_ld('T7', 'T6'), lin_ld('T0', 'T6', 4, sz='B16'),
            U('CHK', op=8, rd='T6', ra='T0', rb='T5'),
            U('MOV', sz='B32', rd='T5', rb='ESP'), U('MOV', sz='B32', rd='ESP', rb='T7'),
            U('MOV', sz='B32', rd='T7', bsel='IMM', imm='SSEL', sr=2),
            U('MOVSR', op=1, sz='B16', rb='T0', sr=2, base='T6', am='LIN', mem='LD', mlen='Q8'),
            U('UBR', op=7, ser=1), lin_ld('T0', 'T6', 4), U('CHK', op=27, ra='T0', base='T6', cnst=4, am='LIN', mem='ST'),      # (lar4) the inner SS's accessed bit
            U('UBR', op=1, ra='T1', bt='i32', ser=1),
            pushr('B16', 'T7'), pushr('B16', 'T5')] + ev_frame('B16') + [
            U('UBR', op=3, bt='v86', ser=1, label='i32'),
            pushr('B32', 'T7'), pushr('B32', 'T5')] + ev_frame('B32') + [
            pushv('B32', imm='SSEL', sr=5, label='v86'), pushv('B32', imm='SSEL', sr=4), pushv('B32', imm='SSEL', sr=3),
            pushv('B32', imm='SSEL', sr=0), pushr('B32', 'T7'), pushr('B32', 'T5')] + ev_frame('B32')[:5] + [
            U('MOVSR', op=2, sz='B16', sr=r, bsel='IMM', cnst=0) for r in (0, 3, 4, 5)] + ev_frame('B32')[5:]) + [
            U('CHK', op=3, rd='T1', ra='T0', label='task'), U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4),
            U('CHK', op=16, ra='T5', rb='T1', cnst=3), dict(U('MOV', sz='B32', rd='T2', bsel='IMM', cnst=0x1800), jmp='@TSW')]
R['POPSEG'] = [mov_ld('T0', 'POP'), U('MOVSR', sz='B16', rb='T0', srs=1, am='DESC', ser=1, last=1)]
R['MOVSRM'] = [mov_ld('T0', 'EA', sz='B16'), U('MOVSR', sz='B16', rb='T0', srs=1, am='DESC', ser=1, last=1)]
R['LXS']    = [mov_ld('T0', 'EA'), mov_ld('T1', 'EAN', sz='B16'), U('MOV', sz='OSZW', rd='REG', rb='T0'),
               U('MOVSR', sz='B16', rb='T1', srs=1, am='DESC', ser=1, last=1)]
R['PUSHA']  = [U('MOV', sz='B32', rd='T0', rb='ESP', erl=1)] + \
              [mov_st(r, 'PUSH', last=(r == 'EDI')) for r in ['EAX', 'ECX', 'EDX', 'EBX', 'T0', 'EBP', 'ESI', 'EDI']]
R['POPA']   = [mov_ld('EDI', 'POP'), mov_ld('ESI', 'POP'), mov_ld('EBP', 'POP'), U('NOP', sz='OSZW', am='STEP'),
               mov_ld('EBX', 'POP'), mov_ld('EDX', 'POP'), mov_ld('ECX', 'POP'), mov_ld('EAX', 'POP', last=1)]
R['XCHGRR'] = [U('MOV', rd='T0', rb='REG'), U('MOV', rd='REG', rb='RM'), U('MOV', rd='RM', rb='T0', last=1)]
R['XCHGA']  = [U('MOV', sz='OSZW', rd='T0', rb='EAX'), U('MOV', sz='OSZW', rd='EAX', rb='OPR'),
               U('MOV', sz='OSZW', rd='OPR', rb='T0', last=1)]
R['XCHGRM'] = [mov_ld('T0', 'EA', sz='OSZ'), mov_st('REG', 'EA', sz='OSZ'), U('MOV', rd='REG', rb='T0', last=1)]
R['XADDRR'] = [U('ALU', op='ADD', rd='T0', ra='RM', rb='REG', fw=1), U('MOV', rd='REG', rb='RM'),
               U('MOV', rd='RM', rb='T0', last=1)]
R['XADDRM'] = [mov_ld('T1', 'EA', sz='OSZ'), U('ALU', op='ADD', rd='T0', ra='T1', rb='REG', fw=1), mov_st('T0', 'EA', sz='OSZ'),
               U('MOV', rd='REG', rb='T1', last=1)]
R['CMPXRR'] = [U('ALU', op='CMP', ra='EAX', rb='RM', fw=1), U('CMOV', cc=4, rd='RM', rb='REG'),
               U('CMOV', cc=5, rd='EAX', rb='RM', last=1)]
R['CMPXRM'] = [mov_ld('T0', 'EA', sz='OSZ'), U('ALU', op='CMP', ra='EAX', rb='T0', fw=1),
               U('CMOV', cc=4, ra='T0', rb='REG', am='EA', mem='ST'), U('CMOV', cc=5, rd='EAX', rb='T0', last=1)]
# MUL / IMUL / DIV / IDIV r/m (F6 / F7 /4-/7): 8-bit (one write of AX) and 16 / 32-bit (EAX, then EDX)
for nm, cls, op in [('MUL', 'MUL', 2), ('IMUL', 'MUL', 3), ('DIV', 'DIV', 0), ('IDIV', 'DIV', 1)]:
    for mem in (0, 1):
        src = dict(bsel='MEM', am='EA', mem='LD') if mem else dict(rb='RM')
        sfx = 'M' if mem else 'R'
        R[nm + '8' + sfx] = [U(cls, op=op, sz='B8', rd='EAX', fw=1, last=1, **src)]
        pre = [U('DIVH', sz='OSZW', ra='EDX')] if cls == 'DIV' else []
        R[nm + sfx] = pre + [U(cls, op=op, sz='OSZW', rd='EAX', fw=1, **src), U('HI', sz='OSZW', rd='EDX', last=1)]
R['LEAVE']  = [U('MOV', sz='SSZ', rd='ESP', rb='EBP', erl=1), mov_ld('EBP', 'POP', last=1)]
enter_end = [U('ALU', op='SUB', sz='SSZ', rd='ESP', bsel='IMM', imm='IMM16', erl=1, last=1)]
R['ENTER0'] = [mov_st('EBP', 'PUSH'), U('MOV', sz='OSZW', rd='EBP', rb='ESP', erl=1)] + enter_end
R['ENTER1'] = [mov_st('EBP', 'PUSH'), U('MOV', sz='B32', rd='T0', rb='ESP', erl=1), mov_st('T0', 'PUSH'),
               U('MOV', sz='OSZW', rd='EBP', rb='T0', erl=1)] + enter_end
R['ENTERN'] = [mov_st('EBP', 'PUSH'), U('MOV', sz='B32', rd='T0', rb='ESP', erl=1),
               mov_ld('T1', 'ENTF', label='copy'), mov_st('T1', 'PUSH', rpt='copy'), mov_st('T0', 'PUSH'),
               U('MOV', sz='OSZW', rd='EBP', rb='T0', erl=1)] + enter_end
R['CPUID']  = [U('CPUID', op=0, sz='B32', rd='EBX', ra='EAX'), U('CPUID', op=1, sz='B32', rd='ECX', ra='EAX'),
               U('CPUID', op=2, sz='B32', rd='EDX', ra='EAX'), U('CPUID', op=3, sz='B32', rd='EAX', last=1)]
R['BOUND']  = [mov_ld('T0', 'EA'), mov_ld('T1', 'EAN'), U('BOUND', op=0, sz='OSZW', ra='REG', rb='T0'),     # (both loads first: a #PF
               U('BOUND', op=1, sz='OSZW', ra='REG', rb='T1', last=1)]                                           #  before #BR)
# BT* m, r: T0 = the bit offset's dword / word number, T1 = the address of the operand; then the operation
for nm, mem in [('BTM', 'LD'), ('BTSM', 'RMW')]:
    R[nm] = [U('MOVX', sz='B32', rd='T0', rb='REG'),            # (MOVX: D2 makes it a sign extension of the operand size)
             U('ALU', op='SAR', sz='B32', rd='T0', bsel='IMM', imm='BTSH'), U('LEA', sz='B32', rd='T1', am='EA'),
             U('SLOW', op=25, sz='OSZW', amem=1, rb='REG', am='BTA', mem=mem, fw=1, last=1)]   # (op: D2 puts in BT / BTS / BTR / BTC)

# SHLD / SHRD r/m, r, CL: B is the source register, so the count comes from ECX latched in the slow unit first
# (DIVH), the shift takes it from there (SX). (op: D2 puts in SHLD / SHRD)
R['SHDCLR'] = [U('DIVH', sz='B32', ra='ECX'), U('SLOW', op=19, sz='OSZW', rd='RM', rb='REG', fw=1, sx=1, last=1)]
R['SHDCLM'] = [U('DIVH', sz='B32', ra='ECX'),
               U('SLOW', op=19, sz='OSZW', amem=1, rb='REG', am='EA', mem='RMW', fw=1, sx=1, last=1)]

# strings: the element size is the instruction's (OSZ); counts are ECX / CX (ASZ)
chk = U('STR', sz='ASZ', ra='ECX', xc='ZERO')
def dec(xc, jmp): return U('STR', op='DEC', sz='ASZ', rd='ECX', xc=xc, jmp=jmp)
R['MOVS']   = [mov_ld('T0', 'SRC', sz='OSZ'), mov_st('T0', 'DST', sz='OSZ', last=1)]
R['REPMOVS'] = [chk, mov_ld('T0', 'SRC', sz='OSZ', label='l'),
                U('STR', op='DEC', sz='ASZ', rd='ECX', rb='T0', sdb=1, am='DST', mem='ST', mlen='EL', xc='CNT', jmp='l')]
R['STOS']   = [mov_st('EAX', 'DST', sz='OSZ', last=1)]
R['REPSTOS'] = [chk, U('STR', op='DEC', sz='ASZ', rd='ECX', rb='EAX', sdb=1, am='DST', mem='ST', mlen='EL', xc='CNT', jmp='s', label='s')]
R['LODS']   = [mov_ld('EAX', 'SRC', sz='OSZ', last=1)]
R['REPLODS'] = [chk, mov_ld('EAX', 'SRC', sz='OSZ', label='l'), dec('CNT', 'l')]
scas = U('ALU', op='CMP', sz='OSZ', ra='EAX', bsel='MEM', am='DST', mem='LD', fw=1)
R['SCAS']   = [U('ALU', op='CMP', sz='OSZ', ra='EAX', bsel='MEM', am='DST', mem='LD', fw=1, last=1)]
R['REPESCAS']  = [chk, dict(scas, label='c'), dec('CNTE', 'c')]
R['REPNESCAS'] = [chk, dict(scas, label='c'), dec('CNTNE', 'c')]
cmps = [mov_ld('T0', 'SRC', sz='OSZ', label='l'), U('ALU', op='CMP', sz='OSZ', ra='T0', bsel='MEM', am='DST', mem='LD', fw=1)]
R['CMPS']   = [cmps[0], dict(cmps[1], w=dict(cmps[1]['w'], LAST=1))]
R['REPECMPS']  = [chk] + cmps + [dec('CNTE', 'l')]
R['REPNECMPS'] = [chk] + cmps + [dec('CNTNE', 'l')]
ins = U('IN', op=1, sz='OSZ', rd='T0', rb='EDX', label='i')
R['INS']    = [ins, mov_st('T0', 'DST', sz='OSZ', last=1)]
R['REPINS'] = [chk, ins, U('STR', op='DEC', sz='ASZ', rd='ECX', rb='T0', sdb=1, am='DST', mem='ST', mlen='EL', xc='CNT', jmp='i')]
outs = [mov_ld('T0', 'SRC', sz='OSZ', label='l'), U('OUT', op=1, sz='OSZ', ra='T0', rb='EDX')]
R['OUTS']   = [outs[0], dict(outs[1], w=dict(outs[1]['w'], LAST=1))]
R['REPOUTS'] = [chk] + outs + [dec('CNT', 'l')]
R['XLAT']   = [U('ALU', op='AND', sz='B32', rd='T0', ra='EAX', bsel='IMM', cnst=0xFF, erl=1),
               U('MOV', sz='B8', rd='EAX', bsel='MEM', am='XLT', mem='LD', last=1)]
R['UD']     = [U('UD', ser=1, last=1)]

# (step 3) system instructions (protected mode). A selector from r/m16 into T0 (zero-extended), then:
def selsrc(mem): return [U('MOV', sz='B32', rd='T0', bsel='IMM', cnst=0),
                         U('MOV', sz='B16', rd='T0', bsel='MEM', am='EA', mem='LD') if mem else U('MOV', sz='B16', rd='T0', rb='RM')]
lldt = [U('CHK', op=13, rd='T4', ra='T0'), U('UBR', op=8, ra='T0', bt='nul', ser=1),
        U('MOVCR', op=4, rb='T0', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
        U('MOVCR', op=5, rb='T0', ser=1, last=1, label='nul')]
ltr  = [U('CHK', op=13, rd='T4', ra='T0'), U('UBR', op=8, ra='T0', bt='nul', ser=1),
        lin_ld('T5', 'T4', 4), U('CHK', op=16, ra='T5', rb='T0'),
        U('ALU', op='OR', sz='B32', rd='T5', bsel='IMM', cnst=0x200), U('MOV', sz='B32', rb='T5', am='LIN', base='T4', cnst=4, mem='ST'),
        U('MOVCR', op=6, rb='T0', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
        U('MOVCR', op=7, rb='T0', ser=1, last=1, label='nul')]
def dchk(tail):        # a selector that may be bad (no fault): its descriptor in T5 (high) / T6 (low), then `tail`
    return [U('UBR', op=8, ra='T0', bt='bad', ser=1), U('CHK', op=17, rd='T4', ra='T0'), lin_ld('T5', 'T4', 4),
            lin_ld('T6', 'T4')] + tail + [U('CHK', op=23, fw=1, last=1, label='bad')]
lar  = dchk([U('CHK', op=18, rd='T7', ra='T5', rb='T0', fw=1), U('CMOV', cc=4, sz='OSZW', rd='REG', rb='T7', last=1)])
lsl  = dchk([U('CHK', op=19, rd='T7', ra='T6', rb='T5'), U('CHK', op=20, ra='T5', rb='T0', fw=1),
             U('CMOV', cc=4, sz='OSZW', rd='REG', rb='T7', last=1)])
verr = dchk([U('CHK', op=21, ra='T5', rb='T0', fw=1, last=1)])
verw = dchk([U('CHK', op=22, ra='T5', rb='T0', fw=1, last=1)])
for nm, body in [('LLDT', lldt), ('LTR', ltr), ('LAR', lar), ('LSL', lsl), ('VERR', verr), ('VERW', verw)]:
    R[nm + 'R'] = selsrc(0) + body
    R[nm + 'M'] = selsrc(1)[:1] + [dict(selsrc(1)[1], jmp='@%sR+2' % nm)]      # (the same body)
# (step 3) protected-mode segment register loads: the selector in T0 (zero-extended), the register by SRS
segp = [U('CHK', op=25, rd='T4', ra='T0', srs=1), U('UBR', op=8, ra='T0', bt='nul', ser=1), lin_ld('T5', 'T4', 4),
        U('CHK', op=26, ra='T5', rb='T0', srs=1), U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),
        U('MOVSR', sz='B16', rb='T0', srs=1, base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
        U('MOVSR', op=2, sz='B16', rb='T0', srs=1, ser=1, last=1, label='nul')]
def cp(body): return [dict(x, w=dict(x['w'])) for x in body]
def goto(pre, name): pre = cp(pre); pre[-1]['jmp'] = '@' + name; return pre     # a prefix that goes on in routine `name`
clr0 = U('MOV', sz='B32', rd='T0', bsel='IMM', cnst=0)
R['POPSEGP'] = [clr0, mov_ld('T0', 'POP')] + cp(segp)
R['MOVSRMP'] = [clr0, dict(mov_ld('T0', 'EA', sz='B16'), jmp='@POPSEGP+2')]
R['MOVSRRP'] = [clr0, dict(U('MOV', sz='B16', rd='T0', rb='RM'), jmp='@POPSEGP+2')]
R['LXSP']    = [clr0, mov_ld('T2', 'EA'), mov_ld('T0', 'EAN', sz='B16'), dict(U('MOV', sz='OSZW', rd='REG', rb='T2'), jmp='@POPSEGP+2')]
# (step 3) protected-mode far JMP / CALL: T0 the offset, T1 the selector (zero-extended)
def farp(call):
    tail = [pushv('OSZW', imm='SSEL', sr=1), pushv('OSZW', imm='NXT')] if call else []
    code = [U('CHK', op=28, ra='T5', rb='T1'), U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST')] + tail + [
            U('FARJ', op=6, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
    head = [U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4), U('UBR', op=9, ra='T5', bt='sys', ser=1)]
    gate = [U('UBR', op=10, ra='T5', bt='task', ser=1, label='sys'), U('CHK', op=29, ra='T5', rb='T1'),
            lin_ld('T6', 'T4'), U('CHK', op=3, rd='T2', ra='T6'), U('CHK', op=4, rd='T3', ra='T6', rb='T5')]
    if not call:
        gate += [U('CHK', op=11, rd='T4', ra='T2'), lin_ld('T6', 'T4', 4), U('CHK', op=30, ra='T6', rb='T2'), U('CHK', op=27, ra='T6', base='T4', cnst=4, am='LIN', mem='ST'),
                 U('FARJ', op=6, sz='B32', ra='T3', rb='T2', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
    else:
        def same(sz, lb):
            return [pushv(sz, imm='SSEL', sr=1, label=lb), pushv(sz, imm='NXT'),
                    U('FARJ', op=2, sz='B32', ra='T3', rb='T2', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
        def inner(sz, n, lb):
            sh = 2 if sz == 'B32' else 1
            return [U('ALU', op='AND', sz='B32', rd='T1', ra='T5', bsel='IMM', cnst=0x1F, label=lb),     # the parameter count
                    U('ALU', op='SHL', sz='B32', rd='T7', ra='T1', bsel='IMM', cnst=sh),
                    U('ALU', op='ADD', sz='B32', rd='T4', bsel='REG', rb='T7'),
                    U('ALU', op='SUB', sz='B32', rd='T4', bsel='IMM', cnst=n),
                    pushr(sz, 'T0'), pushr(sz, 'T6'),
                    U('UBR', op=11, ra='T1', bt='pd' + lb, ser=1, label='pl' + lb),
                    lin_ld('T7', 'T4', sz=sz), pushr(sz, 'T7'),
                    U('ALU', op='SUB', sz='B32', rd='T4', bsel='IMM', cnst=n), U('ALU', op='DEC', sz='B32', rd='T1'),
                    U('UBR', op=12, bt='pl' + lb, ser=1),
                    pushv(sz, imm='SSEL', sr=1, label='pd' + lb), pushv(sz, imm='NXT'),
                    U('CHK', op=17, rd='T4', ra='T2'),
                    U('FARJ', op=2, sz='B32', ra='T3', rb='T2', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
        gate += [U('CHK', op=5, rd='T4', ra='T2'), lin_ld('T6', 'T4', 4), U('CHK', op=6, ra='T6', rb='T2'), U('CHK', op=27, ra='T6', base='T4', cnst=4, am='LIN', mem='ST'),
                 U('UBR', op=2, ra='T6', bt='in', ser=1), U('UBR', op=1, ra='T5', bt='s32', ser=1)] + \
                same('B16', None) + same('B32', 's32') + sup([
                 # to an inner level: the new stack from the TSS (T0 ESP, T1 SS), its descriptor's address in T7
                 U('CHK', op=7, rd='T7', rb='T6', label='in'), U('MOV', sz='B32', rd='T1', bsel='IMM', cnst=0),
                 lin_ld('T0', 'T7'), lin_ld('T1', 'T7', 4, sz='B16'), U('CHK', op=8, rd='T7', ra='T1', rb='T6'),
                 U('MOV', sz='B32', rd='T6', rb='ESP'),                                  # T6 the old ESP
                 U('MOV', sz='B32', rd='T4', bsel='IMM', cnst=0),                        # (stallw) the parameters'
                 U('MOV', sz='SSZ', rd='T4', rb='T6'),                                   #  offset: SP on a 16-bit SS
                 U('ALU', op='ADD', sz='B32', rd='T4', bsel='IMM', imm='SYSV', cnst=4),  # T4 its linear address
                 U('MOV', sz='B32', rd='ESP', rb='T0'), U('MOV', sz='B32', rd='T0', bsel='IMM', imm='SSEL', sr=2),
                 U('MOVSR', op=5, sz='B16', rb='T1', sr=2, base='T7', am='LIN', mem='LD', mlen='Q8'),
                 U('UBR', op=7, ser=1), lin_ld('T1', 'T7', 4), U('CHK', op=27, ra='T1', base='T7', cnst=4, am='LIN', mem='ST'), U('UBR', op=1, ra='T5', bt='i32', ser=1)] + inner('B16', 2, 'a') + inner('B32', 4, 'i32'))
    ty = 0x1801 if call else 0x1001         # (TSW's T2: bit 11 CALL / an event (link, NT), bit 12 not IRET, bits 4:0 0 an event)
    gate += [U('UBR', op=0, ra='T5', bt='tg', ser=1, label='task'),             # a TSS: DPL >= CPL, RPL
             U('CHK', op=16, ra='T5', rb='T1', cnst=1), dict(U('MOV', sz='B32', rd='T2', bsel='IMM', cnst=ty), jmp='@TSW'),
             lin_ld('T6', 'T4', label='tg'), U('CHK', op=3, rd='T1', ra='T6'),         # a task gate: its TSS
             U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4),
             U('CHK', op=16, ra='T5', rb='T1', cnst=3), dict(U('MOV', sz='B32', rd='T2', bsel='IMM', cnst=ty), jmp='@TSW')]
    return head + code + gate
clr1 = U('MOV', sz='B32', rd='T1', bsel='IMM', cnst=0)
R['JMPFP']   = [U('MOV', sz='OSZW', rd='T0', bsel='IMM', imm='IMM'), U('MOV', sz='B32', rd='T1', bsel='IMM', imm='FSEL')] + farp(False)
R['JMPFMP']  = [clr1, mov_ld('T0', 'EA'), dict(mov_ld('T1', 'EAN', sz='B16'), jmp='@JMPFP+2')]
R['CALLFP']  = [U('MOV', sz='OSZW', rd='T0', bsel='IMM', imm='IMM'), U('MOV', sz='B32', rd='T1', bsel='IMM', imm='FSEL')] + farp(True)
R['CALLFMP'] = [clr1, mov_ld('T0', 'EA'), dict(mov_ld('T1', 'EAN', sz='B16'), jmp='@CALLFP+2')]
# (step 3) protected-mode RETF / RETF n: as IRET's (T0 EIP, T1 CS, T4 / T5 its descriptor; outer: T6 ESP, T7 SS)
def retfp(n):
    return [clr1, U('MOV', sz='B32', rd='T7', bsel='IMM', cnst=0), mov_ld('T0', 'POP'), mov_ld('T1', 'POP', popi=n),
            U('CHK', op=11, rd='T4', ra='T1'), lin_ld('T5', 'T4', 4), U('CHK', op=9, ra='T5', rb='T1'),
            U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),         # (lar4) CS's accessed bit
            U('UBR', op=4, rb='T1', bt='outer', ser=1),
            U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
            mov_ld('T6', 'POP', label='outer'), mov_ld('T7', 'POP'), U('CHK', op=10, rd='T3', ra='T7', rb='T1'),
            U('MOVSR', op=3, sz='B16', rb='T7', sr=2, base='T3', am='LIN', mem='LD', mlen='Q8'),
            lin_ld('T5', 'T3', 4), U('CHK', op=27, ra='T5', base='T3', cnst=4, am='LIN', mem='ST'), U('UBR', op=14, ra='T5', bt='ss32', ser=1),       # (stallw) a 16-bit new SS: SP only
            U('MOV', sz='B16', rd='ESP', rb='T6')] + \
           ([U('ALU', op='ADD', sz='B16', rd='ESP', bsel='IMM', imm='IMM16')] if n else []) + [
            U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
            U('MOV', sz='B32', rd='ESP', rb='T6', label='ss32')] + \
           ([U('ALU', op='ADD', sz='B32', rd='ESP', bsel='IMM', imm='IMM16')] if n else []) + [
            U('FARJ', op=3, sz='OSZW', ra='T0', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1)]
R['RETFP']  = retfp(0)
R['RETFIP'] = retfp(1)
# (step 3) I/O permission (protected mode, CPL > IOPL or V86): the TSS's bitmap; then the instruction (TBL: its own
# micro-op) or its string routine
def ioc(dx):
    port = [U('MOV', sz='B32', rd='T0', bsel='IMM', cnst=0), U('MOV', sz='B16', rd='T0', rb='EDX')] if dx else \
           [U('MOV', sz='B32', rd='T0', bsel='IMM', imm='IMM16'), U('ALU', op='AND', sz='B32', rd='T0', bsel='IMM', cnst=0xFF)]
    return port + [U('CHK', op=31, rd='T4', cnst=2), U('MOV', sz='B32', rd='T5', bsel='IMM', cnst=0), lin_ld('T5', 'T4', sz='B16'),
                   U('CHK', op=31, rd='T6', ra='T5', rb='T0', cnst=0),
                   U('ALU', op='ADD', sz='B32', rd='T6', bsel='IMM', imm='SYSV', cnst=5), lin_ld('T5', 'T6', sz='B16'),
                   U('CHK', op=31, sz='OSZ', ra='T5', rb='T0', cnst=1)]
R['IOCI'] = ioc(0) + [U('TBL', last=1)]
R['IOCD'] = ioc(1) + [U('TBL', last=1)]
for nm in ('INS', 'REPINS', 'OUTS', 'REPOUTS'):
    b = ioc(1); b[-1] = dict(b[-1], jmp='@' + nm); R['IOC' + nm] = b
# (step 3) a task switch (32-bit TSSs). In: T1 the new TSS's selector, T4 its descriptor's address, T5 its high dword,
# T2 the kind (bit 11: CALL / an event - the back link, NT; bit 12 clear: IRET; bits 4:0 zero: an event).
def lst(rb, off, sz='B32', **k): return U('MOV', sz=sz, rb=rb, base='T6', am='LIN', cnst=off, mem='ST', **k)
def lstv(imm, off, sz='B32', **k): return U('MOV', sz=sz, bsel='IMM', imm=imm, base='T6', am='LIN', cnst=off, mem='ST', **k)
GPR = ['EAX', 'ECX', 'EDX', 'EBX', 'ESP', 'EBP', 'ESI', 'EDI']
def segload(r, n):      # load segment register r from the new TSS (T6) with its checks (T0, T4, T5)
    return [clr('T0'), lin_ld('T0', 'T6', 0x48 + 4 * r, sz='B16'),
            U('CHK', op=25, rd='T4', ra='T0', sr=r), U('UBR', op=8, ra='T0', bt='sn%d' % n, ser=1), lin_ld('T5', 'T4', 4),
            U('CHK', op=26, ra='T5', rb='T0', sr=r), U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),
            U('MOVSR', sz='B16', rb='T0', sr=r, base='T4', am='LIN', mem='LD', mlen='Q8', jmp='sd%d' % n),
            U('MOVSR', op=2, sz='B16', rb='T0', sr=r, label='sn%d' % n),
            U('NOP', label='sd%d' % n)]
R['TSW'] = [U('MOV', sz='B32', rd='T6', bsel='IMM', imm='SYSV', cnst=5),        # the old TSS: the state
            lstv('NXT', 0x20), U('UBR', op=9, ra='T2', bt='fi', ser=1),
            U('RDFL', op=1, sz='B32', base='T6', am='LIN', cnst=0x24, mem='ST', jmp='fd'),
            U('RDFL', op=2, sz='B32', base='T6', am='LIN', cnst=0x24, mem='ST', label='fi'),
            lst('EAX', 0x28, label='fd')] + [lst(r, 0x28 + 4 * k) for k, r in enumerate(GPR) if k] + \
           [lstv('SSEL', 0x48 + 4 * r, sz='B16', sr=r) for r in range(6)] + [
            U('MOV', sz='B32', rd='T0', bsel='IMM', imm='SYSV', cnst=6),          # T0 the old TSS's selector
            U('UBR', op=1, ra='T2', bt='nb', ser=1),                              # JMP / IRET: the old one not busy
            U('CHK', op=17, rd='T7', ra='T0'), lin_ld('T3', 'T7', 4),
            U('ALU', op='XOR', sz='B32', rd='T3', bsel='IMM', cnst=0x200),
            U('MOV', sz='B32', rb='T3', base='T7', am='LIN', cnst=4, mem='ST'),
            U('UBR', op=9, ra='T2', bt='ni', ser=1, label='nb'),                  # not IRET: the new one busy
            U('ALU', op='OR', sz='B32', rd='T5', bsel='IMM', cnst=0x200),
            U('MOV', sz='B32', rb='T5', base='T4', am='LIN', cnst=4, mem='ST'),
            U('MOVCR', op=6, rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', label='ni'), U('UBR', op=7, ser=1),   # TR
            U('MOV', sz='B32', rd='T6', bsel='IMM', imm='SYSV', cnst=5),          # the new TSS
            U('UBR', op=1, ra='T2', bt='lk', ser=1), U('NOP', jmp='cr'),
            lst('T0', 0, sz='B16', label='lk'),                                   # CALL / an event: the back link
            lin_ld('T7', 'T6', 0x1C, label='cr'), U('MOVCR', sr=3, sz='B32', rb='T7'), U('UBR', op=7, ser=1),     # CR3
            lin_ld('T3', 'T6', 0x20), lin_ld('T7', 'T6', 0x24),                   # T3 EIP, T7 EFLAGS (+ NT: CALL / an event)
            U('ALU', op='AND', sz='B32', rd='T0', ra='T2', bsel='IMM', cnst=0x800),
            U('ALU', op='SHL', sz='B32', rd='T0', bsel='IMM', cnst=3), U('ALU', op='OR', sz='B32', rd='T7', rb='T0')] + \
           [lin_ld(r, 'T6', 0x28 + 4 * k) for k, r in enumerate(GPR)] + [
            clr('T0'), lin_ld('T0', 'T6', 0x60, sz='B16'),                       # LDTR
            U('UBR', op=8, ra='T0', bt='ln', ser=1), U('CHK', op=17, rd='T4', ra='T0'),
            U('MOVCR', op=4, rb='T0', base='T4', am='LIN', mem='LD', mlen='Q8', jmp='sg'),
            U('MOVCR', op=5, rb='T0', label='ln'),
            U('UBR', op=6, ra='T7', bt='v86', ser=1, label='sg'),   # (and the LDT committed)
            clr('T1'), lin_ld('T1', 'T6', 0x4C, sz='B16'), U('MOVCR', op=9, rb='T1')] + \
           sum([[lin_ld('T0', 'T6', 0x48 + 4 * r, sz='B16'), U('MOVSR', op=2, sz='B16', rb='T0', sr=r)] for r in (0, 2, 3, 4, 5)], []) + [
            U('MOVCR', op=8), U('WRFL', op=7, sz='B32', rb='T7'),               # CR0.TS; EFLAGS
            U('UBR', op=13, ser=1)] + \
           segload(2, 0) + [U('UBR', op=13, ser=1)] + \
           sum([segload(r, n + 1) for n, r in enumerate((0, 3, 4, 5))], []) + [
            # (seglim) a second checkpoint behind SS: the undo of a later segment's fault put the null SS back, and the
            # fault's delivery in the new task pushed through it (base 0; with limit checks: #SS, #DF)
            # (the raw selectors first, the checkpoint: a fault in the segment loads is the new task's, as QEMU)
            U('UBR', op=11, ra='T2', bt='ep', ser=1), U('NOP', jmp='fj'),
            pushv('B32', imm='ERR', eve=1, label='ep'),                           # an event's error code
            U('CHK', op=11, rd='T4', ra='T1', label='fj'), lin_ld('T5', 'T4', 4), U('CHK', op=27, ra='T5', base='T4', cnst=4, am='LIN', mem='ST'),
            U('FARJ', op=6, sz='B32', ra='T3', rb='T1', base='T4', am='LIN', mem='LD', mlen='Q8', ser=1, last=1),
            # to V86 mode
            clr('T1', label='v86'), lin_ld('T1', 'T6', 0x4C, sz='B16')] + \
           sum([[lin_ld('T0', 'T6', 0x48 + 4 * r, sz='B16'), U('MOVSR', op=4, sz='B16', rb='T0', sr=r)] for r in (0, 2, 3, 4, 5)], []) + [
            U('MOVCR', op=8), U('WRFL', op=7, sz='B32', rb='T7'),
            U('FARJ', op=4, sz='B32', ra='T3', rb='T1', ser=1, last=1)]
R['ARPLR']  = [U('CHK', op=24, sz='B16', rd='RM', rb='REG', fw=1, last=1)]
R['ARPLM']  = [mov_ld('T0', 'EA', sz='B16'), U('CHK', op=24, sz='B16', rd='T0', rb='REG', fw=1),
               mov_st('T0', 'EA', sz='B16', last=1)]
R['SGDT']   = [U('MOV', sz='B16', bsel='IMM', imm='SYSV', cnst=0, am='EA', mem='ST'),
               U('MOV', sz='B32', bsel='IMM', imm='SYSV', cnst=1, am='EA2', mem='ST', last=1)]
R['SIDT']   = [U('MOV', sz='B16', bsel='IMM', imm='SYSV', cnst=2, am='EA', mem='ST'),
               U('MOV', sz='B32', bsel='IMM', imm='SYSV', cnst=3, am='EA2', mem='ST', last=1)]

# ----------------------------------------------------------------------------------------------- CPU586
# (CPU586: the Pentium personality, core3-work/runs/pentium_spec.md) the routines of RDTSC, RDMSR, WRMSR and
# CMPXCHG8B. They are assembled after the 486's routines and written inside `ifdef CPU586 (the ROM words and the
# entries): without the define the ROM is the 486's, word for word. D2 enters them by a trampoline (an always-taken
# C_UBR from its table, c3_decode), not through ment().
R5 = {}
tsc = [U('MOV', sz='B32', rd='EAX', bsel='IMM', imm='SYSV', cnst=8),            # SYSV 8: TSC[31:0] (D2 latches [63:32])
       U('MOV', sz='B32', rd='EDX', bsel='IMM', imm='SYSV', cnst=9, last=1)]    # SYSV 9: the latched TSC[63:32]
R5['RDTSC'] = [U('CHK', op=14)] + cp(tsc)                                      # CHK 14: CR4.TSD and CPL > 0 -> #GP(0)
R5['RDMSR'] = [U('CHK', op=12, ra='ECX')] + cp(tsc)                            # CHK 12: CPL > 0 or ECX != 10h -> #GP(0)
R5['WRMSR'] = [U('CHK', op=12, ra='ECX'),
               U('MOVCR', op=10, sz='B32', rb='EAX'),                           # W: the low half
               U('MOVCR', op=11, sz='B32', rb='EDX', ser=1, last=1)]            # W: the TSC loaded with EDX:EAX
# CMPXCHG8B m64: both halves loaded with write intent first (SDB on a load: c3_dmem / c3_commit check write permission
# and set Dirty on both pages), so a fault leaves memory and registers untouched; then ZF alone, the two stores (the
# old value back when not equal) and EDX:EAX <- m64 when not equal
R5['CX8'] = [U('MOV', sz='B32', rd='T0', bsel='MEM', am='EA', mem='LD', mlen='D4', sdb=1),
             U('MOV', sz='B32', rd='T1', bsel='MEM', am='EA2', mem='LD', mlen='D4', sdb=1),     # (EA2: EA + 4 for 0F C7)
             U('ALU', op='XOR', sz='B32', rd='T2', ra='T0', rb='EAX'),
             U('ALU', op='XOR', sz='B32', rd='T3', ra='T1', rb='EDX'),
             U('CHK', op=15, ra='T2', rb='T3', fw=1),                           # CHK 15: ZF = (A | B) == 0
             U('CMOV', cc=4, sz='B32', ra='T0', rb='EBX', am='EA', mem='ST', mlen='D4'),
             U('CMOV', cc=4, sz='B32', ra='T1', rb='ECX', am='EA2', mem='ST', mlen='D4'),
             U('CMOV', cc=5, sz='B32', rd='EAX', rb='T0'),
             U('CMOV', cc=5, sz='B32', rd='EDX', rb='T1', last=1)]

# ----------------------------------------------------------------------------------------------- assemble
def assemble(R):
    words, entry, a = [], {}, 0
    for name, body in R.items(): entry[name] = a; a += len(body)
    for name, body in R.items():
        labels = {}
        for k, x in enumerate(body):
            if x.get('label'): labels[x['label']] = entry[name] + k
        for k, x in enumerate(body):
            if x.get('bt'): x['w'] = dict(x['w'], NXT=labels[x['bt']])      # (C_UBR: the target, D2 puts it in IMM)
        for k, x in enumerate(body):
            w = dict(x['w'])
            if x.get('jmp'):                # (a label, or '@ROUTINE[+k]': a word of another routine - a shared tail)
                j = x['jmp']
                if j[0] == '@': nm_, _, off = j[1:].partition('+'); tgt = entry[nm_] + int(off or 0)
                else: tgt = labels[j]
                w['JMP'] = 1; w['NXT'] = tgt
            if x.get('rpt'): w['RPT'] = 1; w['NXT'] = labels[x['rpt']]
            words.append(w)
    assert len(words) <= 1024, len(words)
    return words, entry

def pack(w):
    v, pos = 0, 0
    for f, n in FIELDS:
        assert 0 <= w[f] < (1 << n), (f, w[f])
        v |= w[f] << pos; pos += n
    return v

def main():
    words, entry = assemble(R)
    words5, entry5 = assemble(dict(list(R.items()) + list(R5.items())))     # (CPU586: the same words, then R5's)
    assert words5[:len(words)] == words and all(entry5[n] == a for n, a in entry.items())
    d = os.path.join(ROOT, 'hw/rtl/cpu/core3')
    with open(os.path.join(d, 'c3_uentry.vh'), 'w') as f:
        f.write('// Generated by tools/core3/ucode.py - do not edit. Core 3 microcode: entry addresses, word fields.\n')
        f.write('`ifndef C3_UENTRY_VH\n`define C3_UENTRY_VH\n')
        for n, a in entry.items(): f.write('`define UE_%-10s 10\'d%d\n' % (n, a))
        f.write('`ifdef CPU586\n')
        for n in R5: f.write('`define UE_%-10s 10\'d%d\n' % (n, entry5[n]))
        f.write('`endif\n')
        pos = 0
        for fn, n in FIELDS:
            f.write('`define UF_%-5s %d:%d\n' % (fn, pos + n - 1, pos)); pos += n
        f.write('`define UWW %d\n`endif\n' % WW)
    with open(os.path.join(d, 'c3_urom.v'), 'w') as f:
        f.write('// Generated by tools/core3/ucode.py - do not edit. Core 3 microcode ROM: %d words of %d bits\n' % (len(words), WW))
        f.write('// (a case table in a clocked block: inferred as block RAM with a registered output).\n')
        f.write('module c3_urom(input clk, input en, input [9:0] addr, output reg [%d:0] q);\n' % (WW - 1))
        f.write('(* rom_style = "block" *) reg [%d:0] w;\n' % (WW - 1))
        f.write('always @(*) case(addr)\n')
        for a, w in enumerate(words):
            f.write("    10'd%d: w = %d'h%x;\n" % (a, WW, pack(w)))
        f.write('`ifdef CPU586\n')
        for a in range(len(words), len(words5)):
            f.write("    10'd%d: w = %d'h%x;\n" % (a, WW, pack(words5[a])))
        f.write('`endif\n')
        f.write("    default: w = %d'h0;\nendcase\n" % WW)
        f.write('always @(posedge clk) if(en) q <= w;\nendmodule\n')
    print('%d words, %d bits, %d routines (CPU586: %d words, %d routines)' % (len(words), WW, len(entry), len(words5), len(entry5)))

if __name__ == '__main__':
    main()
