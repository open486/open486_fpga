#!/usr/bin/env python3
"""FPU3N microcode assembler: decode table + micro-op sequences + constants for hw/rtl/fpu3/fpu3n_ctl.v.

  fpu3n_ucode.py [OUTDIR]          (default hw/rtl/fpu3)

Writes
  fpu3n_uop.vh    field positions, enumerations, the decode-entry function, constant indices (included by fpu3n_ctl)
  fpu3n_urom.v    fpu3n_urom: the micro-op ROM (512 x UW, block RAM, registered output);
                  fpu3n_krom: the constant ROM (256 x 80, two read ports, block RAM)

The micro-op word is horizontal (docs/CORE3_FPU.md, "FPU3N control: as built"). Entries 0..199 are the first micro-op
of each instruction, at fpu3n_entry(opcode); the routines follow. The transcendental programs are translated from
tools/fpu_ucode.py (the same operations in the same order, the same constants), so their results stay identical.
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fpu_ucode as OLD

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')

# ------------------------------------------------------------------------------------------------ fields
# (90 MHz) microcode word bits also read from a LUT ROM copy (fpu3n_urom qk): (field, bit within it). The two that
# started every FPU path within 0.15 ns at 90 MHz (C3x1): asel[1] and mk1[2].
FAST = [('asel', 1), ('mk1', 2)]
FIELDS = [  # name, width (LSB first)
    ('seq', 3), ('cond', 6), ('tgt', 10), ('chk', 6), ('drn', 1), ('snap', 1), ('act', 2), ('exop', 5), ('fmt', 2),
    ('cwk', 1), ('den', 2), ('asel', 5), ('bsel', 5), ('dsel', 5), ('rik', 1), ('xf', 4), ('sv', 1), ('mk1', 4),
    ('mk2', 2), ('td', 2), ('setf', 7), ('c1op', 3), ('ccop', 3), ('ccv', 3), ('fl', 1), ('rnf', 3),
    ('isf', 4), ('obgo', 1), ('skp', 1), ('k', 8), ('aux', 3), ('qs', 1),
]
FPOS = {}
_p = 0
for _n, _w in FIELDS:
    FPOS[_n] = (_p, _w); _p += _w
UW = _p

SEQ = dict(NXT=0, END=1, JMP=2, BR=3, BRN=4, IDLE=5, LOOP=6)
ACT = dict(NONE=0, EX=1, MOV=2)
SEL = dict(NONE=0, ST0=1, ST1=2, STI=3, PUSH=4, MS=16, OB=17, M32R=18, M64R=19, M80=20, MI16=21, MI32=22, MI64=23,
           KON=24, KP=25, KDIG=26, IMG=27, MQ=28, KON1=29)
for _i in range(8): SEL['T%d' % _i] = 8 + _i
XF = dict(KEEP=0, CHS=1, ABS=2, SETS=3, SGNB=4, QUIET=5, XEXP=6, SIG=7, MLOG=8, CHSC=9, SGNC=10, SGNNC=11)
MKK = dict(K0=0, K1=1, KNEW=2, KI=3)
TD = {0: 0, 1: 1, 2: 2, -1: 3}
C1 = dict(KEEP=0, ZERO=1, ONE=2, SIGNA=3, EX=4, Q=5)
CC = dict(KEEP=0, SET=1, SETC2=2, EX=3, XAM=4, Q=5, UC=6)
RNF = dict(NONE=0, XCH=1, FLDCW=2, FLDENV=3, FINIT=4, FCLEX=5)
ISF = dict(NONE=0, XAM=1, ENV=2, ENVM=3, IMGW=4, CWOUT=5, SWOUT=6, AXOUT=7, SCALEN=8, PREMD=9, TRIGD=10, TRIGQ=11,
           BCDS=12, UQ0=13, CLS=14)
AUX = dict(NONE=0, SETLC=1, HSET=2, KPINC=3, SETUF=4)
CHK = dict(c0=1, c1=2, ci=4, cn=8, cm=16, cs=32)
EXOP = dict(ADD=0, SUB=1, MUL=2, DIV=3, SQRT=4, ROUND=5, RNDINT=6, RNDINT_ND=7, SCALE=8, PREM=9, PREM1=10, CMP=11,
            UCMP=12, CVT=13, FIST=14, LDF=15)
SETF = dict(IE=1, DE=2, ZE=4, OE=8, UE=16, PE=32, SF=64)
COND = dict(FALSE=0, E0=1, E1=2, EI=3, ENF=4, IM=5, DM=6, ZM=7, MD=8, MSN=9, MSIGN=10, UF_TAN=11, UF_LP1=12,
            UF_SWAP=13, UF_XNEG=14, UF_USX=15, UT_SIN=16, UT_COS=17, UT_SC=18, UT_TAN=19, UT_F2X=20, UT_YL=21,
            UT_AT=22, UC_GT=23, UWR=24, QRND=25,
            A_ZERO=32, A_DEN=33, A_INF=34, A_NAN=35, A_SNB=36, A_NB=37, A_BAD=38, A_SIGN=39, B_ZERO=40, B_DEN=41,
            B_INF=42, B_NAN=43, B_BAD=44, B_SIGN=45, A_BIG63=46, A_LTHALF=47, A_LT1=48, A_GT1=49, A_ONE=50,
            A_BIG0=51, A_GTP4=52, ANY_BAD=53, ANY_NB=54, ANY_DEN=55, SXOR=56, S1XLT=57, P_LTM1=58, P_EQM1=59,
            P_GE64=60, UQ0=61, UQ1=62, UQX=63)
DRAIN_CONDS = {'UC_GT', 'UWR', 'QRND'}          # results of the datapath: the branch waits until it is idle
UF = dict(TAN=1, LP1=2, SWAP=4, XNEG=8, USX=16)
UT = dict(SIN=0, COS=1, SC=2, TAN=3, F2X=4, YL=5, AT=6)

# ------------------------------------------------------------------------------------------------ constants
KROM = [OLD.ext(v) for (_, v) in OLD.K]          # 0..: the transcendental constants (same indices as fpu_ucode)
KIDX = {}
def kon(name, val):
    KIDX[name] = len(KROM); KROM.append(val); return KIDX[name]
ONE_V = (0x3FFF << 64) | (1 << 63)
INDEF_V = (1 << 79) | (0x7FFF << 64) | 0xC000000000000000
kon('ZERO', 0); kon('ONE', ONE_V); kon('INF', (0x7FFF << 64) | (1 << 63)); kon('INDEF', INDEF_V)
kon('PI', 0x4000C90FDAA22168C235); kon('PI2', 0x3FFFC90FDAA22168C235); kon('PI4', 0x3FFEC90FDAA22168C235)
kon('3PI4', 0x400096CBE3F9990E91A8)
kon('P1', 0x3FFFC90FDAA22168C235)                # pi/2 rounded to 64 bits (the reduction divisor, fpu.v AB_PI4)
kon('2P64', ((0x3FFF + 64) << 64) | (1 << 63))
kon('TEN', ((0x3FFF + 3) << 64) | (0xA << 60))
kon('IND32', 0xFFC00000); kon('IND64', 0xFFF8000000000000); kon('IM16', 0x8000); kon('IM32', 0x80000000)
kon('IM64', 0x8000000000000000); kon('BCDIND', (0xFFFF << 64) | (0xC0000000 << 32))
CHI = {1: (0x4000, 0xD49A784BCD1B8AFE), 2: (0x3FFF, 0xB8AA3B295C17F0BB), 3: (0x4000, 0xC90FDAA22168C234),
       4: (0x3FFD, 0x9A209A84FBCFF798), 5: (0x3FFE, 0xB17217F7D1CF79AB)}
CLO = {1: (0x4000 - 65, 0x9257EDFE9B5FB698), 2: (0x3FFF - 64, 0xBE87FED0691D3E88), 3: (0x4000 - 64, 0xC4C6628B80DC1CD1),
       4: (0x3FFD - 64, 0x8F8959AC0B7C9178), 5: (0x3FFE - 64, 0xC9E3B39803F2F6AF)}
for _r in range(1, 6):
    kon('CHI%d' % _r, (CHI[_r][0] << 64) | CHI[_r][1]); kon('CLO%d' % _r, (CLO[_r][0] << 64) | CLO[_r][1])
DIG_BASE = len(KROM)
for _d in range(16):                             # FBLD digits 0..15 (invalid digits count as their value, as fpu.v)
    kon('DIG%d' % _d, 0 if _d == 0 else (((0x3FFF + _d.bit_length() - 1) << 64) | (_d << (64 - _d.bit_length()))))
assert len(KROM) <= 256

# ------------------------------------------------------------------------------------------------ assembler
PROG = {}        # address -> fields dict
LBL = {}
ENTRY_BASE = 0
IDLE_ADDR = 200
pc = [IDLE_ADDR]


def uop(**f):
    return f


def emit(label=None, **f):
    if label: LBL[label] = pc[0]
    PROG[pc[0]] = f
    pc[0] += 1


def label(name):
    LBL[name] = pc[0]


uniq = [0]
def L(prefix='L'):
    uniq[0] += 1
    return '%s_%d' % (prefix, uniq[0])


def pack(f, addr):
    v = {n: 0 for n, _ in FIELDS}
    for key, val in f.items():
        if key == 'chk':
            v['chk'] = sum(CHK[c] for c in val.split()) if val else 0
        elif key == 'setf':
            v['setf'] = sum(SETF[c] for c in val.split()) if val else 0
        elif key in ('seq',): v['seq'] = SEQ[val]
        elif key == 'act': v['act'] = ACT[val]
        elif key == 'op': v['exop'] = EXOP[val]; v['act'] = ACT['EX']
        elif key in ('a', 'b', 'd'): v[{'a': 'asel', 'b': 'bsel', 'd': 'dsel'}[key]] = SEL[val]
        elif key == 'xf': v['xf'] = XF[val]
        elif key == 'mk1':
            k, b = val; v[key] = 8 | (MKK[k] << 1) | b
        elif key == 'mk2':
            v['mk2'] = {('K0', 1): 1, ('K1', 1): 2}[val]
        elif key == 'cls':
            if val: assert v['isf'] == 0 and 'isf' not in f; v['isf'] = ISF['CLS']
        elif key == 'pw':
            pass
        elif key == 'td': v['td'] = TD[val]
        elif key == 'c1': v['c1op'] = C1[val]
        elif key == 'cc': v['ccop'] = CC[val]
        elif key == 'rnf': v['rnf'] = RNF[val]
        elif key == 'isf': v['isf'] = ISF[val]
        elif key == 'aux': v['aux'] = AUX[val]
        elif key == 'cond': v['cond'] = COND[val]
        elif key == 'tgt': v['tgt'] = LBL[val] if isinstance(val, str) else val
        elif key == 'ri': v['rik'] = 1; v['k'] = val
        elif key == 'kn': v['k'] = KIDX[val]
        elif key == 'pop':                         # pops: marks + top delta (pw: only when written)
            if val == 1: v['mk2'] = 1; v['td'] = TD[1]
            elif val == 2: v['mk1'] = 8 | (MKK['K0'] << 1) | 1; v['mk2'] = 2; v['td'] = TD[2]
        elif key == 'push':                        # push: top - 1, the new slot not empty
            if val: v['mk1'] = 8 | (MKK['KNEW'] << 1) | 0; v['td'] = TD[-1]
        else:
            v[key] = val
    c = f.get('cond')
    if c is not None:
        if c in DRAIN_CONDS: v['drn'] = 1
    w = 0
    for n, wd in FIELDS:
        assert 0 <= v[n] < (1 << wd), (addr, n, v[n])
        w |= v[n] << FPOS[n][0]
    return w


# ------------------------------------------------------------------------------------------------ decode index
RMSEL = [(1, 2), (1, 4), (1, 5), (1, 6), (1, 7), (3, 4), (2, 5), (6, 3), (7, 4)]   # register forms selected by rm


def entry_index(esc, mod_mem, reg, rm):
    if mod_mem: return esc * 8 + reg
    if (esc, reg) in RMSEL: return 128 + 8 * RMSEL.index((esc, reg)) + rm
    return 64 + esc * 8 + reg


def ent(esc, mem, reg, rm=None):
    return entry_index(esc, mem, reg, rm or 0)


ENT = {}                                          # entry index -> fields (or a callable producing them later)


def E(esc, mem, reg, rm=None, **f):
    i = entry_index(esc, mem, reg, rm or 0)
    assert i not in ENT, (esc, mem, reg, rm)
    if f.get('seq', 'NXT') == 'NXT':             # it continues: the entry jumps to it (entries are a table)
        l = L('E')
        ENT[i] = dict(seq='JMP', tgt=l)
        emit(l, **f)
    else:
        ENT[i] = f


# ------------------------------------------------------------------------------------------------ common routines
emit(seq='IDLE')                                  # IDLE_ADDR: dispatch the next instruction
emit('END0', seq='END')
emit('C1Z_END', c1='ZERO', seq='END')
emit('SKIP_END', skp=1, seq='END')
emit('DEONLY', setf='DE', seq='END')
# push to a full slot: IE, SF, C1 = 1; masked: the indefinite pushed
emit('PUSH_OVF', setf='IE SF', c1='ONE', seq='BRN', cond='IM', tgt='END0')
emit(a='KON', kn='INDEF', act='MOV', d='PUSH', push=1, seq='END')
# ST0 empty for an operation writing ST0: IE, SF; masked: ST0 = indefinite
emit('UF_ST0', setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
emit(a='KON', kn='INDEF', act='MOV', d='ST0', mk1=('K0', 0), seq='END')


def uf_cmp(npop):                                 # compare with an empty operand: IE, SF, CC = 111; masked: the pops
    l = L('UFC')
    if npop == 0:
        emit(l, setf='IE SF', cc='SET', ccv=7, c1='ZERO', seq='END')
    else:
        emit(l, setf='IE SF', cc='SET', ccv=7, c1='ZERO', seq='BRN', cond='IM', tgt='END0')
        emit(pop=npop, seq='END')
    return l


UFC = {n: uf_cmp(n) for n in (0, 1, 2)}


def uf_store(ind, pop):                           # a store of an empty ST0: IE, SF; masked: the indefinite stored
    l = L('UFS')
    emit(l, setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='SKIP_END')
    emit(a='KON', kn=ind, act='MOV', d='OB', pop=1 if pop else 0, obgo=1, seq='END')
    return l


def uf_arith_reg(dst, pop):                       # register arithmetic with an empty operand
    l = L('UFA')
    emit(l, setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
    f = dict(a='KON', kn='INDEF', act='MOV', d=dst, mk1=('K0' if dst == 'ST0' else 'KI', 0), seq='END')
    if pop: f.update(mk2=('K0', 1), td=1)
    emit(**f)
    return l


# ------------------------------------------------------------------------------------------------ memory forms
ARITH = {0: ('ADD', False), 1: ('MUL', False), 4: ('SUB', False), 5: ('SUB', True), 6: ('DIV', False), 7: ('DIV', True)}

for esc, src, isint in ((0, 'M32R', False), (4, 'M64R', False), (2, 'MI32', True), (6, 'MI16', True)):
    for reg in range(8):
        if reg in (2, 3):                         # FCOM / FCOMP (FICOM / FICOMP)
            pop = 1 if reg == 3 else 0
            cmpf = dict(op='CMP', fl=1, cc='EX', c1='ZERO', pw=1 if pop else 0, pop=pop, seq='END')
            if not isint:
                fl_ = L('FCM')
                E(esc, True, reg, a='ST0', b=src, chk='c0 cm', tgt=fl_, **cmpf)
                emit(fl_, seq='BR', cond='E0', tgt=UFC[pop])
                emit(op='CVT', a=src, fmt=1, d='MS')
                emit(a='ST0', b='MS', den=2, **cmpf)
            else:
                l2 = L('FICM')
                E(esc, True, reg, op='CVT', a=src, fmt=0, d='MS', c1='ZERO', seq='JMP', tgt=l2)
                emit(l2, a='ST0', b='MS', chk='c0', tgt=UFC[pop], **dict(cmpf, seq='END'))
        else:
            op, rev = ARITH[reg]
            af = dict(op=op, d='ST0', fl=1, c1='EX', seq='END')
            ab = lambda s: dict(a=s, b='ST0') if rev else dict(a='ST0', b=s)
            if not isint:
                fl_ = L('FAM')
                E(esc, True, reg, chk='c0 cm', tgt=fl_, **dict(af, **ab(src)))
                emit(fl_, seq='BR', cond='E0', tgt='UF_ST0')
                emit(op='CVT', a=src, fmt=1, d='MS')
                emit(den=1 if rev else 2, **dict(af, **ab('MS')))
            else:
                l2 = L('FIAM')
                E(esc, True, reg, op='CVT', a=src, fmt=0, d='MS', seq='JMP', tgt=l2)
                emit(l2, chk='c0', tgt='UF_ST0', **dict(af, **ab('MS')))


def fld_mem(esc, src):
    f = L('FLDM'); sn = L('FLDSN')
    E(esc, True, 0, act='MOV', a=src, d='PUSH', push=1, c1='ZERO', chk='cn cm cs', tgt=f, seq='END')
    emit(f, c1='ZERO', seq='BR', cond='ENF', tgt='PUSH_OVF')
    emit(seq='BR', cond='MSN', tgt=sn)
    emit(setf='DE', op='CVT', a=src, fmt=1, d='PUSH', push=1, seq='END')
    emit(sn, setf='IE', seq='BRN', cond='IM', tgt='END0')
    emit(act='MOV', a=src, xf='QUIET', d='PUSH', push=1, seq='END')


def fst_mem(esc, reg, fmt, ind):
    pop = reg == 3
    E(esc, True, reg, drn=1, snap=1, obgo=1, op='ROUND', a='ST0', fmt=fmt, d='OB', fl=1, c1='EX', pw=1 if pop else 0,
      pop=1 if pop else 0, chk='c0', tgt=uf_store(ind, pop), seq='END')


def fist_mem(esc, reg, fmt, ind, pop):
    E(esc, True, reg, drn=1, snap=1, obgo=1, op='FIST', a='ST0', fmt=fmt, d='OB', fl=1, c1='EX', pw=1 if pop else 0,
      pop=1 if pop else 0, chk='c0', tgt=uf_store(ind, pop), seq='END')


def fild(esc, reg, src):
    E(esc, True, reg, op='CVT', a=src, fmt=0, d='PUSH', push=1, c1='ZERO', chk='cn', tgt='PUSH_OVF', seq='END')


# ESC 1
fld_mem(1, 'M32R')
E(1, True, 1, c1='ZERO', seq='END')
fst_mem(1, 2, 1, 'IND32'); fst_mem(1, 3, 1, 'IND32')
E(1, True, 4, drn=1, rnf='FLDENV', seq='END')                                 # FLDENV
E(1, True, 5, drn=1, rnf='FLDCW', seq='END')                                  # FLDCW
E(1, True, 6, drn=1, snap=1, isf='ENVM', obgo=1, seq='END')                   # FNSTENV
E(1, True, 7, drn=1, snap=1, isf='CWOUT', obgo=1, seq='END')                  # FNSTCW
# ESC 3
fild(3, 0, 'MI32')
fist_mem(3, 2, 1, 'IM32', False); fist_mem(3, 3, 1, 'IM32', True)
E(3, True, 5, act='MOV', a='M80', d='PUSH', push=1, c1='ZERO', chk='cn', tgt='PUSH_OVF', seq='END')    # FLD m80
E(3, True, 7, drn=1, snap=1, act='MOV', a='ST0', d='OB', pop=1, obgo=1, c1='ZERO', chk='c0',
  tgt=uf_store('INDEF', True), seq='END')                                     # FSTP m80
for r in (1, 4, 6): E(3, True, r, c1='ZERO', seq='END')
# ESC 5
fld_mem(5, 'M64R')
fst_mem(5, 2, 2, 'IND64'); fst_mem(5, 3, 2, 'IND64')
l = L('FRSTOR')
E(5, True, 4, drn=1, rnf='FLDENV', seq='JMP', tgt=l)                          # FRSTOR
label(l)
for r in range(8): emit(act='MOV', a='IMG', ri=r, d='STI')
emit(drn=1, seq='END')
l = L('FSAVE')
E(5, True, 6, drn=1, snap=1, isf='ENV', seq='JMP', tgt=l)                     # FNSAVE
label(l)
for r in range(8): emit(isf='IMGW', a='STI', ri=r)
emit(drn=1, rnf='FINIT', obgo=1, seq='END')
E(5, True, 7, drn=1, snap=1, isf='SWOUT', obgo=1, seq='END')                  # FNSTSW m16
for r in (1, 5): E(5, True, r, c1='ZERO', seq='END')
# ESC 7
fild(7, 0, 'MI16'); fild(7, 5, 'MI64')
fist_mem(7, 2, 0, 'IM16', False); fist_mem(7, 3, 0, 'IM16', True); fist_mem(7, 7, 2, 'IM64', True)
for r in (1,): E(7, True, r, c1='ZERO', seq='END')
# FBLD: acc = acc * 10 + digit, 18 digits (exact in the datapath), then pushed with the BCD sign
l0 = L('FBLD'); lb = L('FBLDL')
E(7, True, 4, c1='ZERO', aux='SETLC', k=17, seq='JMP', tgt=l0)
emit(l0, act='MOV', a='KDIG', d='T0', seq='LOOP', tgt=lb)
lx = L('FBLDX')
emit(seq='JMP', tgt=lx)
emit(lb, op='MUL', a='T0', b='KON', kn='TEN', d='T0', cwk=1)
emit(op='ADD', a='T0', b='KDIG', d='T0', cwk=1, seq='LOOP', tgt=lb)
emit(lx, act='MOV', a='T0', xf='SGNC', cond='MSIGN', d='PUSH', push=1, chk='cn', tgt='PUSH_OVF', seq='END')
# FBSTP
lb = L('FBSTPB'); ufs = uf_store('BCDIND', True)
E(7, True, 6, drn=1, snap=1, op='FIST', a='ST0', fmt=3, d='T7', cc='UC', fl=1, c1='EX', chk='c0', tgt=ufs)
emit(seq='BRN', cond='UWR', tgt=lb)
emit(isf='BCDS', a='T7', pop=1, obgo=1, seq='END')
emit(lb, seq='BRN', cond='IM', tgt='SKIP_END')
emit(act='MOV', a='KON', kn='BCDIND', d='OB', pop=1, obgo=1, seq='END')

# ------------------------------------------------------------------------------------------------ register forms
def arith_reg(esc, reg):
    op, _ = ARITH[reg]
    if esc == 0:
        rev = reg in (5, 7)
        ab = dict(a='STI', b='ST0') if rev else dict(a='ST0', b='STI')
        dst, pop = 'ST0', 0
    else:
        st0first = reg in (4, 6)
        ab = dict(a='ST0', b='STI') if st0first else dict(a='STI', b='ST0')
        dst, pop = 'STI', 1 if esc == 6 else 0
    E(esc, False, reg, op=op, d=dst, fl=1, c1='EX', pw=pop, pop=pop, chk='c0 ci', tgt=uf_arith_reg(dst, pop),
      seq='END', **ab)


def cmp_reg(esc, reg, rm=None, npop=0, op='CMP'):
    E(esc, False, reg, rm, op=op, a='ST0', b='STI', fl=1, cc='EX', c1='ZERO', pw=1 if npop else 0, pop=npop,
      chk='c0 ci', tgt=UFC[npop], seq='END')


def fst_reg(esc, reg, pop):
    f = dict(act='MOV', a='ST0', d='STI', mk1=('KI', 0), c1='ZERO', chk='c0', seq='END')
    l = L('FSTR')
    if pop: f.update(mk2=('K0', 1), td=1)
    E(esc, False, reg, tgt=l, **f)
    emit(l, setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
    g = dict(act='MOV', a='KON', kn='INDEF', d='STI', mk1=('KI', 0), seq='END')
    if pop: g.update(mk2=('K0', 1), td=1)
    emit(**g)


for esc in (0, 4, 6):
    for reg in (0, 1, 4, 5, 6, 7): arith_reg(esc, reg)
cmp_reg(0, 2); cmp_reg(0, 3, npop=1); cmp_reg(4, 2); cmp_reg(4, 3, npop=1); cmp_reg(6, 2, npop=1)
for rm in range(8):
    if rm == 1: cmp_reg(6, 3, 1, npop=2)
    else: E(6, False, 3, rm, c1='ZERO', seq='END')

# D9
lf = L('FLDI'); lu = L('FLDIU')
E(1, False, 0, act='MOV', a='STI', d='PUSH', push=1, c1='ZERO', chk='ci cn', tgt=lf, seq='END')
emit(lf, c1='ZERO', seq='BRN', cond='EI', tgt='PUSH_OVF')
emit(lu, setf='IE SF', seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
# FXCH
lx = L('FXCHF')
E(1, False, 1, rnf='XCH', c1='ZERO', chk='c0 ci', tgt=lx, seq='END')
l1, l2, l3, l4 = L(), L(), L(), L()
emit(lx, setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
emit(seq='BR', cond='EI', tgt=l1)
emit(act='MOV', a='STI', d='T1', seq='JMP', tgt=l2)
emit(l1, act='MOV', a='KON', kn='INDEF', d='T1')
emit(l2, seq='BR', cond='E0', tgt=l3)
emit(act='MOV', a='ST0', d='T2', seq='JMP', tgt=l4)
emit(l3, act='MOV', a='KON', kn='INDEF', d='T2')
emit(l4, act='MOV', a='T1', d='ST0', mk1=('K0', 0))
emit(act='MOV', a='T2', d='STI', mk1=('KI', 0), seq='END')
for rm in range(8):
    if rm == 0: E(1, False, 2, 0, seq='END')                                   # FNOP
    else: E(1, False, 2, rm, c1='ZERO', seq='END')
fst_reg(1, 3, True)                                                           # FSTP1 alias
E(1, False, 4, 0, act='MOV', a='ST0', xf='CHS', d='ST0', c1='ZERO', chk='c0', tgt='UF_ST0', seq='END')
E(1, False, 4, 1, act='MOV', a='ST0', xf='ABS', d='ST0', c1='ZERO', chk='c0', tgt='UF_ST0', seq='END')
E(1, False, 4, 4, op='CMP', a='ST0', b='KON', kn='ZERO', fl=1, cc='EX', c1='ZERO', chk='c0', tgt=UFC[0], seq='END')
E(1, False, 4, 5, isf='XAM', a='ST0', seq='END')
for rm in (2, 3, 6, 7): E(1, False, 4, rm, c1='ZERO', seq='END')
E(1, False, 5, 0, act='MOV', a='KON', kn='ONE', d='PUSH', push=1, c1='ZERO', chk='cn', tgt='PUSH_OVF', seq='END')
E(1, False, 5, 6, act='MOV', a='KON', kn='ZERO', d='PUSH', push=1, c1='ZERO', chk='cn', tgt='PUSH_OVF', seq='END')
for rm in range(1, 6):
    # the 66-bit constant rounded to 64 bits by the rounding control (user CW, no flags), as fpu.v W_CONST
    E(1, False, 5, rm, op='ADD', a='KON', kn='CHI%d' % rm, b='KON1', fmt=3, d='PUSH', push=1, c1='ZERO',
      chk='cn', tgt='PUSH_OVF', seq='END', aux='NONE')
E(1, False, 5, 7, c1='ZERO', seq='END')
E(1, False, 6, 6, td=-1, c1='ZERO', seq='END')                                # FDECSTP
E(1, False, 6, 7, td=1, c1='ZERO', seq='END')                                 # FINCSTP
E(1, False, 7, 2, op='SQRT', a='ST0', d='ST0', fl=1, c1='EX', chk='c0', tgt='UF_ST0', seq='END')
E(1, False, 7, 4, op='RNDINT', a='ST0', d='ST0', fl=1, c1='EX', chk='c0', tgt='UF_ST0', seq='END')

# DA E9 FUCOMPP
for rm in range(8):
    if rm == 1: cmp_reg(2, 5, 1, npop=2, op='UCMP')
    else: E(2, False, 5, rm, c1='ZERO', seq='END')
# DB
for rm in range(8):
    if rm == 2: E(3, False, 4, 2, drn=1, rnf='FCLEX', seq='END')
    elif rm == 3: E(3, False, 4, 3, drn=1, rnf='FINIT', seq='END')
    elif rm in (0, 1, 4): E(3, False, 4, rm, seq='END')
    else: E(3, False, 4, rm, c1='ZERO', seq='END')
# DD
E(5, False, 0, mk1=('KI', 1), c1='ZERO', seq='END')                           # FFREE
E(5, False, 1, rnf='XCH', c1='ZERO', chk='c0 ci', tgt='C1Z_END', seq='END')   # FXCH alias (no fault)
fst_reg(5, 2, False); fst_reg(5, 3, True)
cmp_reg(5, 4, op='UCMP'); cmp_reg(5, 5, npop=1, op='UCMP')
# DF
for rm in range(8):
    if rm == 0: E(7, False, 4, 0, drn=1, isf='AXOUT', seq='END')              # FNSTSW AX
    else: E(7, False, 4, rm, c1='ZERO', seq='END')
E(7, False, 0, mk1=('KI', 1), td=1, c1='ZERO', seq='END')                     # FFREEP
E(7, False, 1, rnf='XCH', c1='ZERO', chk='c0 ci', tgt='C1Z_END', seq='END')
fst_reg(7, 2, True); fst_reg(7, 3, True)

# ------------------------------------------------------------------------------------------------ FXTRACT
def fxtract():
    sf, x1, inv, qn, zr, inf_, den, nrm, bad = (L('FX') for _ in range(9))
    E(1, False, 6, 4, drn=1, cls=1, a='ST0', c1='ZERO', chk='c0 cn', tgt=sf)
    emit(seq='BR', cond='A_SNB', tgt=inv)
    emit(seq='BR', cond='A_NAN', tgt=qn)
    emit(seq='BR', cond='A_ZERO', tgt=zr)
    emit(seq='BR', cond='A_INF', tgt=inf_)
    emit(seq='BRN', cond='A_DEN', tgt=nrm)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE', op='MUL', a='ST0', b='KON', kn='2P64', d='T2', cwk=1)
    emit(act='MOV', a='T2', xf='SIG', d='T1')
    emit(act='MOV', a='T2', xf='XEXP', sv=1, d='T0', seq='JMP', tgt=den)
    emit(nrm, act='MOV', a='ST0', xf='SIG', d='T1')
    emit(act='MOV', a='ST0', xf='XEXP', sv=0, d='T0')
    emit(den, op='CVT', a='T0', fmt=0, d='ST0', cwk=1)
    emit(act='MOV', a='T1', d='PUSH', push=1, seq='END')
    emit(zr, setf='ZE', seq='BRN', cond='ZM', tgt='END0')
    emit(act='MOV', a='ST0', d='PUSH', push=1)
    emit(act='MOV', a='KON', kn='INF', xf='SETS', sv=1, d='ST1', seq='END')
    emit(inf_, act='MOV', a='ST0', d='PUSH', push=1)
    emit(act='MOV', a='KON', kn='INF', d='ST1', seq='END')
    emit(qn, act='MOV', a='ST0', d='PUSH', push=1, seq='END')
    emit(inv, setf='IE', seq='BRN', cond='IM', tgt='END0')
    emit(seq='BR', cond='A_BAD', tgt=bad)
    emit(act='MOV', a='ST0', xf='QUIET', d='PUSH', push=1)
    emit(act='MOV', a='ST1', xf='QUIET', d='ST1', seq='END')
    emit(bad, act='MOV', a='KON', kn='INDEF', d='ST0')
    emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
    emit(sf, c1='ZERO', seq='BR', cond='E0', tgt=x1)
    emit(setf='IE SF', c1='ONE', seq='BRN', cond='IM', tgt='END0')
    emit(act='MOV', a='KON', kn='INDEF', d='ST0')
    emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
    emit(x1, setf='IE SF', seq='BRN', cond='IM', tgt='END0')
    emit(act='MOV', a='KON', kn='INDEF', d='ST0', mk1=('K0', 0))
    emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')


fxtract()

# FSCALE / FPREM / FPREM1: the common stack-fault, invalid and NaN responses (into ST0)
emit('SF_ST0', setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='ST0', mk1=('K0', 0), seq='END')
emit('INV_ST0', setf='IE', seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='ST0', seq='END')
emit('NAN_ST0', op='ADD', a='ST0', b='ST1', d='ST0', fl=1, c1='EX', seq='END')


def fscale():
    binf, b1, b2, b3, b4, dn, s1 = (L('FS') for _ in range(7))
    E(1, False, 7, 5, drn=1, cls=1, a='ST0', b='ST1', c1='ZERO', chk='c0 c1', tgt='SF_ST0')
    emit(seq='BR', cond='ANY_BAD', tgt='INV_ST0')
    emit(seq='BR', cond='A_NAN', tgt='NAN_ST0')
    emit(seq='BR', cond='B_NAN', tgt='NAN_ST0')
    emit(seq='BR', cond='B_INF', tgt=binf)
    emit(seq='BRN', cond='ANY_DEN', tgt=dn)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(dn, seq='BRN', cond='B_DEN', tgt=s1)
    emit(setf='DE')
    emit(s1, seq='BR', cond='A_ZERO', tgt='END0')
    emit(seq='BR', cond='A_INF', tgt='END0')
    emit(isf='SCALEN', b='ST1')
    emit(op='SCALE', a='ST0', d='ST0', fl=1, c1='EX', seq='END')
    # ST1 infinite
    emit(binf, seq='BRN', cond='A_ZERO', tgt=b1)
    emit(seq='BRN', cond='B_SIGN', tgt='INV_ST0')
    emit(b1, seq='BRN', cond='A_INF', tgt=b2)
    emit(seq='BR', cond='B_SIGN', tgt='INV_ST0')
    emit(b2, seq='BRN', cond='A_DEN', tgt=b3)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE')
    emit(b3, seq='BR', cond='A_ZERO', tgt='END0')
    emit(seq='BR', cond='A_INF', tgt='END0')
    emit(seq='BR', cond='B_SIGN', tgt=b4)
    emit(act='MOV', a='KON', kn='INF', b='ST0', xf='SGNB', d='ST0', seq='END')
    emit(b4, act='MOV', a='KON', kn='ZERO', b='ST0', xf='SGNB', d='ST0', seq='END')


fscale()


def fprem(near):
    dn, small, part, s1, s2 = (L('FP') for _ in range(5))
    E(1, False, 6 if near else 7, 5 if near else 0, drn=1, cls=1, a='ST0', b='ST1', c1='ZERO', cc='SETC2', ccv=0,
      chk='c0 c1', tgt='SF_PREM')
    emit(seq='BR', cond='ANY_BAD', tgt='INV_ST0')
    emit(seq='BR', cond='A_NAN', tgt='NAN_ST0')
    emit(seq='BR', cond='B_NAN', tgt='NAN_ST0')
    emit(seq='BR', cond='A_INF', tgt='INV_ST0')
    emit(seq='BR', cond='B_ZERO', tgt='INV_ST0')
    emit(seq='BRN', cond='ANY_DEN', tgt=dn)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE')
    emit(dn, seq='BR', cond='A_ZERO', tgt=small)
    emit(seq='BR', cond='B_INF', tgt=small)
    # normalized exponents: a denormal through * 2^64 (exact; PREMD takes 64 off again)
    emit(seq='BRN', cond='A_DEN', tgt=s1)
    emit(op='MUL', a='ST0', b='KON', kn='2P64', d='T6', cwk=1, seq='JMP', tgt=s2)
    emit(s1, act='MOV', a='ST0', d='T6')
    s3 = L('FP'); s4 = L('FP')
    emit(s2, seq='BRN', cond='B_DEN', tgt=s3)
    emit(op='MUL', a='ST1', b='KON', kn='2P64', d='T7', cwk=1, seq='JMP', tgt=s4)
    emit(s3, act='MOV', a='ST1', d='T7')
    emit(s4, isf='PREMD', a='T6', b='T7')
    emit(seq='BR', cond='P_LTM1', tgt=small)
    if not near: emit(seq='BR', cond='P_EQM1', tgt=small)
    emit(seq='BR', cond='P_GE64', tgt=part)
    emit(op='PREM1' if near else 'PREM', a='ST0', b='ST1', fmt=3, cwk=1, d='ST0', cc='Q', c1='Q', seq='END')
    emit(part, op='PREM', a='ST0', b='ST1', fmt=3, cwk=1, d='ST0', cc='SET', ccv=2, c1='ZERO', seq='END')
    emit(small, cc='SET', ccv=0, c1='ZERO', seq='END')


emit('SF_PREM', setf='IE SF', c1='ZERO', cc='SETC2', ccv=0, seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='ST0', mk1=('K0', 0), seq='END')
fprem(False); fprem(True)

# ------------------------------------------------------------------------------------------------ transcendentals
# the microprograms of tools/fpu_ucode.py, translated: T0..T7 are RF temporaries, every operation in extended
# precision, round to nearest (cwk: control word 037F), no flags; END goes to the per-instruction write-back (UPOST)
OLD_ADDR = {}
OPS = {v: k for k, v in OLD.OPS.items()}


def translate_old():
    # pass 1: addresses of the old program counters
    words = OLD.PROG
    lab = {pc_: 'OLD_%d' % pc_ for pc_ in range(len(words))}
    for name, pc_ in OLD.LABELS.items():
        LBL['UC_' + name] = None
    for opc, w in enumerate(words):
        op = OPS[(w >> 28) & 15]; d = (w >> 25) & 7; a = (w >> 22) & 7; b = (w >> 19) & 7; n = (w >> 14) & 31
        imm = w & 0xFF
        label(lab[opc])
        T = lambda i: 'T%d' % i
        if op in ('ADD', 'SUB', 'MUL', 'DIV'):
            emit(op=op, a=T(a), b=T(b), d=T(d), cwk=1)
        elif op in ('ADDK', 'SUBK', 'MULK'):
            emit(op=op[:3], a=T(a), b='KON', k=imm, d=T(d), cwk=1)
        elif op == 'KSUB':
            emit(op='SUB', a='KON', k=imm, b=T(a), d=T(d), cwk=1)
        elif op == 'LDK':
            emit(act='MOV', a='KON', k=imm, d=T(d))
        elif op == 'HORN':
            m = L('HM'); x = L('HX')
            emit(op='MUL', a='KON', k=imm, b=T(a), d=T(d), cwk=1, aux='HSET', tgt=n - 1)
            hl = L('HL')
            emit(hl, op='ADD', a=T(d), b='KP', d=T(d), cwk=1, aux='KPINC')
            emit(seq='LOOP', tgt=m)
            emit(seq='JMP', tgt=x)
            emit(m, op='MUL', a=T(d), b=T(a), d=T(d), cwk=1, seq='JMP', tgt=hl)
            label(x)
            emit(seq='NXT')                          # (a landing micro-op)
        elif op == 'CMPK':
            emit(op='CMP', a=T(a), b='KON', k=imm, cc='UC', cwk=1)
        elif op == 'BRF':
            c = {0: 'UC_GT', 1: 'UF_TAN', 2: 'UF_LP1', 3: 'UF_SWAP', 4: 'UF_XNEG'}[b]
            emit(seq='BRN', cond=c, tgt=lab[imm])
        elif op == 'END':
            emit(seq='JMP', tgt='UPOST')
        else:
            raise ValueError(op)
    for name, pc_ in OLD.LABELS.items():
        LBL['UC_' + name] = LBL[lab[pc_]]


UC_START = pc[0]
translate_old()

# after a program: by instruction type (uflags[7:5])
def upost():
    label('UPOST')
    emit(seq='BR', cond='UT_SIN', tgt='P_SIN')
    emit(seq='BR', cond='UT_COS', tgt='P_COS')
    emit(seq='BR', cond='UT_SC', tgt='P_SC')
    emit(seq='BR', cond='UT_TAN', tgt='P_TAN')
    # F2XM1 / FYL2X(P1): UE if the result is denormal or zero
    u1, u2 = L(), L()
    emit(cls=1, a='T2', setf='PE', cc='SETC2', ccv=0)
    emit(seq='BR', cond='A_DEN', tgt=u1)
    emit(seq='BRN', cond='A_ZERO', tgt=u2)
    emit(u1, setf='UE')
    emit(u2, seq='BR', cond='UT_YL', tgt='P_YLW')
    emit(seq='BR', cond='UT_AT', tgt='P_AT')
    emit(act='MOV', a='T2', d='ST0', seq='END')
    emit('P_YLW', act='MOV', a='T2', d='ST1', pop=1, seq='END')
    emit('P_AT', act='MOV', a='T2', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    # FSIN: sn = uq 0: T2, 1: T3, 2: -T2, 3: -T3
    o, e1, o1 = L(), L(), L()
    emit('P_SIN', cls=1, a='T2', b='T3', setf='PE', cc='SETC2', ccv=0)
    emit(seq='BR', cond='UQ0', tgt=o)
    emit(seq='BRN', cond='A_DEN', tgt=e1)
    emit(setf='UE')
    emit(e1, act='MOV', a='T2', xf='CHSC', cond='UQ1', d='ST0', seq='END')
    emit(o, seq='BRN', cond='B_DEN', tgt=o1)
    emit(setf='UE')
    emit(o1, act='MOV', a='T3', xf='CHSC', cond='UQ1', d='ST0', seq='END')
    # FCOS: cs = uq 0: T3, 1: -T2, 2: -T3, 3: T2
    o, e1, o1 = L(), L(), L()
    emit('P_COS', cls=1, a='T2', b='T3', setf='PE', cc='SETC2', ccv=0)
    emit(seq='BR', cond='UQ0', tgt=o)
    emit(seq='BRN', cond='B_DEN', tgt=e1)
    emit(setf='UE')
    emit(e1, act='MOV', a='T3', xf='CHSC', cond='UQX', d='ST0', seq='END')
    emit(o, seq='BRN', cond='A_DEN', tgt=o1)
    emit(setf='UE')
    emit(o1, act='MOV', a='T2', xf='CHSC', cond='UQX', d='ST0', seq='END')
    # FSINCOS: ST0 = sn, push cs
    o, s1 = L(), L()
    emit('P_SC', cls=1, a='T2', b='T3', setf='PE', cc='SETC2', ccv=0)
    emit(seq='BRN', cond='ANY_DEN', tgt=s1)
    emit(setf='UE')
    emit(s1, seq='BR', cond='UQ0', tgt=o)
    emit(act='MOV', a='T2', xf='CHSC', cond='UQ1', d='ST0')
    emit(act='MOV', a='T3', xf='CHSC', cond='UQX', d='PUSH', push=1, seq='END')
    emit(o, act='MOV', a='T3', xf='CHSC', cond='UQ1', d='ST0')
    emit(act='MOV', a='T2', xf='CHSC', cond='UQX', d='PUSH', push=1, seq='END')
    # FPTAN: tn = uq[0] ? -T5 : T4, push 1
    o, e1, o1, tp = L(), L(), L(), L()
    emit('P_TAN', cls=1, a='T4', b='T5', setf='PE', cc='SETC2', ccv=0)
    emit(seq='BR', cond='UQ0', tgt=o)
    emit(seq='BRN', cond='A_DEN', tgt=e1)
    emit(setf='UE')
    emit(e1, act='MOV', a='T4', d='ST0', seq='JMP', tgt=tp)
    emit(o, seq='BRN', cond='B_DEN', tgt=o1)
    emit(setf='UE')
    emit(o1, act='MOV', a='T5', xf='CHS', d='ST0')
    emit(tp, act='MOV', a='KON', kn='ONE', d='PUSH', push=1, seq='END')


upost()


def trig(rm, ty):
    push = ty in ('SC', 'TAN')
    sf, e0, inv, tq, qn, big, dn, zr, go, half, direct, red, t2, t3, tqq = (L('TR') for _ in range(15))
    E(1, False, 7 if ty != 'TAN' else 6, rm, drn=1, cls=1, a='ST0', c1='ZERO', cc='SETC2', ccv=0,
      chk='c0 cn' if push else 'c0', tgt=sf)
    emit(seq='BR', cond='A_SNB', tgt=inv)
    emit(seq='BR', cond='A_INF', tgt=inv)
    emit(seq='BR', cond='A_NAN', tgt=qn)
    emit(seq='BR', cond='A_BIG63', tgt=big)
    emit(seq='BR', cond='A_DEN', tgt=dn)
    emit(seq='BR', cond='A_ZERO', tgt=zr)
    emit(go, aux='SETUF', k=(UT[ty] << 5) | (UF['TAN'] if ty == 'TAN' else 0), tgt=0xFF)
    emit(seq='BRN', cond='A_SIGN', tgt=t2)
    emit(aux='SETUF', k=UF['USX'], tgt=UF['USX'])
    emit(t2, seq='BR', cond='A_LTHALF', tgt=direct)
    emit(seq='BR', cond='A_LT1', tgt=half)
    emit(isf='TRIGD', a='ST0', k=0)
    emit(op='PREM1', a='ST0', b='KON', kn='P1', fmt=3, cwk=1, d='T0', qs=1, seq='JMP', tgt=tq)
    emit(half, seq='BRN', cond='A_GTP4', tgt=direct)
    emit(isf='TRIGD', k=1)
    emit(op='PREM1', a='ST0', b='KON', kn='P1', fmt=3, cwk=1, d='T0', qs=1)
    # the quadrant and the quotient (signed, + the rounding bit) for the second reduction step
    emit(tq, drn=1, isf='TRIGQ')
    emit(op='CVT', a='MQ', fmt=1, d='T1', cwk=1)
    emit(seq='BRN', cond='QRND', tgt=t3)
    emit(seq='BR', cond='UF_USX', tgt=tqq)
    emit(op='ADD', a='T1', b='KON', kn='ONE', d='T1', cwk=1, seq='JMP', tgt=t3)
    emit(tqq, op='SUB', a='T1', b='KON', kn='ONE', d='T1', cwk=1)
    emit(t3, seq='JMP', tgt='UC_SINCOS_RED')
    emit(direct, act='MOV', a='ST0', d='T0', isf='UQ0', seq='JMP', tgt='UC_SINCOS')
    emit(dn, seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE', seq='JMP', tgt=go)
    emit(big, cc='SETC2', ccv=2, seq='END')
    if ty == 'COS': emit(zr, act='MOV', a='KON', kn='ONE', d='ST0', seq='END')
    elif push: emit(zr, act='MOV', a='KON', kn='ONE', d='PUSH', push=1, seq='END')
    else: emit(zr, seq='END')
    if push: emit(qn, act='MOV', a='ST0', d='PUSH', push=1, seq='END')
    else: emit(qn, seq='END')
    nn = L()
    emit(inv, setf='IE', seq='BRN', cond='IM', tgt='END0')
    emit(seq='BR', cond='A_NAN', tgt=nn)
    if push:
        emit(act='MOV', a='KON', kn='INDEF', d='ST0')
        emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
        emit(nn, act='MOV', a='ST0', xf='QUIET', d='ST0')
        emit(act='MOV', a='ST0', d='PUSH', push=1, seq='END')
    else:
        emit(act='MOV', a='KON', kn='INDEF', d='ST0', seq='END')
        emit(nn, act='MOV', a='ST0', xf='QUIET', d='ST0', seq='END')
    emit(sf, c1='ZERO', cc='SETC2', ccv=0, seq='BR', cond='E0', tgt=e0)
    emit(setf='IE SF', c1='ONE', seq='BRN', cond='IM', tgt='END0')
    emit(act='MOV', a='KON', kn='INDEF', d='ST0')
    emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
    emit(e0, setf='IE SF', seq='BRN', cond='IM', tgt='END0')
    if push:
        emit(act='MOV', a='KON', kn='INDEF', d='ST0', mk1=('K0', 0))
        emit(act='MOV', a='KON', kn='INDEF', d='PUSH', push=1, seq='END')
    else:
        emit(act='MOV', a='KON', kn='INDEF', d='ST0', mk1=('K0', 0), seq='END')


trig(6, 'SIN'); trig(7, 'COS'); trig(3, 'SC'); trig(2, 'TAN')


def f2xm1():
    inv, f1, f2, f3, q = (L('F2') for _ in range(5))
    E(1, False, 6, 0, drn=1, cls=1, a='ST0', c1='ZERO', chk='c0', tgt='UF_ST0')
    emit(seq='BR', cond='A_SNB', tgt=inv)
    emit(seq='BR', cond='A_NAN', tgt='END0')
    emit(seq='BR', cond='A_ZERO', tgt='END0')
    emit(seq='BRN', cond='A_INF', tgt=f1)
    emit(seq='BRN', cond='A_SIGN', tgt='END0')
    emit(act='MOV', a='KON', kn='ONE', xf='SETS', sv=1, d='ST0', seq='END')
    emit(f1, seq='BRN', cond='A_DEN', tgt=f2)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE', seq='JMP', tgt=f3)
    emit(f2, seq='BRN', cond='A_GT1', tgt=f3)
    emit(setf='PE', seq='END')
    emit(f3, act='MOV', a='ST0', d='T0', aux='SETUF', k=UT['F2X'] << 5, tgt=0xFF)
    emit(seq='JMP', tgt='UC_F2XM1')
    emit(inv, setf='IE', seq='BRN', cond='IM', tgt='END0')
    emit(seq='BR', cond='A_NAN', tgt=q)
    emit(act='MOV', a='KON', kn='INDEF', d='ST0', seq='END')
    emit(q, act='MOV', a='ST0', xf='QUIET', d='ST0', seq='END')


f2xm1()

# FYL2X / FYL2XP1 / FPATAN: the common responses into ST1, with the pop
emit('YSF', setf='IE SF', c1='ZERO', seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='ST1', mk1=('K1', 0), pop=1, seq='END')
emit('YNAN', op='ADD', a='ST0', b='ST1', d='ST1', fl=1, c1='EX', pw=1, pop=1, seq='END')
emit('YIE', setf='IE', seq='BRN', cond='IM', tgt='END0')
emit(act='MOV', a='KON', kn='INDEF', d='ST1', pop=1, seq='END')


def yl2x(lp1):
    y1, y2, z0, i0, zp, one, bi, bz, mn, m1, m2, a_, b_ = (L('YL') for _ in range(13))
    E(1, False, 7 if lp1 else 6, 1, drn=1, cls=1, a='ST0', b='ST1', c1='ZERO', chk='c0 c1', tgt='YSF')
    emit(seq='BR', cond='ANY_NB', tgt='YNAN')
    if not lp1:
        emit(seq='BRN', cond='A_SIGN', tgt=y1)
        emit(seq='BR', cond='A_ZERO', tgt=y1)
        emit(seq='JMP', tgt='YIE')
    emit(y1, seq='BRN', cond='ANY_DEN', tgt=y2)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE')
    label(y2)
    if not lp1:
        emit(seq='BR', cond='A_ZERO', tgt=z0)
        emit(seq='BR', cond='A_INF', tgt=i0)
        emit(seq='BR', cond='A_ONE', tgt=one)
    else:
        emit(seq='BR', cond='A_ZERO', tgt=zp)
    emit(seq='BR', cond='B_INF', tgt=bi)
    emit(seq='BR', cond='B_ZERO', tgt=bz)
    if not lp1:
        emit(seq='BRN', cond='A_DEN', tgt=m1)
        emit(op='MUL', a='ST0', b='KON', kn='2P64', d='T5', cwk=1)
        emit(cls=1, a='T5')
        emit(act='MOV', a='T5', xf='MLOG', cond='A_BIG0', d='T0')
        emit(act='MOV', a='T5', xf='XEXP', sv=1, cond='A_BIG0', d='T6', seq='JMP', tgt=m2)
        emit(m1, act='MOV', a='ST0', xf='MLOG', cond='A_BIG0', d='T0')
        emit(act='MOV', a='ST0', xf='XEXP', sv=0, cond='A_BIG0', d='T6')
        emit(m2, op='CVT', a='T6', fmt=0, d='T6', cwk=1)
        emit(act='MOV', a='ST1', d='T7', aux='SETUF', k=UT['YL'] << 5, tgt=0xFF)
        emit(seq='JMP', tgt='UC_LOG2')
        emit(z0, seq='BR', cond='B_ZERO', tgt='YIE')
        emit(seq='BRN', cond='B_INF', tgt=a_)
        emit(act='MOV', a='KON', kn='INF', xf='SGNNC', cond='B_SIGN', d='ST1', pop=1, seq='END')
        emit(a_, setf='ZE', seq='BRN', cond='ZM', tgt='END0')
        emit(act='MOV', a='KON', kn='INF', xf='SGNNC', cond='B_SIGN', d='ST1', pop=1, seq='END')
        emit(i0, seq='BR', cond='B_ZERO', tgt='YIE')
        emit(act='MOV', a='KON', kn='INF', xf='SGNC', cond='B_SIGN', d='ST1', pop=1, seq='END')
        emit(one, seq='BR', cond='B_INF', tgt='YIE')
        emit(act='MOV', a='KON', kn='ZERO', xf='SGNC', cond='B_SIGN', d='ST1', pop=1, seq='END')
        sc = 'S1XLT'
    else:
        emit(act='MOV', a='KON', kn='ZERO', d='T6')
        emit(act='MOV', a='ST0', d='T0')
        emit(act='MOV', a='ST1', d='T7', aux='SETUF', k=(UT['YL'] << 5) | UF['LP1'], tgt=0xFF)
        emit(seq='JMP', tgt='UC_LOG2')
        emit(zp, seq='BR', cond='B_INF', tgt='YIE')
        emit(act='MOV', a='KON', kn='ZERO', xf='SGNC', cond='SXOR', d='ST1', pop=1, seq='END')
        sc = 'SXOR'
    emit(bi, act='MOV', a='KON', kn='INF', xf='SGNC', cond=sc, d='ST1', pop=1, seq='END')
    emit(bz, act='MOV', a='KON', kn='ZERO', xf='SGNC', cond=sc, d='ST1', pop=1, seq='END')


yl2x(False); yl2x(True)


def fpatan():
    a1, az, azb, binf, ap2, mn, n1, sw, a34 = (L('AT') for _ in range(9))
    E(1, False, 6, 3, drn=1, cls=1, a='ST0', b='ST1', c1='ZERO', chk='c0 c1', tgt='YSF')
    emit(seq='BR', cond='ANY_NB', tgt='YNAN')
    emit(seq='BRN', cond='ANY_DEN', tgt=a1)
    emit(seq='BRN', cond='DM', tgt='DEONLY')
    emit(setf='DE')
    emit(a1, seq='BR', cond='B_ZERO', tgt=az)
    emit(seq='BR', cond='B_INF', tgt=binf)
    emit(seq='BR', cond='A_ZERO', tgt=ap2)
    emit(seq='BR', cond='A_INF', tgt=az)
    emit(op='MUL', a='ST0', b='KON', kn='ONE', d='T4', cwk=1, seq='JMP', tgt=mn)   # (placeholder, replaced below)
    emit(az, seq='BRN', cond='A_SIGN', tgt=azb)
    emit(setf='PE', act='MOV', a='KON', kn='PI', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    emit(azb, act='MOV', a='KON', kn='ZERO', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    emit(binf, seq='BRN', cond='A_INF', tgt=ap2)
    emit(setf='PE', seq='BR', cond='A_SIGN', tgt=a34)
    emit(act='MOV', a='KON', kn='PI4', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    emit(a34, act='MOV', a='KON', kn='3PI4', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    emit(ap2, setf='PE', act='MOV', a='KON', kn='PI2', b='ST1', xf='SGNB', d='ST1', pop=1, seq='END')
    emit(mn, act='MOV', a='ST0', xf='ABS', d='T4')
    emit(act='MOV', a='ST1', xf='ABS', d='T5')
    emit(op='CMP', a='T5', b='T4', cc='UC', cwk=1, aux='SETUF', k=UT['AT'] << 5, tgt=0xFF)
    emit(seq='BRN', cond='A_SIGN', tgt=n1)
    emit(aux='SETUF', k=UF['XNEG'], tgt=UF['XNEG'])
    emit(n1, seq='BR', cond='UC_GT', tgt=sw)
    emit(act='MOV', a='T5', d='T0')
    emit(act='MOV', a='T4', d='T1', seq='JMP', tgt='UC_ATAN')
    emit(sw, act='MOV', a='T4', d='T0', aux='SETUF', k=UF['SWAP'], tgt=UF['SWAP'])
    emit(act='MOV', a='T5', d='T1', seq='JMP', tgt='UC_ATAN')


fpatan()
# (the placeholder above: a jump only)
for adr, f in PROG.items():
    if f.get('op') == 'MUL' and f.get('kn') == 'ONE' and f.get('d') == 'T4':
        PROG[adr] = dict(seq='JMP', tgt=f['tgt'])

# every decode index not defined: an undefined opcode (C1 = 0, nothing else)
for esc in range(8):
    for reg in range(8):
        for mem in (True, False):
            rms = range(8) if (not mem and (esc, reg) in RMSEL) else [0]
            for rm in rms:
                i = entry_index(esc, mem, reg, rm)
                if i not in ENT: ENT[i] = dict(c1='ZERO', seq='END')
                assert i < IDLE_ADDR
for i, f in ENT.items():
    PROG[i] = f
NWORDS = 1024
assert pc[0] <= NWORDS, pc[0]


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'hw', 'rtl', 'fpu3')
    words = {a: pack(f, a) for a, f in PROG.items()}
    hx = (UW + 3) // 4
    with open(os.path.join(out, 'fpu3n_uop.vh'), 'w') as f:
        f.write('// Generated by tools/fpu3n_ucode.py - do not edit.\n')
        f.write('// FPU3N micro-op word: fields, enumerations, decode entries, constant indices.\n')
        f.write('localparam UW = %d;\n' % UW)
        for n, w in FIELDS:
            f.write('localparam F_%s_L = %d, F_%s_W = %d;\n' % (n.upper(), FPOS[n][0], n.upper(), w))
        for nm, d in (('SEQ', SEQ), ('ACT', ACT), ('SEL', SEL), ('XF', XF), ('C1', C1), ('CC', CC), ('RNF', RNF),
                      ('ISF', ISF), ('AUX', AUX), ('COND', COND), ('EX', EXOP)):
            for k, v in d.items():
                f.write('localparam %s_%s = %d;\n' % (nm, k, v))
        for k, v in UF.items(): f.write('localparam UF_%s = %d;\n' % (k, v.bit_length() - 1))
        for k, v in UT.items(): f.write('localparam UT_%s = %d;\n' % (k, v))
        f.write('localparam [9:0] IDLE_ADDR = 10\'d%d;\n' % IDLE_ADDR)
        f.write('localparam [7:0] KDIG_BASE = 8\'d%d;\n' % DIG_BASE)
        f.write('// the decode entry of an opcode { esc, modrm }\n')
        f.write('function [7:0] fpu3n_entry(input [10:0] o);\n    begin\n')
        f.write('        if (o[7:6] != 2\'b11) fpu3n_entry = { 2\'b00, o[10:8], o[5:3] };\n')
        f.write('        else case ({ o[10:8], o[5:3] })\n')
        for j, (e, r) in enumerate(RMSEL):
            f.write('        6\'o%d%d: fpu3n_entry = 8\'d%d + { 5\'d0, o[2:0] };\n' % (e, r, 128 + 8 * j))
        f.write('        default: fpu3n_entry = { 2\'b01, o[10:8], o[5:3] };\n        endcase\n    end\nendfunction\n')
    with open(os.path.join(out, 'fpu3n_urom.v'), 'w') as f:
        f.write('// Generated by tools/fpu3n_ucode.py - do not edit.\n')
        f.write('// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)\n')
        f.write('// FPU3N micro-op ROM (%d words x %d bits, %d used) and constant ROM (%d x 80, two read ports).\n'
                % (NWORDS, UW, len(words), len(KROM)))
        # (90 MHz) FAST: word bits that also come from a LUT ROM copy (qk), read from a register of the address
        # loaded under the same enable: the block RAM's clock-to-out (2.5 ns) and its 31-load net are off the
        # paths that start at these bits. The register starts at a word that is all zero, as q does.
        fast = [FPOS[n][0] + k for n, k in FAST]
        zero = max(a for a in range(NWORDS) if words.get(a, 0) == 0)
        f.write('// qk: word bits %s (%s) from a LUT ROM copy (90 MHz timing; equal to q\'s bits every cycle)\n'
                % (', '.join(str(b) for b in fast), ', '.join('%s[%d]' % (n, k) for n, k in FAST)))
        f.write('module fpu3n_urom (input clk, input en, input [9:0] addr, output reg [%d:0] q, output [%d:0] qk);\n'
                % (UW - 1, len(fast) - 1))
        f.write('(* rom_style = "block" *) reg [%d:0] rom [0:%d];\n' % (UW - 1, NWORDS - 1))
        f.write('(* rom_style = "distributed" *) reg [%d:0] romk [0:%d];\n' % (len(fast) - 1, NWORDS - 1))
        f.write('integer i;\ninitial begin\n    for (i = 0; i < %d; i = i + 1) rom[i] = %d\'d0;\n' % (NWORDS, UW))
        for a in sorted(words):
            f.write('    rom[%d] = %d\'h%0*X;\n' % (a, UW, hx, words[a]))
        f.write('    for (i = 0; i < %d; i = i + 1) romk[i] = %d\'d0;\n' % (NWORDS, len(fast)))
        for a in sorted(words):
            v = sum(((words[a] >> b) & 1) << j for j, b in enumerate(fast))
            if v: f.write('    romk[%d] = %d\'d%d;\n' % (a, len(fast), v))
        f.write('end\nalways @(posedge clk) if (en) q <= rom[addr];\n')
        f.write('reg [9:0] ak = 10\'d%d;                  // (word %d is all zero: qk starts as q does)\n' % (zero, zero))
        f.write('always @(posedge clk) if (en) ak <= addr;\nassign qk = romk[ak];\nendmodule\n\n')
        f.write('module fpu3n_krom (input clk, input ena, input enb, input [7:0] aa, input [7:0] ab,\n'
                '                   output reg [79:0] qa, output reg [79:0] qb);\n')
        f.write('(* rom_style = "block" *) reg [79:0] rom [0:255];\n')
        f.write('integer i;\ninitial begin\n    for (i = 0; i < 256; i = i + 1) rom[i] = 80\'d0;\n')
        for i, v in enumerate(KROM):
            f.write('    rom[%d] = 80\'h%020X;\n' % (i, v))
        f.write('end\nalways @(posedge clk) begin\n    if (ena) qa <= rom[aa];\n    if (enb) qb <= rom[ab];\nend\nendmodule\n')
    if os.environ.get('FPU3N_LST'):              # a listing (address, labels, fields) for debugging
        inv = {}
        for n_, a_ in LBL.items(): inv.setdefault(a_, []).append(n_)
        with open(os.environ['FPU3N_LST'], 'w') as f:
            for a in sorted(PROG):
                f.write('%4d %-28s %s\n' % (a, ','.join(inv.get(a, [])), PROG[a]))
    print('fpu3n_ucode: %d-bit micro-ops, %d words (entries %d, routines %d), %d constants'
          % (UW, len(words), len(ENT), pc[0] - IDLE_ADDR, len(KROM)))


if __name__ == '__main__':
    main()
