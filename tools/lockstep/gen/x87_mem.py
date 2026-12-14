#!/usr/bin/env python3
"""x87_mem.py: x87 test of the forms software OpenGL (OPENGL32.DLL, the 3D screen savers) uses, against the host's
real x87 as the golden reference (QEMU's x87 is wrong at 24-bit precision, so no lockstep here).

Covers, at every precision control (24 / 53 / 64 bits) x rounding mode (4): memory-operand arithmetic
fadd/fsub/fsubr/fmul/fdiv/fdivr m32/m64 (first operand loaded as m32/m64/m80), the register forms st,st(i) /
st(i),st / p-forms with st(1) and st(2), fiadd/fisub/fisubr/fimul/fidiv/fidivr m16/m32, fild m16/m32/m64,
fist/fistp m16/m32/m64, fst/fstp m32/m64, frndint, fxch/fchs/fabs/fld st(i), fcom/fcomp/fcompp/ftst + fnstsw
(memory and AX), fldcw switching to chop mid-stream (the OpenGL idiom: or ah,0Ch / and ah,0FCh), magic-number
float->int conversion, and OpenGL-like edge-setup chains.

One assembly body (the cases) is assembled twice: into a 64 KB ROM for our CPU (flat 32-bit protected mode) and
into a host function (gcc -m32). Every case starts with fninit + fldcw, fills a 48-byte record, and stores a hash
of the record's value bytes plus its two raw status words (8 bytes per case); the ROM dumps that buffer through
port 80h at the end, and `compare` matches it against the host's buffer.

  x87_mem.py gen   DIR [SEED]             generate DIR/body.S, blob.bin, rom.S, meta.json (hash mode)
  x87_mem.py full  DIR CASES.json         the same, but only the listed cases, each dumping its full 48-byte record
  x87_mem.py host  DIR                    build + run the host reference -> DIR/host.bin
  x87_mem.py compare DIR POST.txt         POST.txt: the [post] bytes of the sim run (one hex byte per line)
"""
import json, math, os, random, struct, subprocess, sys
from fractions import Fraction

PCS = (0, 2, 3)                       # 24, 53, 64 bits
CWS = [0x007F | (pc << 8) | (rc << 10) for pc in PCS for rc in range(4)]
CW2 = [(c & ~0x0F00) | 0x0C00 for c in CWS]   # OpenGL: chop + PC 24
NCW = len(CWS)
ESZ = 64                              # pool entry size
POOL0 = 128
RAM_BASE = 0x10000                    # blob copied here
REC = 0x8000                          # 48-byte record
OUT = 0x20000                         # result buffer
OUT_MAX = 0x80000

# ------------------------------------------------------------------ value encoding
def f32(x): return struct.pack('<f', x)
def f64(x): return struct.pack('<d', x)
def f32r(x): return struct.unpack('<f', struct.pack('<f', x))[0]
def e80(sign, exp, mant): return struct.pack('<QH', mant, (sign << 15) | exp)
def f80_from(x):
    if x == 0: return e80(1 if math.copysign(1, x) < 0 else 0, 0, 0)
    if math.isinf(x): return e80(1 if x < 0 else 0, 0x7FFF, 1 << 63)
    m, e = math.frexp(abs(x))
    return e80(1 if x < 0 else 0, e - 1 + 16383, int(m * 2 ** 64))
def rnd80(x):                          # an 80-bit value close to x with random low bits
    b = bytearray(f80_from(x))
    if x != 0:
        lo = struct.unpack('<Q', bytes(b[0:8]))[0]
        lo = (lo & ~((1 << 40) - 1)) | random.getrandbits(40)
        b[0:8] = struct.pack('<Q', lo)
    return bytes(b)
def dec80(b):
    mant, se = struct.unpack('<QH', bytes(b[:10]))
    s, e = se >> 15, se & 0x7FFF
    if e == 0x7FFF: return ('-' if s else '+') + ('inf' if mant == 1 << 63 else 'nan(%016x)' % mant)
    v = Fraction(mant, 1) * Fraction(2) ** (e - 16383 - 63) if e else Fraction(mant) * Fraction(2) ** (-16382 - 63)
    return '%s%.20g' % ('-' if s else '', float(v)) if v else ('-0' if s else '0')

# ------------------------------------------------------------------ pools
def rmag(lo=-12, hi=12): return random.choice([1, -1]) * random.uniform(1, 2) * 2.0 ** random.randint(lo, hi)
def mantf(bits, e):                     # odd integer of `bits` bits times 2^e (exact in float32 when bits <= 24)
    return (random.getrandbits(bits - 1) | (1 << (bits - 1)) | 1) * 2.0 ** e

def bin_entry(kind):
    if kind == 'rand':
        a, b, c, d = (f32r(rmag()) for _ in range(4))
    elif kind == 'tieadd':            # B = A scaled down: round/sticky combinations, exact ties at 24 bits
        a = f32r(mantf(24, random.randint(-23, -10)) * random.choice([1, -1]))
        nb = random.randint(1, 24); ea = math.frexp(a)[1]
        b = f32r(mantf(nb, ea - random.randint(1, 30) - nb) * random.choice([1, -1]))
        c, d = f32r(-a), f32r(b)
    elif kind == 'tiemul':            # 13-bit x 12-bit odd mantissas -> 24/25-bit products (ties at 24)
        a = f32r(mantf(13, random.randint(-12, 2)) * random.choice([1, -1]))
        b = f32r(mantf(12, random.randint(-12, 2)) * random.choice([1, -1]))
        c, d = f32r(mantf(random.randint(20, 24), -20)), f32r(mantf(random.randint(1, 8), -4))
    elif kind == 'screen':            # screen coordinates, .5 boundaries, 1/w-like
        a = f32r(random.randint(0, 639) + random.choice([0, .5, .25, .75, .4999999, .5000001, random.random()]))
        b = f32r(random.randint(0, 639) + random.choice([0, .5, random.random()]))
        c = f32r(random.randint(0, 479) + random.choice([0, .5, .5000001, random.random()]))
        d = f32r(random.randint(0, 479) + random.choice([0, .5, .4999999, random.random()]))
    elif kind == 'cancel':            # nearly equal: cancellation
        a = f32r(rmag(-4, 10)); k = random.randint(1, 26)
        b = f32r(a * (1 + random.choice([1, -1]) * 2.0 ** -k)); c = f32r(a); d = f32r(rmag())
    elif kind == 'equal':
        a = f32r(rmag()); b = a; c = f32r(-a); d = f32r(rmag())
    elif kind == 'zero':
        a, b, c, d = 0.0, -0.0, f32r(rmag()), 0.0
    elif kind == 'denorm':
        a = f32r(rmag(-10, 10)); b = f32r(random.getrandbits(20) * 2.0 ** -149); c = 1.17549435e-38; d = f32r(rmag())
    elif kind == 'huge':
        a = f32r(rmag(100, 126)); b = f32r(rmag(100, 126)); c = f32r(rmag(-126, -100)); d = 3.0e38
    a64 = a if random.random() < .5 else a * (1 + random.getrandbits(29) * 2.0 ** -52)
    b64 = b if random.random() < .5 else b * (1 + random.getrandbits(29) * 2.0 ** -52)
    a80 = f80_from(a) if random.random() < .5 else rnd80(a)
    b80 = f80_from(b) if random.random() < .5 else rnd80(b)
    c80 = f80_from(c) if random.random() < .5 else rnd80(c)
    e = f32(a) + f32(b) + f32(c) + f32(d) + f64(a64) + f64(b64) + a80 + b80 + c80
    return e + b'\0' * (ESZ - len(e)), dict(kind=kind, a=a, b=b, c=c, d=d)

def int_entry(i):
    a = random.choice([f32r(rmag(-6, 20)), f32r(random.randint(-1000, 1000) + .5), 16777216.0, 0.1, -3.0])
    i16 = random.choice([random.randint(-32768, 32767), 0, 1, -1, 3, 7, 10, -32768, 32767, 255])
    i32 = random.choice([random.randint(-2 ** 31, 2 ** 31 - 1), random.randint(-70000, 70000), 16777217, -16777217,
                         2 ** 31 - 1, -2 ** 31, 0, 3, 65536, 33554431])
    i64 = random.choice([random.randint(-2 ** 63, 2 ** 63 - 1), random.randint(-2 ** 40, 2 ** 40), 2 ** 53 + 1,
                         -(2 ** 24 + 1), 0, 0x0123456789ABCDEF])
    a64 = a * (1 + random.getrandbits(29) * 2.0 ** -52) if random.random() < .5 else a
    e = f32(a) + struct.pack('<hxxi', i16, i32) + b'\0' * 4 + f64(a64) + struct.pack('<q', i64) + rnd80(a)
    return e + b'\0' * (ESZ - len(e)), dict(a=a, i16=i16, i32=i32, i64=i64)

def fist_entry(i):
    k = random.choice([random.randint(-700, 700), random.randint(-40000, 40000), random.randint(-2 ** 31, 2 ** 31),
                       random.randint(-2 ** 62, 2 ** 62), 0, -1, 1, 32767, -32768, 2 ** 31 - 1, -2 ** 31])
    fr = random.choice([0, .5, .25, .75, '+', '-', 'r'])
    if fr == '+' or fr == '-':        # half +/- one 64-bit ulp
        mant, exp = abs(k) * 2 + 1, -1  # (2|k|+1)/2
        v80 = None
        n = abs(k) * 2 + 1
        sh = 63 - n.bit_length() + 1 + 1 - 1
        m = n << (64 - n.bit_length())
        m = m + (1 if fr == '+' else -1)
        e = n.bit_length() - 1 - 1 + 16383
        a80 = e80(1 if k < 0 else 0, e, m) if k != 0 else e80(0, 16382, (1 << 63) + (1 if fr == '+' else -1) * 1)
        if k == 0 and fr == '-': a80 = e80(0, 16381, (1 << 64) - 1)    # just below .5
        x = (abs(k) + .5) * (1 if k >= 0 else -1)
    else:
        x = k + (random.random() if fr == 'r' else fr) * (1 if k >= 0 else -1)
        a80 = f80_from(x) if abs(k) < 2 ** 52 else e80(1 if k < 0 else 0, 16383 + abs(k).bit_length() - 1,
                                                       (abs(k) << (64 - abs(k).bit_length())) | (1 << (63 - abs(k).bit_length())))
    if random.random() < .15:       # 24 / 53-bit rounding boundary ties for fst
        bit = random.choice([39, 10])
        m = (1 << 63) | (random.getrandbits(62 - bit) << (bit + 1)) | (1 << bit) | random.choice([0, 0, 1, 1 << (bit - 1)])
        a80 = e80(random.getrandbits(1), 16383 + random.randint(-20, 20), m); x = 0.0
    e = f32(f32r(x)) + b'\0' * 12 + f64(x) + b'\0' * 8 + a80
    return e + b'\0' * (ESZ - len(e)), dict(x=x, a80=a80.hex())

def make_pools():
    kinds = (['rand'] * 8 + ['tieadd'] * 8 + ['tiemul'] * 6 + ['screen'] * 6 + ['cancel'] * 5 +
             ['equal'] * 2 + ['zero', 'denorm', 'huge'])
    binp = [bin_entry(k) for k in kinds]
    intp = [int_entry(i) for i in range(28)]
    fistp = [fist_entry(i) for i in range(48)]
    return dict(bin=binp, int=intp, fist=fistp)

# ------------------------------------------------------------------ templates
A32, B32, C32, D32 = ('dword ptr [esi+%d]' % o for o in (0, 4, 8, 12))
A64, B64, A80, B80, C80 = 'qword ptr [esi+16]', 'qword ptr [esi+24]', 'tbyte ptr [esi+32]', 'tbyte ptr [esi+42]', 'tbyte ptr [esi+52]'
I16, I32, I64 = 'word ptr [esi+4]', 'dword ptr [esi+8]', 'qword ptr [esi+24]'
K65536, KHALF, KONE, KMAG24, KMAG52, KM1 = ('[ebp+%d]' % o for o in (64, 68, 72, 76, 80, 88))
SW1 = 'fnstsw  word ptr [edi+40]'
SW2 = 'fnstsw  word ptr [edi+42]'
STORE1 = [SW1, 'fst     dword ptr [edi+12]', 'fst     qword ptr [edi+16]', 'fstp    tbyte ptr [edi]', SW2]

def templates():
    T = []
    ops = ['fadd', 'fsub', 'fsubr', 'fmul', 'fdiv', 'fdivr']
    for first, fl in ((A32, 'm32'), (A64, 'm64'), (A80, 'm80')):
        for second, sl in ((B32, 'm32'), (B64, 'm64')):
            for op in ops:
                T.append(('fld %s; %s %s' % (fl, op, sl), 'bin', ['fld     ' + first, '%-7s %s' % (op, second)] + STORE1))
    for op in ops:
        for form in ('st, st(1)', 'st, st(2)', 'st(1), st', 'st(2), st', 'p st(1), st', 'p st(2), st'):
            p = form.startswith('p')
            ins = (op + 'p ' + form[2:]) if p else (op + ' ' + form)
            body = ['fld     ' + C80, 'fld     ' + B80, 'fld     ' + A80, ins, SW1,
                    'fstp    tbyte ptr [edi]', 'fstp    tbyte ptr [edi+10]']
            if not p: body.append('fstp    tbyte ptr [edi+20]')
            T.append(('A,B,C m80: ' + ins, 'bin', body + [SW2]))
            if op in ('fsub', 'fsubr', 'fdiv', 'fdivr', 'fmul') and form in ('st, st(1)', 'p st(1), st', 'p st(2), st', 'st(2), st'):
                body = ['fld     ' + C32, 'fld     ' + B32, 'fld     ' + A32, ins, SW1,
                        'fstp    tbyte ptr [edi]', 'fstp    tbyte ptr [edi+10]']
                if not p: body.append('fstp    tbyte ptr [edi+20]')
                T.append(('A,B,C m32: ' + ins, 'bin', body + [SW2]))
    for op in ['fiadd', 'fisub', 'fisubr', 'fimul', 'fidiv', 'fidivr']:
        for src, sl in ((I16, 'm16'), (I32, 'm32')):
            for first, fl in ((A32, 'm32'), (A80, 'm80')):
                T.append(('fld %s; %s %s' % (fl, op, sl), 'int', ['fld     ' + first, '%-7s %s' % (op, src)] + STORE1))
    T.append(('fild m16', 'int', ['fild    ' + I16] + STORE1))
    T.append(('fild m32', 'int', ['fild    ' + I32] + STORE1))
    T.append(('fild m64', 'int', ['fild    ' + I64] + STORE1))
    T.append(('fild m32; fmul m32', 'int', ['fild    ' + I32, 'fmul    ' + A32] + STORE1))
    T.append(('fild m64; fadd m32', 'int', ['fild    ' + I64, 'fadd    ' + A32] + STORE1))
    T.append(('fild m32; fild m32; fmul st,st(1); fmulp st(2),st', 'int',
              ['fld     ' + A32, 'fild    ' + I32, 'fmul    st, st(1)', 'fild    ' + I16, 'fmulp   st(2), st', SW1,
               'fistp   qword ptr [edi]', 'fistp   qword ptr [edi+8]', SW2]))
    for sz, nm in (('word', 'm16'), ('dword', 'm32'), ('qword', 'm64')):
        for src, sl in ((A80, 'm80'), (A64, 'm64')):
            T.append(('fld %s; fistp %s' % (sl, nm), 'fist', ['fld     ' + src, 'fistp   %s ptr [edi]' % sz, SW1, SW2]))
        if sz != 'qword':
            T.append(('fld m80; fist %s' % nm, 'fist', ['fld     ' + A80, 'fist    %s ptr [edi]' % sz, SW1,
                                                         'fstp    tbyte ptr [edi+20]', SW2]))
    T.append(('fld m32; fistp m32', 'fist', ['fld     ' + A32, 'fistp   dword ptr [edi]', SW1, SW2]))
    T.append(('fld m80; frndint', 'fist', ['fld     ' + A80, 'frndint', SW1, 'fstp    tbyte ptr [edi]', SW2]))
    T.append(('fld m80; fst m32; fst m64', 'fist', ['fld     ' + A80, 'fst     dword ptr [edi]', SW1, 'fst     qword ptr [edi+4]',
                                                    'fstp    tbyte ptr [edi+12]', SW2]))
    T.append(('fld m80; fstp m32 (bin)', 'bin', ['fld     ' + A80, 'fstp    dword ptr [edi]', SW1, 'fld     ' + B80,
                                                 'fstp    qword ptr [edi+4]', SW2]))
    T.append(('fxch/fchs/fabs/fld st(i)', 'bin', ['fld     ' + C80, 'fld     ' + B80, 'fld     ' + A80, 'fxch    st(1)', 'fchs',
                                                  'fld     st(2)', 'fabs', 'fxch    st(2)', 'fld     st(0)', 'fchs', SW1,
                                                  'fstp    tbyte ptr [edi]', 'fstp    tbyte ptr [edi+10]', 'fstp    tbyte ptr [edi+20]',
                                                  'fstp    tbyte ptr [edi+30]', 'fstp    st(0)', SW2]))
    T.append(('fcom m32/m64/st(1), fcomp', 'bin', ['fld     ' + B80, 'fld     ' + A80, 'fcom    ' + B32, 'fnstsw  ax', 'mov     [edi], ax',
                                                    'fcom    ' + B64, 'fnstsw  word ptr [edi+2]', 'fcom    st(1)', 'fnstsw  word ptr [edi+4]',
                                                    'fcomp   ' + C32, 'fnstsw  ax', 'mov     [edi+6], ax', 'fcomp   ' + A64,
                                                    'fnstsw  word ptr [edi+8]', 'fld     ' + A32, 'ftst', 'fnstsw  word ptr [edi+10]',
                                                    'fcomp   st(1)', 'fnstsw  word ptr [edi+12]', 'fstp    st(0)', SW1, SW2]))
    T.append(('fcompp / fcom st(2) / fcomp m32 (m32 vals)', 'bin', ['fld     ' + D32, 'fld     ' + B32, 'fld     ' + A32, 'fcom    st(2)',
                                                    'fnstsw  word ptr [edi]', 'fcomp   ' + C32, 'fnstsw  word ptr [edi+2]', 'fcompp',
                                                    'fnstsw  ax', 'mov     [edi+4], ax', 'fstp    st(0)', SW1, SW2]))
    T.append(('fldcw chop mid-stream (OpenGL idiom)', 'bin',
              ['fld     ' + A32, 'fmul    ' + B32, 'fadd    ' + C32, 'fnstcw  word ptr [edi+44]',
               'mov     eax, [esp+4]', 'fldcw   word ptr [ebp+32+eax*2]', 'fist    dword ptr [edi]', 'fld     st(0)',
               'fmul    dword ptr ' + K65536, 'fistp   qword ptr [edi+4]', 'fld     ' + D32, 'fdivr   ' + A32,
               'fst     dword ptr [edi+12]', 'fnstcw  word ptr [edi+46]', 'mov     eax, [esp+4]', 'fldcw   word ptr [ebp+eax*2]',
               'fmul    st, st(1)', 'fstp    dword ptr [edi+16]', 'fistp   dword ptr [edi+20]', SW1, SW2]))
    T.append(('edge setup: (x1-x0)/(y1-y0), *65536, fistp', 'bin',
              ['fld     ' + A32, 'fsub    ' + B32, 'fld     ' + C32, 'fsub    ' + D32, 'fdivp   st(1), st', 'fst     dword ptr [edi]',
               'fld     st(0)', 'fmul    dword ptr ' + K65536, 'fistp   dword ptr [edi+4]', 'fld     ' + D32, 'fadd    dword ptr ' + KHALF,
               'fsub    ' + C32, 'fmul    st, st(1)', 'fadd    ' + B32, 'fst     dword ptr [edi+8]', 'fistp   qword ptr [edi+12]',
               'fdivr   dword ptr ' + KONE, 'fstp    dword ptr [edi+20]', SW1, SW2]))
    T.append(('magic-number float->int', 'bin',
              ['fld     ' + A32, 'fadd    dword ptr ' + KMAG24, 'fstp    dword ptr [edi]', 'fld     ' + A64,
               'fadd    qword ptr ' + KMAG52, 'fstp    qword ptr [edi+4]', 'fld     ' + C32, 'fmul    ' + D32,
               'fadd    dword ptr ' + KMAG24, 'fst     dword ptr [edi+12]', 'fsub    dword ptr ' + KMAG24, 'fstp    dword ptr [edi+16]',
               SW1, SW2]))
    T.append(('viewport: x*s*invw + o', 'bin',
              ['fld     ' + KONE.join(['dword ptr ', '']), 'fdiv    ' + D32, 'fld     ' + A32, 'fmul    ' + B32, 'fmul    st, st(1)',
               'fadd    ' + C32, 'fstp    dword ptr [edi]', 'fld     ' + C32, 'fmul    dword ptr ' + KM1, 'fmul    st(1), st',
               'fxch    st(1)', 'fstp    dword ptr [edi+4]', 'fstp    dword ptr [edi+8]', SW1, SW2]))
    return T

# ------------------------------------------------------------------ code generation
def body_lines(T, pools, poff, cases=None):
    L = []; w = L.append
    w('x87t_body:')
    if cases is None:
        for ti, (name, pool, body) in enumerate(T):
            w('# T%d: %s' % (ti, name))
            w('        xor     edx, edx')
            w('t%d_c:  push    edx' % ti)
            w('        lea     esi, [ebp+%d]' % poff[pool])
            w('        mov     ecx, %d' % len(pools[pool]))
            w('t%d_l:  push    ecx' % ti)
            w('        call    x87t_pre')
            L += ['        ' + b for b in body]
            w('        call    x87t_hash')
            w('        add     esi, %d' % ESZ)
            w('        pop     ecx\n        dec     ecx\n        jnz     t%d_l' % ti)
            w('        pop     edx\n        inc     edx\n        cmp     edx, %d\n        jb      t%d_c' % (NCW, ti))
    else:
        for k, (ti, cwi, ei) in enumerate(cases):
            name, pool, body = T[ti]
            w('# case %d: T%d (%s) cw %04X entry %d' % (k, ti, name, CWS[cwi], ei))
            w('        push    %d\n        push    0' % cwi)
            w('        lea     esi, [ebp+%d]' % (poff[pool] + ei * ESZ))
            w('        call    x87t_pre')
            L += ['        ' + b for b in body]
            w('        call    x87t_copy')
            w('        add     esp, 8')
    w('        ret')
    # record prefill + fninit + fldcw (cw index at [esp+8] after the call: ret, ecx, edx)
    w('x87t_pre:')
    w('        mov     eax, 0xCCCCCCCC')
    for o in range(0, 48, 4): w('        mov     [edi+%d], eax' % o)
    w('        fninit')
    w('        mov     eax, [esp+8]')
    w('        fldcw   word ptr [ebp+eax*2]')
    w('        ret')
    w('x87t_hash:')
    w('        xor     eax, eax\n        xor     ecx, ecx')
    w('1:      rol     eax, 5\n        xor     eax, [edi+ecx*4]\n        inc     ecx\n        cmp     ecx, 10\n        jb      1b')
    w('        rol     eax, 5\n        xor     eax, [edi+44]')
    w('        mov     [ebx], eax\n        mov     eax, [edi+40]\n        mov     [ebx+4], eax\n        add     ebx, 8\n        ret')
    w('x87t_copy:')
    w('        xor     ecx, ecx')
    w('1:      mov     eax, [edi+ecx*4]\n        mov     [ebx+ecx*4], eax\n        inc     ecx\n        cmp     ecx, 12\n        jb      1b')
    w('        add     ebx, 48\n        ret')
    return L

def gen(d, seed, cases=None):
    os.makedirs(d, exist_ok=True)
    random.seed(seed)
    pools = make_pools()
    T = templates()
    blob = bytearray(POOL0)
    for i, c in enumerate(CWS): blob[2 * i:2 * i + 2] = struct.pack('<H', c)
    for i, c in enumerate(CW2): blob[32 + 2 * i:34 + 2 * i] = struct.pack('<H', c)
    blob[64:92] = struct.pack('<ffffdf', 65536.0, 0.5, 1.0, 12582912.0, 6755399441055744.0, -1.0)
    poff = {}
    for name in ('bin', 'int', 'fist'):
        poff[name] = len(blob)
        for e, _ in pools[name]: blob += e
    open(os.path.join(d, 'blob.bin'), 'wb').write(blob)
    if cases is None:
        order = [(ti, cwi, ei) for ti, (_, pool, _) in enumerate(T) for cwi in range(NCW) for ei in range(len(pools[pool]))]
        outsz = 8 * len(order)
    else:
        order = cases; outsz = 48 * len(cases)
    assert outsz <= OUT_MAX, outsz
    body = ['        .intel_syntax noprefix'] + body_lines(T, pools, poff, cases)
    open(os.path.join(d, 'body.S'), 'w').write('# Generated by tools/lockstep/gen/x87_mem.py - do not edit\n' + '\n'.join(body) + '\n')
    blobpath = os.path.abspath(os.path.join(d, 'blob.bin'))
    R = ['# Generated by tools/lockstep/gen/x87_mem.py - do not edit (ROM for sim/pc_soc_c, results via port 80h)',
         '        .intel_syntax noprefix\n        .code16\n        .set SIM_PORT, 0x888C\n        .set B, 0xF0000\n        .text',
         '_start: cli\n        xor     ax, ax\n        mov     ss, ax\n        mov     sp, 0x7000\n        lgdt    cs:[gdtr]',
         '        mov     eax, cr0\n        or      al, 1\n        and     eax, ~0x0C\n        mov     cr0, eax\n        .byte   0x66, 0xEA\n        .long   B + pm32\n        .word   0x08',
         '        .code32\npm32:   mov     ax, 0x10\n        mov     ds, ax\n        mov     es, ax\n        mov     ss, ax\n        mov     esp, 0x7000',
         '        cld\n        mov     esi, OFFSET blob + B\n        mov     edi, 0x%X\n        mov     ecx, %d\n        rep     movsd' % (RAM_BASE, (len(blob) + 3) // 4),
         '        mov     al, 0xA5\n        out     0x80, al',
         '        mov     ebp, 0x%X\n        mov     edi, 0x%X\n        mov     ebx, 0x%X' % (RAM_BASE, REC, OUT),
         '        call    x87t_body',
         '        mov     al, 0x5A\n        out     0x80, al',
         '        mov     esi, 0x%X\n        mov     ecx, %d' % (OUT, outsz),
         '3:      lodsb\n        out     0x80, al\n        dec     ecx\n        jnz     3b',
         '        mov     al, 0xA5\n        out     0x80, al',
         '        xor     al, al\n        mov     dx, SIM_PORT\n        out     dx, al\ndone:   hlt\n        jmp     done',
         '        .include "%s"' % os.path.abspath(os.path.join(d, 'body.S')),
         '        .p2align 4\nblob:   .incbin "%s"' % blobpath,
         '        .org    0xE100\ngdt:    .quad   0\n        .quad   0x00CF9A000000FFFF\n        .quad   0x00CF92000000FFFF\ngdt_end:',
         '        .org    0xE500\ngdtr:   .word   gdt_end - gdt - 1\n        .long   B + 0xE100',
         '        .org    0xFFF0\n        .code16\n        ljmp    0xF000, _start\n        .org    0x10000']
    open(os.path.join(d, 'rom.S'), 'w').write('\n'.join(R) + '\n')
    meta = dict(seed=seed, cws=CWS, templates=[(n, p) for n, p, _ in T], order=order, full=cases is not None,
                pools={k: [m for _, m in v] for k, v in pools.items()}, poff=poff, outsz=outsz)
    json.dump(meta, open(os.path.join(d, 'meta.json'), 'w'))
    print('%d templates, %d cases, %d result bytes, blob %d bytes' % (len(T), len(order), outsz, len(blob)))

HOST_C = r'''
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
extern void x87t_run(void *base, void *rec, void *out);
int main(int argc, char **argv)
{
    static unsigned char blob[65536], rec[64];
    unsigned char *out = calloc(1, %d);
    FILE *f = fopen(argv[1], "rb"); size_t n = fread(blob, 1, sizeof blob, f); fclose(f); (void)n;
    x87t_run(blob, rec, out);
    f = fopen(argv[2], "wb"); fwrite(out, 1, %d, f); fclose(f);
    return 0;
}
'''
HOST_S = '''        .intel_syntax noprefix
        .text
        .globl  x87t_run
x87t_run:
        push    ebp\n        push    ebx\n        push    esi\n        push    edi
        mov     ebp, [esp+20]\n        mov     edi, [esp+24]\n        mov     ebx, [esp+28]
        call    x87t_body
        fninit
        pop     edi\n        pop     esi\n        pop     ebx\n        pop     ebp
        ret
        .include "body.S"
        .section .note.GNU-stack,"",@progbits
'''

def host(d):
    meta = json.load(open(os.path.join(d, 'meta.json')))
    open(os.path.join(d, 'host.c'), 'w').write(HOST_C % (meta['outsz'], meta['outsz']))
    open(os.path.join(d, 'host.S'), 'w').write(HOST_S)
    subprocess.check_call(['gcc', '-m32', '-O1', '-o', 'host', 'host.c', 'host.S'], cwd=d)
    subprocess.check_call(['./host', 'blob.bin', 'host.bin'], cwd=d)

def compare(d, post):
    meta = json.load(open(os.path.join(d, 'meta.json')))
    vals = [int(l.split()[0], 16) for l in open(post) if l.strip()]
    # framing: A5 (start), 5A, <outsz bytes>, A5
    i = vals.index(0x5A)
    got = bytes(vals[i + 1:i + 1 + meta['outsz']])
    exp = open(os.path.join(d, 'host.bin'), 'rb').read()
    if len(got) != len(exp):
        print('short dump: %d of %d bytes' % (len(got), len(exp))); return
    T, order = meta['templates'], meta['order']
    stats = {}; bad = []
    rs = 48 if meta['full'] else 8
    for k, (ti, cwi, ei) in enumerate(order):
        g, e = got[k * rs:(k + 1) * rs], exp[k * rs:(k + 1) * rs]
        s = stats.setdefault(ti, [0, 0, 0])
        s[0] += 1
        if meta['full']:
            gv, ev, gs, es = g[:40] + g[44:], e[:40] + e[44:], g[40:44], e[40:44]
        else:
            gv, ev, gs, es = g[:4], e[:4], g[4:8], e[4:8]
        if gv != ev: s[1] += 1
        if gs != es: s[2] += 1
        if gv != ev or gs != es: bad.append((k, ti, cwi, ei, gv != ev, g, e))
    print('%-55s %6s %6s %6s' % ('template', 'cases', 'valbad', 'swbad'))
    for ti in sorted(stats):
        s = stats[ti]
        print('%-55s %6d %6d %6d' % (T[ti][0][:55], s[0], s[1], s[2]))
    print('total cases %d, value mismatches %d, status-word-only mismatches %d' %
          (len(order), sum(1 for b in bad if b[4]), sum(1 for b in bad if not b[4])))
    json.dump([[b[1], b[2], b[3]] for b in bad], open(os.path.join(d, 'bad.json'), 'w'))
    if meta['full']:
        for (k, ti, cwi, ei, vb, g, e) in bad[:400]:
            pool = T[ti][1]
            print('\ncase %d T%d %s  cw %04X  entry %d %s' % (k, ti, T[ti][0], meta['cws'][cwi], ei, meta['pools'][pool][ei]))
            print('  ours: ' + g.hex(' ', 2)); print('  host: ' + e.hex(' ', 2))

if __name__ == '__main__':
    cmd, d = sys.argv[1], sys.argv[2]
    if cmd == 'gen': gen(d, int(sys.argv[3]) if len(sys.argv) > 3 else 1)
    elif cmd == 'full':
        seed = json.load(open(os.path.join(d, 'meta.json')))['seed'] if os.path.exists(os.path.join(d, 'meta.json')) else 1
        cases = [tuple(c) for c in json.load(open(sys.argv[3]))]
        gen(d, int(sys.argv[4]) if len(sys.argv) > 4 else seed, cases)
    elif cmd == 'host': host(d)
    elif cmd == 'compare': compare(d, sys.argv[3])
