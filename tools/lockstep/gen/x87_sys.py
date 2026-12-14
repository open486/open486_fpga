#!/usr/bin/env python3
"""x87_sys.py: random x87 system programs for the lockstep gate (core 3 against QEMU).

  x87_sys.py OUT.S --seed N [--count N]          then: tools/core3/lsrun.sh pm32 OUT.S (its skip lines are honoured)

One 64 KB ROM: 32-bit flat protected mode, paging on (identity 0-4 MB), CR0.NE and MP chosen by the seed. The body is
a random mix of x87 instructions with memory operands of every size (m16 / m32 / m64 / m80 real and integer, FBLD /
FBSTP, FNSAVE / FRSTOR, FNSTENV / FLDENV, FNSTCW / FLDCW, FNSTSW m16 / AX), with:
  * operands at page ends and across them, slow operations (FDIV / FSQRT / FPREM) just before stores;
  * pages made not present by the program (#PF: the handler maps the page in, the instruction runs again), INVLPG,
    CR3 reloads;
  * CR0.TS set by the program (#NM: a CWSDPMI-style handler (MOV CR0) or CLTS, then IRET);
  * thunks: far CALL / IRET from 32-bit code into a 16-bit code segment that runs on a 16-bit stack segment (ESP's
    high half garbage), x87 work with 16-bit addressing, a far CALL back into 32-bit code, RETF n home;
  * the PIT's IRQ 0 at random points (RTL only: QEMU steps with interrupts masked). Its handler sets TS, unmaps a data
    page, flushes the TLB or does x87 work inside FNSAVE / FRSTOR - all invisible to the program, so the events it
    causes (#NM, #PF) only run handler code. Every handler is in ROM F000:E000-EFFF, whose records both traces drop
    (`# lockstep-skip:`); the record of the IRET folds into the one before the event.
Results reach the trace through EDI (a running checksum of everything stored) and the registers. Kept out: the cases
QEMU does not model like a 486 - stack faults, unmasked exceptions, precision control, division by registers that may
be zero, the exception flags and C1 (status words are folded through a mask: C3 C2 C0 and TOP).
"""
import argparse, random, struct

B = 0xF0000
D = 0x100000                    # data: page 0 the operand table (copied from ROM), pages 1-14 stores and page-end tests
PT = 0x21000
CWS = (0x037F, 0x077F, 0x0B7F, 0x0F7F)      # PC 64 bits, all masked; RC nearest / down / up / chop

def f32(x): return struct.unpack('<I', struct.pack('<f', x))[0]
def f64(x): return struct.unpack('<Q', struct.pack('<d', x))[0]
def f80(x):
    """x (a normal double) as an 80-bit extended image (10 bytes, little endian)."""
    if x == 0: return b'\0' * 10
    s = 1 if x < 0 else 0
    b = f64(abs(x)); e = (b >> 52) & 0x7FF; m = b & ((1 << 52) - 1)
    m80 = (1 << 63) | (m << 11)
    return struct.pack('<QH', m80, (s << 15) | (e - 1023 + 16383))
def bcd(n):
    s = 0x80 if n < 0 else 0; n = abs(n); out = bytearray(10)
    for i in range(9):
        out[i] = (n % 10) | ((n // 10 % 10) << 4); n //= 100
    out[9] = s
    return bytes(out)

class Gen:
    def __init__(s, seed, count, quake=False, wchain=False):
        s.R = random.Random(seed); s.n = count; s.L = []; s.depth = 0; s.lab = 0; s.qk = quake or wchain; s.wc = wchain
        s.thunks = []; s.R16 = None
        s.ne = s.R.random() < 0.5; s.mp = s.R.random() < 0.3; s.nmv = s.R.choice(('cr0', 'clts'))
        s.pit = s.R.choice((150, 220, 300, 450, 700, 1100))
        s.irq = s.R.random() < 0.85
        if quake: s.irq = True; s.pit = s.R.choice((90, 150, 220))
        s.table()

    # ---------------------------------------------------------------- the operand table (page 0 of D)
    def table(s):
        R = s.R
        t = bytearray(0x600)
        s.T32, s.T64, s.T80, s.TI16, s.TI32, s.TI64, s.TBCD, s.TCW, s.TDIV = 0x000, 0x100, 0x200, 0x300, 0x340, 0x3C0, 0x440, 0x4E0, 0x500
        mag = lambda: R.choice((1, -1)) * R.uniform(0.01, 3000.0)
        for i in range(64): struct.pack_into('<I', t, s.T32 + 4 * i, f32(mag()))
        for i in range(32): struct.pack_into('<Q', t, s.T64 + 8 * i, f64(mag()))
        for i in range(16): t[s.T80 + 10 * i:s.T80 + 10 * i + 10] = f80(mag())
        for i in range(32): struct.pack_into('<h', t, s.TI16 + 2 * i, R.randrange(-3000, 3000) or 7)
        for i in range(32): struct.pack_into('<i', t, s.TI32 + 4 * i, R.randrange(-100000, 100000) or 11)
        for i in range(16): struct.pack_into('<q', t, s.TI64 + 8 * i, R.randrange(-10**12, 10**12))
        for i in range(16): t[s.TBCD + 10 * i:s.TBCD + 10 * i + 10] = bcd(R.randrange(-10**15, 10**15))
        for i, c in enumerate(CWS): struct.pack_into('<H', t, s.TCW + 2 * i, c)
        for i in range(32): struct.pack_into('<I', t, s.TDIV + 4 * i, f32(R.choice((1, -1)) * R.uniform(0.5, 2.0)))   # divisors / factors
        s.tab = bytes(t)

    def e(s, x): s.L.append('        ' + x)
    def label(s):
        s.lab += 1; return 'L%d' % s.lab

    # ---------------------------------------------------------------- operands
    def src(s, kind, a16=False):
        """A memory operand from the table: (size keyword, address expression)."""
        R = s.R; base = '[bx+%d]' if a16 else '[esi+%d]'
        if kind == 'm32': return 'dword ptr ' + base % (s.T32 + 4 * R.randrange(64))
        if kind == 'mdiv': return 'dword ptr ' + base % (s.TDIV + 4 * R.randrange(32))
        if kind == 'm64': return 'qword ptr ' + base % (s.T64 + 8 * R.randrange(32))
        if kind == 'm80': return 'tbyte ptr ' + base % (s.T80 + 10 * R.randrange(16))
        if kind == 'i16': return 'word ptr ' + base % (s.TI16 + 2 * R.randrange(32))
        if kind == 'i32': return 'dword ptr ' + base % (s.TI32 + 4 * R.randrange(32))
        if kind == 'i64': return 'qword ptr ' + base % (s.TI64 + 8 * R.randrange(16))
        if kind == 'bcd': return 'tbyte ptr ' + base % (s.TBCD + 10 * R.randrange(16))
        if kind == 'cw': return 'word ptr ' + base % (s.TCW + 2 * R.randrange(len(CWS)))
        raise ValueError(kind)

    def dst(s, size):
        """A store target in pages 1-14: anywhere, at a page end, or across one."""
        R = s.R; pg = R.randrange(1, 15)
        k = R.random()
        if k < 0.3: off = 0x1000 - size                                     # ends at the page end
        elif k < 0.5 and size > 1: off = 0x1000 - R.randrange(1, size)      # crosses into the next page
        else: off = R.randrange(0, 0x1000 - size) & ~1
        return pg * 0x1000 + off

    def fold(s, off, size, a16=False, mask=None):
        """Read back what was stored at D + off into EDI (in 32-bit code through ESI; 16-bit: [bx+off])."""
        b = '[bx+%d]' if a16 else '[esi+%d]'
        if mask is not None:
            s.e('mov     eax, 0x%x' % mask)
            s.e('and     ax, word ptr ' + b % off)
            s.e('add     edi, eax')
            s.e('rol     edi, 1')
            return
        p = 0
        while p < size:
            w = min(4, size - p)
            if w == 4: s.e('mov     eax, dword ptr ' + b % (off + p))
            elif w >= 2: s.e('movzx   eax, word ptr ' + b % (off + p)); w = 2
            else: s.e('movzx   eax, byte ptr ' + b % (off + p))
            s.e('xor     edi, eax')
            s.e('rol     edi, 1')
            p += w

    # ---------------------------------------------------------------- one x87 step
    def step(s, a16=False):
        R = s.R; d = s.depth
        need = lambda k: d >= k
        b = '[bx+%d]' if a16 else '[esi+%d]'
        c = R.randrange(100)
        st = lambda: R.randrange(min(d, 8))
        if d < 2 or (d < 6 and c < 30):                                   # loads
            k = R.choice(('m32', 'm64', 'm80', 'i16', 'i32', 'i64', 'bcd', 'const', 'reg', 'pgend'))
            if k == 'const': s.e(R.choice(('fld1', 'fldz', 'fldpi', 'fldl2e', 'fldlg2')))
            elif k == 'reg' and d > 0: s.e('fld     st(%d)' % st())
            elif k == 'pgend' and not a16:
                # a load across / at a page end: the bytes written first by integer stores
                sz = R.choice((4, 8, 10)); off = s.dst(sz)
                if sz == 4: img = s.tab[s.T32 + 4 * R.randrange(64):][:4]
                elif sz == 8: img = s.tab[s.T64 + 8 * R.randrange(32):][:8]
                else: img = s.tab[s.T80 + 10 * R.randrange(16):][:10]
                for p in range(0, sz, 2):
                    s.e('mov     word ptr [esi+%d], 0x%x' % (off + p, struct.unpack_from('<H', img, p)[0]))
                s.e('fld     %s ptr [esi+%d]' % ({4: 'dword', 8: 'qword', 10: 'tbyte'}[sz], off))
            elif k in ('i16', 'i32', 'i64'): s.e('fild    ' + s.src(k, a16))
            elif k == 'bcd': s.e('fbld    ' + s.src('bcd', a16))
            elif k in ('m32', 'm64', 'm80'): s.e('fld     ' + s.src(k, a16))
            else: s.e('fld1')
            s.depth += 1; return
        if d > 6 or (c < 50):                                              # stores (pop when deep)
            pop = d > 6 or R.random() < 0.5
            k = R.choice(('m32', 'm64', 'm80', 'i16', 'i32', 'i64', 'bcd', 'reg'))
            slow = R.random() < 0.25
            if slow:                                                       # a slow operation just before the store
                w = R.choice(('fdiv', 'fsqrt', 'fprem', 'fdivm64'))
                if w == 'fdiv': s.e('fdiv    ' + s.src('mdiv', a16))
                elif w == 'fdivm64': s.e('fmul    ' + s.src('mdiv', a16)); s.e('fdiv    ' + s.src('mdiv', a16))
                elif w == 'fsqrt': s.e('fabs'); s.e('fsqrt')
                elif d < 8:
                    s.e('fld     ' + s.src('mdiv', a16)); s.e('fxch    st(1)'); s.e('fprem'); s.e('fstp    st(1)')
                else: s.e('fdiv    ' + s.src('mdiv', a16))
            if k == 'reg':
                i = R.randrange(1, min(d, 8)) if d > 1 else 0
                s.e(('fstp    st(%d)' if pop else 'fst     st(%d)') % i)
                if pop: s.depth -= 1
                return
            if k in ('m80', 'i64', 'bcd'): pop = True                      # (pop-only forms)
            size = {'m32': 4, 'm64': 8, 'm80': 10, 'i16': 2, 'i32': 4, 'i64': 8, 'bcd': 10}[k]
            off = s.dst(size)
            if a16: off &= 0xFFFF
            kw = {4: 'dword', 8: 'qword', 10: 'tbyte', 2: 'word'}[size]
            if k in ('m32', 'm64', 'm80'): op = 'fstp' if pop else 'fst'
            elif k == 'bcd': op = 'fbstp'
            else: op = 'fistp' if pop else 'fist'
            s.e('%-7s %s ptr %s' % (op, kw, b % off))
            if pop: s.depth -= 1
            s.fold(off, size, a16)
            return
        # arithmetic / compare / control
        k = R.randrange(18)
        if k == 0: s.e('fadd    ' + s.src(R.choice(('m32', 'm64')), a16))
        elif k == 1: s.e('fsub    ' + s.src(R.choice(('m32', 'm64')), a16))
        elif k == 2: s.e('fmul    ' + s.src('mdiv', a16))
        elif k == 3: s.e('fdiv    ' + s.src('mdiv', a16))
        elif k == 4: s.e(R.choice(('fiadd', 'fisub', 'fisubr')) + '   ' + s.src(R.choice(('i16', 'i32')), a16))
        elif k == 5: s.e('fadd    st, st(%d)' % st())
        elif k == 6: s.e('fsub    st(%d), st' % st())
        elif k == 7 and d >= 2: s.e('faddp   st(%d), st' % R.randrange(1, min(d, 8))); s.depth -= 1
        elif k == 8: s.e('fxch    st(%d)' % R.randrange(1, min(d, 8)) if d > 1 else 'fchs')
        elif k == 9: s.e(R.choice(('fchs', 'fabs', 'frndint')))
        elif k == 10:                                                      # a compare, then FNSTSW AX
            s.e('fnclex')
            w = R.choice(('fcom m32', 'fcom st', 'fcomp', 'fucom', 'ftst', 'fxam'))
            if w == 'fcom m32': s.e('fcom    ' + s.src('m32', a16))
            elif w == 'fcom st': s.e('fcom    st(%d)' % st())
            elif w == 'fcomp' and d >= 2: s.e('fcomp   ' + s.src('m64', a16)); s.depth -= 1
            elif w == 'fucom': s.e('fucom   st(%d)' % st())
            elif w == 'fxam': s.e('fxam')
            else: s.e('ftst')
            if not a16 and (w == 'fxam' or R.random() < 0.5):      # (FNSTSW AX: compare.py knows its C1 in ROM code only)
                s.e('fnstsw  ax')
                s.e('and     eax, 0x4500')                              # (C3 C2 C0: QEMU does not model C1)
                if w != 'fxam': s.e('sahf')
                if w != 'fxam':
                    l = s.label(); s.e('%-7s %s' % (R.choice(('jb', 'jae', 'je', 'jne', 'jbe', 'ja')), l))
                    s.e('add     edi, 0x%x' % R.randrange(1 << 16)); s.L.append('%s:' % l)
            else:
                off = s.dst(2) & (0xFFFF if a16 else 0xFFFFFFFF)
                s.e('fnstsw  word ptr ' + b % off); s.fold(off, 2, a16, mask=0x7D00)
        elif k == 11:
            s.e('fldcw   ' + s.src('cw', a16))
        elif k == 12:
            off = s.dst(2) & (0xFFFF if a16 else 0xFFFFFFFF)
            s.e('fnstcw  word ptr ' + b % off); s.fold(off, 2, a16)
        elif k == 13 and not a16:                                          # FNSTENV / FLDENV
            off = 0x1000 * R.randrange(1, 15) + R.choice((0, 0x1000 - 28, 0x1000 - 14, 0x400))
            s.e('fnstenv [esi+%d]' % off)
            s.fold(off, 2, mask=0xFFFF); s.fold(off + 4, 2, mask=0x7D00); s.fold(off + 8, 2, mask=0xFFFF)
            s.e('fldenv  [esi+%d]' % off)
        elif k == 14 and not a16:                                          # FNSAVE / FRSTOR
            off = 0x1000 * R.randrange(1, 15) + R.choice((0, 0x1000 - 108, 0x1000 - 50, 0x200))
            s.e('fnsave  [esi+%d]' % off)
            s.fold(off, 2, mask=0xFFFF); s.fold(off + 4, 2, mask=0x7D00); s.fold(off + 8, 2, mask=0xFFFF)
            s.fold(off + 28, 10 * min(d, 8))
            if R.random() < 0.3: s.ints()
            s.e('frstor  [esi+%d]' % off)
        elif k == 15: s.e('fmul    ' + s.src('mdiv', a16))
        elif k == 16 and d >= 2: s.e('fmulp   st(%d), st' % R.randrange(1, min(d, 8))); s.depth -= 1
        else: s.e('fsubr   ' + s.src('m32', a16))

    def chain(s):
        """(--quake) Quake's span setup: FLD m32, FLD m32, FMUL, FSTP m32, FLD, FMUL, FSTP, FMUL m32, FSTP into three
        neighbouring dwords, then an integer load that the store-queue check ties to one of them (the same dword, the
        one next to it, or the same offset in another page) while its data still comes from the FPU."""
        R = s.R
        if s.depth > 4: s.e('fstp    st(0)'); s.depth -= 1
        if s.wc and R.random() < 0.6: return s.wchain()
        if R.random() < 0.35: s.e('call    setts')                         # #NM on the chain's first instruction
        x = R.randrange(1, 15) * 0x1000 + (R.randrange(4, 0x3F8) & ~3)
        k = R.randrange(4)
        a = x + 4 * R.randrange(3) if k == 0 else x + 12 if k == 1 else x - 4 if k == 2 else \
            ((x + R.randrange(1, 14) * 0x1000) % 0xE000 + 0x1000) + 4 * R.randrange(-1, 4)
        s.e('mov     dword ptr [esi+%d], 0x%x' % (a, R.randrange(1, 1 << 32)))     # (a known value: FNSAVE images there)
        s.e('fld     ' + s.src('m32')); s.e('fld     ' + s.src('mdiv')); s.e('fmul    st, st(1)')
        s.e('fstp    dword ptr [esi+%d]' % (x + 8))
        s.e('fld     ' + s.src('mdiv')); s.e('fmul    st, st(1)')
        s.e('fstp    dword ptr [esi+%d]' % (x + 4))
        s.e('fmul    ' + s.src('mdiv'))
        s.e('fstp    dword ptr [esi+%d]' % x)
        if R.random() < 0.5: s.ints()
        s.e('mov     eax, dword ptr [esi+%d]' % (s.T32 + 4 * R.randrange(64)))
        s.e('imul    eax, dword ptr [esi+%d]' % a)
        s.e('add     edi, eax'); s.e('rol     edi, 1')
        s.fold(x, 12)

    def wchain(s):
        """(--wchain) Quake's int -> float conversions (PUSH r; FILD [ESP]; ADD ESP, 4; FSTP m32) into neighbouring
        dwords, then an x87 instruction whose operand's page is not in the TLB (W walks it: the store queue must drain
        first), then a load that the store-queue check ties to one of the stores (overlapping, or the same page offset
        in another page): it waits in M for a store to drain and must not take the port from the rest of the queue
        while W waits (C3h4's Quake 320x200 stall)."""
        R = s.R
        if s.depth == 0: s.e('fld1'); s.depth += 1
        x = R.randrange(1, 15) * 0x1000 + (R.randrange(4, 0x3F0) & ~3)
        pg = R.randrange(1, 15) * 0x1000 + (R.randrange(0x3F8, 0xFF8) & ~3)            # (the walked page: away from x)
        k = R.randrange(4)
        a = x + R.choice((0, 1, 2, 4)) if k < 2 else x + 4 * R.randrange(3) - 0x1000 * R.randrange(1, 3) if x > 0x3000 \
            else x + 4 * R.randrange(3) + 0x1000 * R.randrange(1, 3)
        sz = R.choice(('word', 'dword')) if k < 2 else 'dword'
        s.e('mov     dword ptr [esi+%d], 0x%x' % (a & ~3, R.randrange(1, 1 << 32)))     # (known values)
        s.e('mov     dword ptr [esi+%d], 0x%x' % ((a & ~3) + 4, R.randrange(1, 1 << 32)))
        s.e('mov     dword ptr [esi+%d], 0x3f800000' % pg)                             # 1.0
        s.e('invlpg  [esi+%d]' % pg)
        n = R.randrange(1, 4)
        for j in range(n):
            s.e('push    %s' % R.choice(('edx', 'ecx', 'edi')))
            s.e('fild    dword ptr [esp]'); s.e('add     esp, 4')
            s.e('fstp    dword ptr [esi+%d]' % (x + 4 * j))
        if R.random() < 0.3: s.e('call    setts')
        s.e(R.choice(('fmul    dword ptr [esi+%d]', 'fld     dword ptr [esi+%d]', 'fadd    dword ptr [esi+%d]')) % pg)
        if s.R.random() < 0.7: s.e(R.choice(('add     edx, ecx', 'xor     ecx, edx', 'ror     edx, 7')))
        if sz == 'word': s.e('movzx   eax, word ptr [esi+%d]' % a)
        else: s.e('mov     eax, dword ptr [esi+%d]' % a)
        s.e('add     edi, eax'); s.e('rol     edi, 1')
        if any('fld     dword ptr [esi+%d]' % pg in l for l in s.L[-6:]): s.e('fstp    st(0)')
        s.fold(x, 4 * n)                                # (only the dwords stored: the rest may be an FNSAVE image)

    def ints(s):
        R = s.R
        for _ in range(R.randrange(1, 4)):
            s.e(R.choice(('imul    ecx, ecx, %d' % R.randrange(3, 99), 'add     edx, ecx', 'xor     ecx, edx',
                          'lea     edx, [edx+ecx*4+%d]' % R.randrange(100), 'ror     edx, 7')))

    # ---------------------------------------------------------------- system events the program makes itself
    def system(s):
        R = s.R; k = R.randrange(10)
        if k < 3:                                                           # a page not present: the next access faults
            pg = R.randrange(0, 15)
            s.e('and     dword ptr [0x%x], ~1' % (PT + (D >> 12) * 4 + pg * 4))
            s.e('invlpg  [esi+%d]' % (pg * 0x1000))
        elif k < 4:
            s.e('mov     eax, cr3'); s.e('mov     cr3, eax')
        elif k < 5:
            s.e('invlpg  [esi+%d]' % (R.randrange(15) * 0x1000 + R.randrange(0x1000)))
        elif k < 8:
            s.e('call    setts')                                            # #NM on the next x87 instruction
        elif k < 9:
            s.e('fnclex')
        else:
            s.e('fwait')

    def thunk_call(s):
        """A far transfer into a 16-bit thunk (generated afterwards) and back."""
        R = s.R; i = len(s.thunks)
        body = []
        save, s.L = s.L, body
        s.e('mov     dword ptr ds:[0x3010], esp')
        s.e('mov     word ptr ds:[0x3014], ss')
        s.e('mov     ax, 0x20')
        s.e('mov     ss, ax')
        s.e('mov     esp, 0x%04x%04x' % (R.randrange(1 << 16), R.choice((0xF000, 0xE800, 0x9000))))
        s.e('mov     ax, 0x28')
        s.e('mov     ds, ax')
        s.e('xor     bx, bx')
        s.e('push    0x%x' % R.randrange(1 << 16))
        for _ in range(R.randrange(2, 8)): s.step(a16=True)
        if R.random() < 0.5 and s.depth <= 7:                               # 16 -> 32 -> 16: a far CALL into 32-bit code
            s.L.append('        .byte   0x66, 0x9A')
            s.L.append('        .long   B + sub32')
            s.L.append('        .word   0x08')
        for _ in range(R.randrange(0, 4)): s.step(a16=True)
        s.e('pop     cx')
        s.e('mov     ax, 0x10')
        s.e('mov     ds, ax')
        s.e('lss     esp, ds:[0x3010]')
        s.L = save
        kpar = R.randrange(0, 3)
        name = 'th%d' % i
        s.thunks.append((name, body, kpar))
        for _ in range(kpar): s.e('push    0x%x' % R.randrange(1 << 32))
        if R.random() < 0.7:
            s.L.append('        .byte   0x9A')                              # call far 0018:thN (32-bit offset)
            s.L.append('        .long   %s' % name)
            s.L.append('        .word   0x18')
        else:                                                               # IRETD into it; its RETF comes back here
            l = s.label()                                                   # (the parameters already pushed)
            s.e('push    0x08'); s.e('push    OFFSET %s + B' % l)
            s.e('pushfd'); s.e('push    0x18'); s.e('push    OFFSET %s' % name); s.e('iretd')
            s.L.append('%s:' % l)

    # ---------------------------------------------------------------- the program
    def body(s):
        R = s.R; i = 0
        while i < s.n:
            r = R.random()
            if r < 0.06: s.system()
            elif r < 0.09: s.thunk_call()
            elif r < 0.15: s.ints()
            elif s.qk and r < 0.55: s.chain()
            elif r < 0.17 and s.depth > 0:                                  # a fresh stack now and then (bounded values)
                while s.depth > 0: s.e('fstp    st(0)'); s.depth -= 1
            else: s.step()
            i += 1
            if R.random() < 0.02 and s.depth > 0:
                off = s.dst(8); s.e('fst     qword ptr [esi+%d]' % off); s.fold(off, 8)

    def emit(s):
        R = s.R
        s.body()
        main = s.L
        out = []
        o = out.append
        cr0bits = (0x20 if s.ne else 0) | (0x02 if s.mp else 0)
        o('# x87_sys.py (lockstep gate): seed program - NE %d, MP %d, #NM handler %s, IRQ 0 %s (PIT count %d)' %
          (s.ne, s.mp, s.nmv, 'on' if s.irq else 'off', s.pit))
        o('# lockstep-skip: %x %x' % (B + 0xE000, B + 0xF000))
        o('''        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 flat
        .quad   0x00CF92000000FFFF              # 10 data32 flat
        .quad   0x00009A0F0000FFFF              # 18 code16, base F0000h
        .quad   0x000092050000FFFF              # 20 data16 (a 16-bit stack: B = 0), base 50000h
        .quad   0x000092100000FFFF              # 28 data16, base 100000h (the data pages)
gdtr:   .word   47
        .long   B + gdt
idtr:   .word   0x7FF
        .long   0x1000
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # IDT: every vector -> unexp; 7 #NM, 14 #PF, 20h IRQ 0, 21h-2Fh spurious
        xor     ecx, ecx
1:      mov     eax, OFFSET unexp + B
        cmp     ecx, 7
        jne     2f
        mov     eax, OFFSET nmh + B
2:      cmp     ecx, 14
        jne     2f
        mov     eax, OFFSET pfh + B
2:      cmp     ecx, 0x20
        jne     2f
        mov     eax, OFFSET irq0 + B
2:      cmp     ecx, 0x21
        jb      2f
        cmp     ecx, 0x30
        jae     2f
        mov     eax, OFFSET spur + B
2:      mov     edx, eax
        and     eax, 0xFFFF
        or      eax, 0x00080000
        mov     [0x1000 + ecx * 8], eax
        and     edx, 0xFFFF0000
        or      edx, 0x8E00
        mov     [0x1004 + ecx * 8], edx
        inc     ecx
        cmp     ecx, 256
        jb      1b
        lidt    [B + idtr]
        # paging: PD 20000h, PT 21000h identity 0-4 MB (P W U)
        mov     edi, 0x20000
        mov     ecx, 2048
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21007
        mov     edi, 0x21000
        mov     eax, 7
        mov     ecx, 1024
3:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     3b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        and     eax, ~0x2E
        or      eax, 0x80000000 | %d
        mov     cr0, eax
        jmp     4f
4:      # the operand table -> 100000h
        mov     esi, OFFSET tab + B
        mov     edi, 0x%x
        mov     ecx, %d
        rep     movsd
        mov     dword ptr [0x3000], 0x%x          # IRQ handler's random state
        call    irqon                           # (RTL only: the PIT's IRQ 0)
        fninit
        mov     esi, 0x%x
        xor     edi, edi
        xor     ecx, ecx
        xor     edx, edx
        mov     ebx, 0
        sti''' % (cr0bits, D, len(s.tab) // 4, R.randrange(1, 1 << 31), D))
        out.extend(main)
        while s.depth > 0: out.append('        fstp    st(0)'); s.depth -= 1
        o('''        cli
        mov     al, 0xFF
        out     0x21, al
        fnclex
        fnstsw  ax
        and     eax, 0x3800
        add     edi, eax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        # a 32-bit routine the 16-bit thunks call far (on their 16-bit stack, DS = the data segment)
sub32:  fld1
        fadd    st, st(0)
        fstp    st(0)
        imul    ecx, ecx, 5
        retf''')
        o('        .code16')
        for name, body, kpar in s.thunks:
            o('%s:' % name)
            out.extend(body)
            o('        .byte   0x66, 0xCA')                               # o32 retf n
            o('        .word   %d' % (4 * kpar))
        o('        .code32')
        o('        .org    0xD000')
        o('tab:')
        for p in range(0, len(s.tab), 4):
            o('        .long   0x%08x' % struct.unpack_from('<I', s.tab, p)[0])
        IRQON = '''        # irqon: the 8259s (master 20h-27h, slave 28h-2Fh) and the PIT's counter 0 (mode 2) - only on the RTL. QEMU
        # (a 486's reset CR0: CD / NW still set) gets no interrupts: its single steps are not exact with the PIT running
irqon:  pushfd
        push    eax
        mov     eax, cr0
        test    eax, 0x60000000
        jnz     1f
        # 8259s: master 20h-27h, slave 28h-2Fh; PIT counter 0 mode 2
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x28
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFF
        out     0xA1, al
        mov     al, 0x%02x
        out     0x21, al
        mov     al, 0x34
        out     0x43, al
        mov     al, 0x%02x
        out     0x40, al
        mov     al, 0x%02x
        out     0x40, al
1:      pop     eax
        popfd
        ret
''' % (0xFE if s.irq else 0xFF, s.pit & 0xFF, s.pit >> 8)
        nm = ('''nmh:    push    eax
        mov     eax, cr0
        and     al, 0xF3
        mov     cr0, eax
        pop     eax
        iretd''' if s.nmv == 'cr0' else '''nmh:    clts
        iretd''')
        o('''        .org    0xE000
        # ---- handlers (skipped in the comparison): they leave the program's state as it was ----
        # setts (here: EAX shows CR0, whose TS the RTL-only IRQ 0 handler may have set)
setts:  push    eax
        mov     eax, cr0
        or      al, 0x08
        mov     cr0, eax
        pop     eax
        ret
%s
%s        # #PF: map the page in (P), INVLPG it, run the instruction again
pfh:    push    eax
        push    ecx
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        mov     eax, cr2
        shr     eax, 12
        or      dword ptr [0x21000 + eax * 4], 1
        mov     eax, cr2
        invlpg  [eax]
        pop     ds
        pop     ecx
        pop     eax
        add     esp, 4
        iretd
        # IRQ 0: one of nothing / set TS / x87 work inside FNSAVE - FRSTOR / flush the TLB / unmap a data page
irq0:   push    eax
        push    ecx
        push    edx
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        mov     eax, [0x3000]
        imul    eax, eax, 1103515245
        add     eax, 12345
        mov     [0x3000], eax
        mov     ecx, eax
        shr     ecx, 16
        and     ecx, 7
        cmp     ecx, 1
        jne     1f
        mov     edx, cr0
        or      dl, 8
        mov     cr0, edx
        jmp     9f
1:      cmp     ecx, 2
        jne     1f
        fnsave  [0x2000]
        fld1
        fldpi
        fmul    st, st(1)
        fsqrt
        fstp    dword ptr [0x2100]
        fstp    st(0)
        frstor  [0x2000]
        jmp     9f
1:      cmp     ecx, 3
        jne     1f
        mov     edx, cr3
        mov     cr3, edx
        jmp     9f
1:      cmp     ecx, 5
        ja      9f
        shr     eax, 20
        and     eax, 15
        cmp     eax, 15
        je      9f
        and     dword ptr [0x%x + eax * 4], ~1
        shl     eax, 12
        invlpg  [0x%x + eax]
9:      mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     edx
        pop     ecx
        pop     eax
        iretd
spur:   push    eax
        mov     al, 0x20
        out     0x20, al
        out     0xA0, al
        pop     eax
        iretd
unexp:  cli
        mov     al, 0xBD
        out     0x80, al
        hlt
        jmp     unexp
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000''' % (nm, IRQON, PT + (D >> 12) * 4, D))
        t = '\n'.join(out) + '\n'
        return t.replace('0x000092100000FFFF', '0x000092%02X%04XFFFF' % ((D >> 16) & 0xFF, D & 0xFFFF))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out'); ap.add_argument('--seed', type=int, default=1); ap.add_argument('--count', type=int, default=1500)
    ap.add_argument('--quake', action='store_true', help='Quake-style FLD / FMUL / FSTP m32 chains, a load tied to them')
    ap.add_argument('--cpage', action='store_true',
                    help='data pages at 1F0000h: their page hash is that of the ROM code pages (stores queue icache invalidations)')
    ap.add_argument('--wchain', action='store_true',
                    help='(with the Quake chains) FILD / FSTP m32 conversions, an x87 operand W walks, a load tied to the stores')
    a = ap.parse_args()
    if a.cpage:
        global D
        D = 0x1F0000
    open(a.out, 'w').write(Gen(a.seed, a.count, a.quake, a.wchain).emit())

if __name__ == '__main__':
    main()
