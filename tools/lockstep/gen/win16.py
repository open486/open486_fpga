#!/usr/bin/env python3
"""win16.py: random Win16-style far CALL / RETF n programs for the lockstep gate (core 3 against QEMU).

  win16.py OUT.S --seed N [--rounds N] [--loops N] [--cpl 0|3]     then: tools/core3/lsrun.sh pm32 OUT.S

Windows 95 GDI on core 3 (board): intermittent #GP at a 16-bit RETF n that pops a bad CS (one word of a far return
frame lost or shifted). This generator runs Win16-shaped code in 16-bit protected-mode code segments (LDT selectors,
bases not page aligned) on 16-bit stack segments (B = 0) whose frames straddle page boundaries:
  * far functions with the Win16 prologs / epilogs: `mov ax, DGROUP` or `push ds / pop ax / nop`, `inc bp / push bp /
    mov bp, sp / push ds / mov ds, ax` (or `push ds / pop ds`), locals, SI / DI saved, `lea sp, [bp-2] / pop ds /
    pop bp / dec bp / retf n`; GDI's `push OFFSET stub` + near `ret` into a shared `retf n` stub;
  * callers: direct far CALL (9A), far CALL through memory (FF /3, [disp16] and [bx+disp8]), PUSH CS + near CALL,
    a RETF used as a far jump (push cs / push ret / push sel / push off / retf), far JMP thunks (EA), 66h far calls
    to RETFD functions; near helpers with RET n, CALL r16;
  * `mov reg, [bp+n]` right after pushes, pushes / pops of segment registers (DS reloaded from the stack), LES,
    PUSHA / POPA, ENTER / LEAVE, 66h pushes, short forward branches;
  * stack switches between two 16-bit stacks (MOV SS / MOV SP, LSS), stack tops placed a few bytes above a page
    boundary, sometimes an odd SS base (words split across pages).
Ring 3 (--cpl 3, the default; IOPL 0) or ring 0 (--cpl 0: interrupt frames land on the 16-bit stack).
The PIT's IRQ 0 interrupts it at random points (RTL only: QEMU runs with no interrupt; tools/lockstep/gen/x87_sys.py's
scheme). Its ring-0 handler makes the program's next accesses slow without changing what they see: stack pages not
present (ring 3 only) or their A / D bits cleared, code pages not present, accessed bits of LDT descriptors cleared,
CR3 reloaded, LDT descriptors marked not present (the #NP / #SS handler sets P again and restarts), stack-page
cache evictions, and in ring 3 a simulated interrupt reflection (a 16-bit IRET frame written below SP, a ring-3
32-bit routine run on the 16-bit stack). INT 42h does the same from the program. GDI-shaped functions take a
parameter-error path (KERNEL-style unwind to the stub at [bp-2]); 'ptr' functions take a far pointer to the caller's
locals (ES / DS = SS). The #PF handler maps the page in again. Handlers live in ROM F000:E000-EFFF, skipped in the comparison.
Results reach the trace through the registers (every function's AX folds into SI / DI in the driver).
"""
import argparse, random

B = 0xF0000
SEGS = [0x1000, 0x3C00, 0x6800, 0x9400]          # ROM offsets of the 16-bit code segments (0x2C00 bytes each)
SEGLEN = 0x2C00
GDT, LDT, TSS, IDT = 0x30000, 0x31000, 0x32000, 0x1000
PD, PT = 0x20000, 0x21000
DGBASE = 0x100000
NDG = 4
DGLIM = 0x3FFF
FPTAB = 0x10            # (each DGROUP) far pointers of the far functions: 4 bytes each
LPTAB = 0x300           # (each DGROUP) far data pointers (off, DGROUP selector)
SPTAB = 0x380           # (each DGROUP) stack pointers (SP, SS) for LSS
DATA0, DATA1 = 0x400, 0x3E00


class Fn:
    pass


class Gen:
    def __init__(s, seed, rounds, loops, cpl, nf, perr=False):
        R = s.R = random.Random(seed)
        s.cpl = cpl
        s.perr = perr           # (--perr) more GDI functions, half their checks fail (KERNEL's HandleParamError)
        s.rounds, s.loops, s.nf = rounds, loops, nf
        s.lab = 0
        s.pit = R.choice((15, 25, 40, 60, 90, 150))
        s.irq = R.random() < 0.92
        # LDT selectors: distinct random indices
        idx = R.sample(range(2, 500), 4 + NDG + 2)
        rpl = cpl
        s.csel = [(i << 3) | 4 | rpl for i in idx[0:4]]
        s.dsel = [(i << 3) | 4 | rpl for i in idx[4:4 + NDG]]
        s.ssel = [(i << 3) | 4 | rpl for i in idx[4 + NDG:]]
        s.dgb = [DGBASE + k * 0x5000 + R.randrange(0, 0x80) * 0x10 for k in range(NDG)]
        s.ssb = []
        for k in range(2):
            b = 0x50000 + k * 0x18000 + R.randrange(0, 0x100) * 0x10
            if R.random() < 0.25: b += R.choice((1, 2, 3, 6, 0xA))       # odd / unaligned base: words across pages
            s.ssb.append(b)
        s.hi = R.randrange(1, 0x10000) if (cpl == 0 and R.random() < 0.5) else 0   # ESP[31:16] (ring 0 only)
        s.fns = []
        s.stubs = {}            # (seg, n, kind) -> label
        s.make_fns()

    def label(s, p='L'):
        s.lab += 1
        return '%s%d' % (p, s.lab)

    # ------------------------------------------------------------------------------------------------ call graph
    def make_fns(s):
        R = s.R
        for i in range(s.nf):
            f = Fn()
            f.i = i; f.name = 'f%d' % i
            f.seg = R.randrange(4)
            r = R.random()
            f.kind = 'near' if r < 0.22 else 'far32' if r < 0.27 else 'thunk' if r < 0.33 else 'gdi' if r < (0.65 if s.perr else 0.45) else 'far'
            f.nargs = R.choice((0, 1, 1, 2, 2, 3, 4))
            if f.kind == 'gdi': f.nargs = max(1, f.nargs)
            if f.kind == 'far' and R.random() < 0.15: f.kind = 'ptr'; f.nargs = 2
            f.cdecl = f.kind in ('far', 'near') and R.random() < 0.12     # caller pops the arguments
            f.cost = 0
            s.fns.append(f)
        # bodies are made from the last function down: a function calls only later ones (no recursion)
        for f in reversed(s.fns):
            s.make_body(f)

    def callees(s, f, near_ok):
        out = []
        for g in s.fns[f.i + 1:]:
            if g.kind == 'near' and (not near_ok or g.seg != f.seg): continue
            if g.kind == 'ptr': continue                    # (called only with a pointer to the caller's locals)
            if g.cost > 160: continue
            out.append(g)
        return out

    # ------------------------------------------------------------------------------------------------ helpers
    def segof(s, f): return 's%d' % f.seg

    def frame(s, f):
        """argument offset from BP"""
        if f.kind == 'near': return 4
        if f.kind == 'far32': return 10
        return 8 if f.stub else 6

    def make_body(s, f):
        R = s.R
        L = []
        e = lambda x: L.append('        ' + x)
        cost = 0
        f.stub = None
        if f.kind == 'thunk':
            # a far JMP to a far function with the same argument count (Win16 entry thunk); else a plain far fn
            tg = [g for g in s.fns[f.i + 1:] if g.kind == 'far' and not g.cdecl and g.nargs == f.nargs and g.cost <= 200]
            if tg:
                g = R.choice(tg)
                if R.random() < 0.5: e('mov     ax, 0x%x' % R.choice(s.dsel))
                if R.random() < 0.3: e('push    ds'); e('pop     es')
                L.append('        .byte   0xEA')
                L.append('        .word   %s - %s, 0x%x' % (g.name, s.segof(g), s.csel[g.seg]))
                f.body = L; f.cost = 3 + g.cost
                return
            f.kind = 'far'
        if f.kind == 'gdi':
            return s.make_gdi(f)
        if f.kind == 'ptr':
            return s.make_ptr(f)
        far = f.kind != 'near'
        # ---- prolog
        ds_saved = False; si_di = False; loc = 0
        if f.kind == 'far' and R.random() < 0.35:
            f.stub = True                       # GDI: push OFFSET stub (a shared `retf n`), near RET at the end
        if f.stub:
            key = (f.seg, 0 if f.cdecl else f.nargs)
            if key not in s.stubs: s.stubs[key] = s.label('st')
            f.stubl = s.stubs[key]
            L.append('        .byte   0x68')
            L.append('        .word   %s - %s' % (f.stubl, s.segof(f)))
            cost += 1
        p = R.random()
        if far:
            dsv = R.choice(s.dsel)
            if p < 0.45:
                e('mov     ax, 0x%x' % dsv)
                e('inc     bp'); e('push    bp'); e('mov     bp, sp')
                e('push    ds'); e('mov     ds, ax'); ds_saved = True
                cost += 6
            elif p < 0.6:
                e('push    ds'); e('pop     ax'); e('nop')
                e('inc     bp'); e('push    bp'); e('mov     bp, sp')
                e('push    ds'); e('mov     ds, ax'); ds_saved = True
                cost += 8
            elif p < 0.8:
                e('mov     ax, 0x%x' % dsv)                         # (TASKMAN's GDI 0005:2793)
                e('inc     bp'); e('push    bp'); e('mov     bp, sp')
                e('push    ds'); e('pop     ds')
                e('push    ds'); ds_saved = True
                cost += 7
            elif p < 0.88 and f.kind == 'far':
                e('enter   0, 0'); cost += 1
            else:
                e('push    bp'); e('mov     bp, sp'); cost += 2
        else:
            if p < 0.8: e('push    bp'); e('mov     bp, sp'); cost += 2
            else: e('enter   0, 0'); cost += 1
        f.ds_saved = ds_saved
        if R.random() < 0.6:
            loc = R.choice((2, 4, 6, 8, 0x10, 0x22))
            e('sub     sp, %d' % loc); cost += 1
        if R.random() < 0.5:
            e('push    si'); e('push    di'); si_di = True; cost += 2
        ebx = R.random() < 0.15
        if ebx: e('.byte   0x66'); e('push    bx'); cost += 1          # (GDI: push ebx in 16-bit code)
        base_loc = -(2 if ds_saved else 0) - loc          # locals: [bp+base_loc .. bp+base_loc+loc)
        a0 = s.frame(f)
        # ---- body
        nsteps = R.randrange(2, 12)
        s.winit = set()
        for _ in range(nsteps):
            cost += s.step(f, e, L, a0, base_loc, loc, si_di)
        # return value
        if R.random() < 0.5: e('mov     ax, word ptr [bp+%d]' % (a0 + 2 * R.randrange(f.nargs))) if f.nargs else e('mov     ax, 0x%x' % R.randrange(1 << 16))
        e('add     ax, cx'); cost += 2
        # ---- epilog
        if ebx: e('.byte   0x66'); e('pop     bx'); cost += 1
        if si_di: e('pop     di'); e('pop     si'); cost += 2
        n = 0 if f.cdecl else 2 * f.nargs
        if far and ds_saved:
            q = R.random()
            if q < 0.7 or not loc: e('lea     sp, [bp-2]')        # (never SP above the saved DS: ring-0
            else: e('add     sp, %d' % loc)                       #  interrupt frames land below SP)
            e('pop     ds'); e('pop     bp'); e('dec     bp'); cost += 5
        elif R.random() < 0.5:
            e('leave'); cost += 1
        else:
            e('mov     sp, bp'); e('pop     bp'); cost += 2
        if f.stub:
            e('ret'); cost += 2
        elif f.kind == 'near':
            e('ret     %d' % n if n else 'ret'); cost += 1
        elif f.kind == 'far32':
            L.append('        .byte   0x66, 0xCA'); L.append('        .word   %d' % n); cost += 1
        else:
            e('retf    %d' % n if n else 'retf'); cost += 1
        f.body = L
        f.cost = cost

    def make_gdi(s, f):
        """GDI.EXE's shape (0001:54E6, 0005:2770 / 2793): frame, PUSH OFFSET stub ([bp-2]), the handle / pointer
        check (a near helper; a bad parameter - 1 in 4 here - goes to KERNEL's error handler, which unwinds the frame:
        SP = BP, BX = [bp-2] the stub, POP BP, far jump to CS:stub - the stub's RETF n returns to the caller), the
        body, POP CX (the stub), POP BP, RETF n"""
        R = s.R
        L = []
        e = lambda x: L.append('        ' + x)
        f.stub = None
        key = (f.seg, f.nargs)
        if key not in s.stubs: s.stubs[key] = s.label('st')
        inc = R.random() < 0.35
        if inc:
            e('mov     ax, 0x%x' % R.choice(s.dsel)); e('inc     bp'); e('push    bp'); e('mov     bp, sp')
            e('push    ds'); e('pop     ds')
        else:
            e('push    bp'); e('mov     bp, sp')
        L.append('        .byte   0x68')
        L.append('        .word   %s - %s' % (s.stubs[key], s.segof(f)))
        ebx = R.random() < 0.25
        if ebx: e('.byte   0x66'); e('push    bx')
        if R.random() < 0.35:
            # (0005:2770 CreateFontIndirect: the pointer pushed for a far helper, checked first - an error leaves it
            # on the stack for KERNEL's unwind)
            e('mov     ax, word ptr [bp+%d]' % (6 + 2 * R.randrange(f.nargs)))
            e('mov     cx, word ptr [bp+%d]' % (6 + 2 * R.randrange(f.nargs)))
            e('push    cx'); e('push    ax')
            e('mov     bx, ax')
            e('call    chk%d' % f.seg)
            e('push    cs'); e('call    kp4_%d' % f.seg)
        else:
            e('mov     bx, word ptr [bp+%d]' % (6 + 2 * R.randrange(f.nargs)))
            e('call    chk%d' % f.seg)
        cost = 12
        s.winit = set()
        for _ in range(R.randrange(1, 7)):
            cost += s.step(f, e, L, 6, 0, 0, False)
        if ebx: e('.byte   0x66'); e('pop     bx')
        e('pop     cx')
        e('add     ax, cx')
        if inc: e('pop     bp'); e('dec     bp')
        else: e('pop     bp')
        e('retf    %d' % (2 * f.nargs))
        f.body = L
        f.cost = cost + 14

    def make_ptr(s, f):
        """a far function taking a far pointer to 4 bytes of its caller's frame (CreateFontIndirect's LPLOGFONT):
        validated as GDI 2B75 does (MOV ES, CX / touch the last byte), read and written through ES and through DS = SS"""
        R = s.R
        L = []
        e = lambda x: L.append('        ' + x)
        f.stub = None
        e('push    bp'); e('mov     bp, sp'); e('push    ds')
        if R.random() < 0.5:
            L.append('        .byte   0x68'); L.append('        .word   0x%x' % R.randrange(1 << 16))   # (a stub slot)
            e('mov     ax, word ptr [bp+6]'); e('mov     cx, word ptr [bp+8]'); e('push    cx'); e('push    ax')
            e('mov     es, cx'); e('mov     bx, 3'); e('dec     bx'); e('add     bx, ax'); e('mov     bl, byte ptr es:[bx]')
            e('pop     ax'); e('pop     cx'); e('add     sp, 2')
        e('les     bx, dword ptr [bp+6]')
        e('mov     dx, word ptr es:[bx]')
        e('add     dx, word ptr es:[bx+2]')
        e('mov     word ptr es:[bx], dx')
        if R.random() < 0.6:
            e('push    es'); e('pop     ds')
        else:
            e('mov     ax, es'); e('mov     ds, ax')
        e('add     dx, word ptr [bx+2]')
        e('mov     word ptr [bx+2], dx')
        e('mov     ax, word ptr [bx]')
        e('pop     ds'); e('pop     bp')
        e('retf    4')
        f.body = L
        f.cost = 30

    def step(s, f, e, L, a0, bl, loc, si_di):
        """one random body step; returns its dynamic instruction count"""
        R = s.R
        r = R.random()
        reg = R.choice(('ax', 'bx', 'cx', 'dx'))
        if r < 0.12 and f.nargs:
            e('mov     %s, word ptr [bp+%d]' % (reg, a0 + 2 * R.randrange(f.nargs)))
            if reg != 'cx': e('add     cx, %s' % reg)
            return 2
        if r < 0.20 and loc:
            o = bl + 2 * R.randrange(loc // 2)
            if R.random() < 0.5 or not s.winit:         # (a local is read only after a write: at ring 0 the
                e('mov     word ptr [bp%+d], %s' % (o, reg)); s.winit.add(o)   #  interrupt frames land below SP)
            else:
                o = R.choice(sorted(s.winit))
                e('mov     %s, word ptr [bp%+d]' % (reg, o)); e('xor     cx, %s' % reg) if reg != 'cx' else None
            return 2
        if r < 0.26:
            # pushes, then reads of them through BP / SP (mov reg, [bp+n] right after the pushes)
            k = R.randrange(1, 4)
            vals = []
            for j in range(k):
                c = R.random()
                if c < 0.3: e('push    %s' % R.choice(('ax', 'cx', 'dx', 'bx')));
                elif c < 0.55 and f.nargs: e('push    word ptr [bp+%d]' % (a0 + 2 * R.randrange(f.nargs)))
                elif c < 0.75: e('push    0x%x' % R.randrange(1 << 16))
                else: e('push    %s' % R.choice(('ds', 'es', 'ss', 'cs')))
            if R.random() < 0.6:
                e('mov     bx, sp'); e('mov     dx, word ptr ss:[bx+%d]' % (2 * R.randrange(k)))
                e('add     cx, dx')
            if f.nargs and R.random() < 0.5:
                e('mov     ax, word ptr [bp+%d]' % (a0 + 2 * R.randrange(f.nargs)))
            for j in range(k):
                e('pop     %s' % R.choice(('ax', 'dx', 'bx'))) if R.random() < 0.8 else e('add     sp, 2')
            return 2 * k + 4
        if r < 0.34:
            # segment loads: DS / ES from the stack or a constant, then a use
            c = R.random()
            if c < 0.3: e('push    ds'); e('pop     ds')
            elif c < 0.5: e('push    ds'); e('pop     es')
            elif c < 0.65: e('mov     ax, 0x%x' % R.choice(s.dsel)); e('mov     es, ax')
            elif c < 0.75: e('push    0x%x' % R.choice(s.dsel)); e('pop     es')
            elif c < 0.85:
                e('les     bx, dword ptr ds:[0x%x]' % (LPTAB + 4 * R.randrange(NDG * 2)))
                e('mov     ax, word ptr es:[bx]'); e('add     cx, ax')
                return 3
            else: e('push    ss'); e('pop     es')
            if R.random() < 0.6:
                e('mov     dx, word ptr ds:[0x%x]' % (DATA0 + 2 * R.randrange(0x800))); e('add     cx, dx')
                return 4
            return 2
        if r < 0.42:
            e(R.choice(('add', 'sub', 'xor', 'or', 'and', 'adc')) + '     %s, 0x%x' % (reg, R.randrange(1 << 16)))
            e('add     cx, %s' % reg if reg != 'cx' else 'inc     cx')
            return 2
        if r < 0.47:
            o = DATA0 + 2 * R.randrange(0x800)
            if R.random() < 0.5: e('mov     word ptr ds:[0x%x], cx' % o)
            else: e('add     cx, word ptr ds:[0x%x]' % o)
            return 1
        if r < 0.50:
            lb = s.label()
            e('test    cx, %d' % (1 << R.randrange(8))); e('%s      %s' % (R.choice(('jz', 'jnz')), lb))
            e('add     cx, 0x%x' % R.randrange(1 << 16)); e('xor     dx, cx')
            L.append('%s:' % lb)
            return 3
        if r < 0.53:
            e('pusha'); e('mov     bx, sp'); e('mov     ax, word ptr ss:[bx+%d]' % (2 * R.randrange(8))); e('mov     word ptr ss:[bx+12], ax'); e('popa')
            return 5
        if r < 0.55:
            e('.byte   0x66'); e('push    ax'); e('.byte   0x66'); e('pop     dx'); e('add     cx, dx')
            return 3
        if r < 0.57:
            e('int     0x42')                   # (a DPMI / INT 21h-style call into ring 0: QEMU runs it too)
            return 2
        # a far pointer to this frame's locals (Win16: SS:offset, the callee reads / writes them through ES and DS = SS)
        pf = [g for g in s.fns[f.i + 1:] if g.kind == 'ptr']
        if loc >= 4 and pf and R.random() < 0.3:
            g = R.choice(pf)
            o = bl + 2 * R.randrange(loc // 2 - 1)
            e('mov     word ptr [bp%+d], ax' % o); e('mov     word ptr [bp%+d], cx' % (o + 2))
            s.winit.update((o, o + 2))
            e('push    ss'); e('lea     ax, [bp%+d]' % o); e('push    ax')
            L.append('        .byte   0x9A'); L.append('        .word   %s - %s, 0x%x' % (g.name, s.segof(g), s.csel[g.seg]))
            e('add     cx, ax'); e('add     cx, word ptr [bp%+d]' % o); e('xor     dx, word ptr [bp%+d]' % (o + 2))
            return 9 + g.cost
        # calls
        cs = s.callees(f, True)
        if not cs: return 0
        g = R.choice(cs)
        return s.call(f, g, e, L, a0)

    def call(s, f, g, e, L, a0):
        """a call of g from f; returns the dynamic instruction count"""
        R = s.R
        cost = 0
        for j in range(g.nargs):
            c = R.random()
            if c < 0.3 and f is not None and f.nargs: e('push    word ptr [bp+%d]' % (a0 + 2 * R.randrange(f.nargs)))
            elif c < 0.55: e('push    %s' % R.choice(('ax', 'cx', 'dx', 'si', 'di')))
            elif c < 0.7: e('push    ds')
            else: e('push    0x%x' % R.randrange(1 << 16))
            cost += 1
        same = f is not None and f.seg == g.seg
        if g.kind == 'near':
            if R.random() < 0.7: e('call    %s' % g.name)
            else:
                L.append('        .byte   0xBB'); L.append('        .word   %s - %s' % (g.name, s.segof(g)))
                e('call    bx'); cost += 1
        elif g.kind == 'far32':
            L.append('        .byte   0x66, 0x9A'); L.append('        .long   %s - %s' % (g.name, s.segof(g)))
            L.append('        .word   0x%x' % s.csel[g.seg])
        else:
            c = R.random()
            if same and c < 0.2:
                e('push    cs'); e('call    %s' % g.name); cost += 1
            elif c < 0.35:
                # FF /3 through DS's table
                L.append('        .byte   0xFF, 0x1E'); L.append('        .word   0x%x' % (FPTAB + 4 * g.i))
            elif c < 0.45:
                L.append('        .byte   0xBB'); L.append('        .word   0x%x' % ((FPTAB + 4 * g.i - 0x40) & 0xFFFF))
                L.append('        .byte   0xFF, 0x5F, 0x40')                     # call far [bx+40h]
                cost += 1
            elif c < 0.55 and f is not None:
                # RETF as a far jump: push cs / push the return / push target sel / off / retf
                lb = s.label('R')
                e('push    cs')
                L.append('        .byte   0x68'); L.append('        .word   %s - %s' % (lb, s.segof(f)))
                e('push    0x%x' % s.csel[g.seg])
                L.append('        .byte   0x68'); L.append('        .word   %s - %s' % (g.name, s.segof(g)))
                e('retf')
                L.append('%s:' % lb)
                cost += 4
            else:
                L.append('        .byte   0x9A'); L.append('        .word   %s - %s, 0x%x' % (g.name, s.segof(g), s.csel[g.seg]))
        cost += 1
        if g.cdecl and g.nargs: e('add     sp, %d' % (2 * g.nargs)); cost += 1
        q = R.random()
        if q < 0.5: e('add     cx, ax')
        elif q < 0.7: e('xor     dx, ax'); e('add     cx, dx'); cost += 1
        else: e('mov     bx, ax'); e('add     cx, bx'); cost += 1
        return cost + 1 + g.cost

    # ------------------------------------------------------------------------------------------------ driver
    def sp_near_page(s, k):
        """an SP on stack k a few bytes above a page boundary (linear)"""
        R = s.R
        b = s.ssb[k]
        while True:
            m = R.randrange((b + 0x3000) >> 12, (b + 0xF000) >> 12)
            sp = (m << 12) - b + R.randrange(0, 0x60) * 2 + R.choice((0, 0, 0, 0x40, 0x100, 0x200))
            sp &= ~1
            if 0x3000 <= sp <= 0xF000: return sp

    def driver(s):
        R = s.R
        L = []
        e = lambda x: L.append('        ' + x)
        cur = 0
        for rd in range(s.rounds):
            c = R.random()
            sp = s.sp_near_page(cur if c >= 0.25 else 1 - cur)
            if c < 0.12:
                cur = 1 - cur
                e('mov     ax, 0x%x' % s.ssel[cur]); e('mov     ss, ax'); e('mov     sp, 0x%x' % sp)
            elif c < 0.25:
                cur = 1 - cur
                # LSS from the table in DS (patched in by the setup: SPTAB entry rd % 8)
                j = R.randrange(8)
                e('mov     word ptr ds:[0x%x], 0x%x' % (SPTAB + 4 * j, sp))
                e('mov     word ptr ds:[0x%x], 0x%x' % (SPTAB + 4 * j + 2, s.ssel[cur]))
                e('lss     sp, dword ptr ds:[0x%x]' % (SPTAB + 4 * j))
            else:
                e('mov     sp, 0x%x' % sp)
            if R.random() < 0.3:
                e('mov     ax, 0x%x' % R.choice(s.dsel)); e('mov     ds, ax')
            for _ in range(R.randrange(1, 4)):
                cs = [g for g in s.fns if g.kind != 'ptr' and (g.kind != 'near' or g.seg == 0)]
                g = R.choice(cs)
                Lf = []
                s.call(None, g, lambda x: Lf.append('        ' + x), Lf, 0)
                L.extend(Lf)
                e('add     si, ax'); e('adc     di, cx')
        return L

    # ------------------------------------------------------------------------------------------------ the program
    def desc(s, base, lim, typ, dpl, big=0):
        lo = (lim & 0xFFFF) | ((base & 0xFFFF) << 16)
        hi = ((base >> 16) & 0xFF) | ((0x80 | (dpl << 5) | 0x10 | typ) << 8) | (((lim >> 16) & 0xF) << 16) | \
             (big << 22) | (base & 0xFF000000)
        return lo, hi

    def emit(s):
        R = s.R
        drv = s.driver()
        cpl = s.cpl
        out = []
        o = out.append
        o('# win16.py (lockstep gate): seed program - CPL %d, IRQ 0 %s (PIT count %d), %d functions, %d rounds x %d' %
          (cpl, 'on' if s.irq else 'off', s.pit, s.nf, s.rounds, s.loops))
        o('# code selectors %s, DGROUPs %s, stacks %s (bases %s), ESP[31:16] %04x' %
          (' '.join('%04x' % x for x in s.csel), ' '.join('%04x' % x for x in s.dsel), ' '.join('%04x' % x for x in s.ssel),
           ' '.join('%x' % x for x in s.ssb), s.hi))
        o('# lockstep-skip: %x %x' % (B + 0xE000, B + 0xF000))
        # LDT image
        ldt = {}
        for k in range(4): ldt[s.csel[k] >> 3] = s.desc(B + SEGS[k], SEGLEN - 1, 0xA, cpl)
        for k in range(NDG): ldt[s.dsel[k] >> 3] = s.desc(s.dgb[k], DGLIM, 0x2, cpl)
        for k in range(2): ldt[s.ssel[k] >> 3] = s.desc(s.ssb[k], 0xFFFF, 0x2, cpl)
        sp0 = s.sp_near_page(0)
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
        .quad   0x00CFFA000000FFFF              # 18 code32 flat DPL 3 (unused)
        .long   0x%04x0067, 0x%08x               # 20 TSS
        .long   0x%04x0FFF, 0x%08x               # 28 LDT
gdtr:   .word   47
        .long   B + gdt
gdtr2:  .word   47
        .long   0x%x
idtr:   .word   0x7FF
        .long   0x%x
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # GDT -> RAM, LDT from ROM, TSS
        mov     esi, OFFSET gdt + B
        mov     edi, 0x%x
        mov     ecx, 12
        rep     movsd
        lgdt    [B + gdtr2]
        mov     edi, 0x%x
        mov     ecx, 0x400 + 0x20
        xor     eax, eax
        rep     stosd
        mov     esi, OFFSET ldtimg + B
1:      lodsd
        cmp     eax, -1
        je      2f
        mov     edx, eax
        lodsd
        mov     [0x%x + edx], eax
        lodsd
        mov     [0x%x + 4 + edx], eax
        jmp     1b
2:      mov     dword ptr [0x%x + 4], 0x6F00       # TSS ESP0 / SS0
        mov     dword ptr [0x%x + 8], 0x10
        mov     word ptr [0x%x + 0x66], 0x100
        mov     ax, 0x20
        ltr     ax
        mov     ax, 0x28
        lldt    ax
        # IDT: every vector -> unexp; 14 #PF, 20h IRQ 0, 21h-2Fh spurious, 41h (DPL 3) the end
        xor     ecx, ecx
1:      mov     eax, OFFSET unexp + B
        mov     ebx, 0x8E00
        cmp     ecx, 14
        jne     2f
        mov     eax, OFFSET pfh + B
2:      cmp     ecx, 11
        jb      2f
        cmp     ecx, 12
        ja      2f
        mov     eax, OFFSET nph + B             # (11 #NP, 12 #SS: a segment not present)
2:      cmp     ecx, 0x20
        jne     2f
        mov     eax, OFFSET irq0 + B
2:      cmp     ecx, 0x21
        jb      2f
        cmp     ecx, 0x30
        jae     2f
        mov     eax, OFFSET spur + B
2:      cmp     ecx, 0x41
        jne     2f
        mov     eax, OFFSET fin + B
        mov     ebx, 0xEE00
2:      cmp     ecx, 0x42
        jne     2f
        mov     eax, OFFSET i42 + B
        mov     ebx, 0xEE00
2:      mov     edx, eax
        and     eax, 0xFFFF
        or      eax, 0x00080000
        mov     [0x%x + ecx * 8], eax
        and     edx, 0xFFFF0000
        or      edx, ebx
        mov     [0x%x + 4 + ecx * 8], edx
        inc     ecx
        cmp     ecx, 256
        jb      1b
        lidt    [B + idtr]
        # DGROUPs: a pattern, then the far pointer tables
        mov     edi, 0x%x
        mov     ecx, 0x%x
        mov     eax, 0x%x
3:      stosd
        imul    eax, eax, 1103515245
        add     eax, 12345
        dec     ecx
        jnz     3b
        mov     ebx, OFFSET dgtab + B
4:      mov     edi, [ebx]
        cmp     edi, -1
        je      5f
        add     edi, 0x%x
        mov     esi, OFFSET fptab + B
        mov     ecx, (fptab_end - fptab) / 4
        rep     movsd
        mov     edi, [ebx]
        add     edi, 0x%x
        mov     esi, OFFSET lptab + B
        mov     ecx, (lptab_end - lptab) / 4
        rep     movsd
        add     ebx, 4
        jmp     4b
5:      # paging: PD, PT identity 0-4 MB (P W U)
        mov     edi, 0x%x
        mov     ecx, 2048
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x%x], 0x%x
        mov     edi, 0x%x
        mov     eax, 7
        mov     ecx, 1024
3:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     3b
        mov     eax, 0x%x
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     4f
4:      mov     dword ptr [0x3000], 0x%x          # the IRQ handler's random state
        mov     dword ptr [0x3004], 0
        mov     dword ptr [0x3008], 0
        call    irqon                           # (RTL only: the PIT's IRQ 0)
        xor     eax, eax
        xor     ebx, ebx
        xor     ecx, ecx
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        xor     ebp, ebp''' % (
            TSS & 0xFFFF, ((TSS >> 16) & 0xFF) | 0x8900 | (TSS & 0xFF000000),
            LDT & 0xFFFF, ((LDT >> 16) & 0xFF) | 0x8200 | (LDT & 0xFF000000),
            GDT, IDT, GDT, LDT, LDT, LDT, TSS, TSS, TSS, IDT, IDT,
            DGBASE, (s.dgb[-1] + 0x4000 - DGBASE) // 4, R.randrange(1, 1 << 31), FPTAB, LPTAB,
            PD, PD, PT | 7, PT, PD, R.randrange(1, 1 << 31)))
        if cpl == 3:
            o('''        push    0x%x                            # to ring 3: SS, ESP, EFLAGS (IF), CS, EIP
        push    0x%x
        push    0x0202
        push    0x%x
        push    OFFSET drv - s0
        iretd''' % (s.ssel[0], sp0, s.csel[0]))
        else:
            o('''        mov     ax, 0x%x
        mov     ss, ax
        mov     esp, 0x%x
        sti
        .byte   0xEA
        .long   drv - s0
        .word   0x%x''' % (s.ssel[0], (s.hi << 16) | sp0, s.csel[0]))
        o('''        # the end: INT 41h (ring 3 or 0) -> fin
fin:    mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 2
dgtab:''')
        for b in s.dgb: o('        .long   0x%x' % b)
        o('        .long   -1')
        o('fptab:')
        for g in s.fns:
            o('        .word   %s - s%d, 0x%x' % (g.name, g.seg, s.csel[g.seg]))
        o('fptab_end:')
        o('lptab:')
        for j in range(NDG * 2):
            o('        .word   0x%x, 0x%x' % (DATA0 + 2 * R.randrange(0x700), R.choice(s.dsel)))
        o('lptab_end:')
        o('ldtimg:')
        for i, (lo, hi) in sorted(ldt.items()):
            o('        .long   0x%x, 0x%08x, 0x%08x' % (i * 8, lo, hi))
        o('        .long   -1')
        # ---- the 16-bit code segments
        o('        .code16')
        byseg = [[] for _ in range(4)]
        for g in s.fns: byseg[g.seg].append(g)
        for k in range(4):
            o('        .org    0x%x' % SEGS[k])
            o('s%d:' % k)
            if k == 0:
                o('drv:    mov     ax, 0x%x' % s.dsel[0])
                o('        mov     ds, ax')
                o('        mov     es, ax')
                o('        mov     word ptr ds:[0x3F0], %d' % s.loops)
                o('drvl:')
                out.extend(drv)
                o('        mov     ax, 0x%x' % s.dsel[0])
                o('        mov     ds, ax')
                o('        dec     word ptr ds:[0x3F0]')
                o('        jz      1f')
                o('        jmp     drvl')
                o('1:      int     0x41')
            o('kp4_%d:  retf    4                      # (GDI 30F0: a far helper taking the pushed pointer)' % k)
            o('chk%d:  test    bl, %d                   # (GDI 5E69: the handle check)' % (k, 1 if s.perr else 3))
            o('        jz      1f')
            o('        ret')
            o('1:      mov     ax, cx')
            o('        test    bl, 4                   # (an error code with bit 15 set: KERNEL logs it and returns)')
            o('        mov     bx, 0x6062')
            o('        jz      2f')
            o('        mov     bh, 0x80')
            o('2:      pop     dx                      # (GDI 60CD: the near return made far, to KERNEL)')
            o('        push    cs')
            o('        push    dx')
            o('        .byte   0xEA')
            o('        .word   kerr - s3, 0x%x' % s.csel[3])
            if k == 3:
                # KRNL386.EXE 0001:9D1B (ordinal 327, HandleParamError), byte for byte
                o('kerr:   push    bp')
                o('        mov     bp, sp')
                o('        push    bx')
                o('        push    bx')
                o('        push    word ptr [bp+4]')
                o('        push    word ptr [bp+2]')
                o('        push    cx')
                o('        push    ax')
                o('        .byte   0x9A')
                o('        .word   klog - s2, 0x%x' % s.csel[2])
                o('        pop     bx')
                o('        pop     bp')
                o('        test    bh, 0x80')
                o('        jnz     1f')
                o('        pop     bx')
                o('        pop     ax')
                o('        sub     bp, 2')
                o('        mov     sp, bp')
                o('        pop     bx')
                o('        pop     bp')
                o('        and     bp, 0xFFFE')
                o('        push    ax')
                o('        push    bx')
                o('        xor     eax, eax')
                o('        cwd')
                o('        xor     cx, cx')
                o('        mov     es, ax')
                o('1:      retf')
            if k == 2:
                # KRNL386.EXE 0003:30F5 (the parameter error's log call), byte for byte
                o('klog:   push    bp')
                o('        mov     bp, sp')
                o('        push    ds')
                o('        push    es')
                o('        push    fs')
                o('        push    gs')
                o('        pushad')
                o('        push    dword ptr [bp+6]')
                o('        push    dword ptr [bp+10]')
                o('        push    word ptr [bp+14]')
                o('        .byte   0x9A')
                o('        .word   klog2 - s1, 0x%x' % s.csel[1])
                o('        popad')
                o('        pop     gs')
                o('        pop     fs')
                o('        pop     es')
                o('        pop     ds')
                o('        leave')
                o('        retf    10')
            if k == 1:
                # KRNL386.EXE 0001:9A9F / 9AFD / 9ABA (the debug-output path, its flags clear)
                o('klog2:  mov     bx, sp')
                o('        add     bx, 4')
                o('        push    ss')
                o('        pop     es')
                o('        mov     ax, 0x67')
                o('        call    klog3')
                o('        retf    10')
                o('klog3:  push    ds')
                o('        mov     ds, word ptr cs:[kdgw - s1]')
                o('        test    byte ptr cs:[kflg - s1], 8')
                o('        je      1f')
                o('        pop     ds')
                o('        int     0x41')
                o('        push    ds')
                o('        mov     ds, word ptr cs:[kdgw - s1]')
                o('1:      push    ax')
                o('        call    klog4')
                o('        or      ax, ax')
                o('        pop     ax')
                o('        je      2f')
                o('        test    byte ptr cs:[kflg - s1], 0x80')
                o('2:      pop     ds')
                o('        ret')
                o('klog4:  push    es')
                o('        mov     es, word ptr cs:[kdgw - s1]')
                o('        mov     ax, word ptr es:[0x3F0]')
                o('        or      ax, ax')
                o('        je      1f')
                o('        cmp     ax, word ptr es:[0x3F0]')
                o('        je      1f')
                o('        xor     ax, ax')
                o('1:      pop     es')
                o('        ret')
                o('kdgw:   .word   0x%x' % s.dsel[0])
                o('kflg:   .byte   0')
            fl = byseg[k][:]
            R.shuffle(fl)
            stubs = [(key, lb) for key, lb in s.stubs.items() if key[0] == k]
            for g in fl:
                o('%s:' % g.name)
                out.extend(g.body)
                # a stub now and then between functions (GDI: `retf n` right after a function's own `retf n`)
                if stubs and R.random() < 0.5:
                    key, lb = stubs.pop()
                    o('%s:' % lb)
                    o('        retf    %d' % (2 * key[1]) if key[1] else '        retf')
            for key, lb in stubs:
                o('%s:' % lb)
                if R.random() < 0.3: o('        nop')
                o('        retf    %d' % (2 * key[1]) if key[1] else '        retf')
            o('s%d_end:' % k)
        o('        .code32')
        IRQON = '''        # irqon: the 8259s and the PIT's counter 0 (mode 2) - only on the RTL (QEMU: CD / NW set in CR0, no IRQ)
irqon:  pushfd
        push    eax
        mov     eax, cr0
        test    eax, 0x60000000
        jnz     1f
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
        # LDT indices the IRQ handler may clear the accessed bit of
        sels = s.csel + s.dsel + s.ssel
        o('''        .org    0xE000
        # ---- handlers (skipped in the comparison): they leave the program's state as it was ----
%s        # #PF: map the page in (P), INVLPG it, run the instruction again
nph:    push    ebp                             # #NP / #SS: the selector (error code) present again
        push    eax
        push    ds
        movzx   ebp, sp
        mov     ax, 0x10
        mov     ds, ax
        movzx   eax, word ptr [ebp + 12]
        and     eax, 0xFFF8
        or      byte ptr [0x%x + 5 + eax], 0x80
        pop     ds
        pop     eax
        pop     ebp
        add     esp, 4
        iretd
pfh:    push    eax
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        mov     eax, cr2
        shr     eax, 12
        or      dword ptr [0x%x + eax * 4], 1
        mov     eax, cr2
        invlpg  [eax]
        pop     ds
        pop     eax
        add     esp, 4
        iretd
        .p2align 2
seltab: .long   %s
        # IRQ 0: nothing / stack pages not present or A / D clear / a code page not present / an LDT accessed bit
        # cleared / CR3 reload
irq0:   push    eax
        push    ecx
        push    edx
        push    ebx
        push    ebp
        push    ds
        movzx   ebp, sp                         # (SS: the ring-0 stack, or the 16-bit stack at ring 0)
        mov     ax, 0x10
        mov     ds, ax
        inc     dword ptr [0x3004]
        mov     eax, [0x3000]
        imul    eax, eax, 1103515245
        add     eax, 12345
        mov     [0x3000], eax
        mov     ecx, eax
        shr     ecx, 16
        and     ecx, 15
        # the interrupted stack's linear address -> EBX (ring 3: the frame's SS:ESP; ring 0: SS:SP below this frame)
        movzx   edx, word ptr [ebp + 40]        # (ring 3: SS)
        mov     ebx, [ebp + 36]                 # (ring 3: ESP)
        test    byte ptr [ebp + 28], 3
        jnz     1f
        mov     dx, ss
        movzx   edx, dx
        lea     ebx, [ebp + 36]
1:      movzx   ebx, bx
        test    dl, 4
        jz      8f                              # (a GDT selector: not the 16-bit stack)
        and     edx, 0xFFF8
        push    eax
        mov     eax, [0x%x + edx + 2]
        and     eax, 0xFFFFFF
        add     ebx, eax
        mov     al, [0x%x + edx + 7]
        shl     eax, 24
        and     eax, 0xFF000000
        add     ebx, eax
        pop     eax
        cmp     ecx, 1
        jne     2f
        # (ring 3 only) the stack's page - or the one below / above it - not present
        test    byte ptr [ebp + 28], 3
        jz      9f
        mov     edx, eax
        shr     edx, 24
        and     edx, 3
        lea     ebx, [ebx + edx * 4 - 6]
        shr     ebx, 12
        and     dword ptr [0x%x + ebx * 4], ~1
        shl     ebx, 12
        invlpg  [ebx]
        jmp     9f
2:      cmp     ecx, 2
        jne     8f
        # the stack's pages lose A / D (the next store walks to set D)
        shr     ebx, 12
        and     dword ptr [0x%x + ebx * 4], ~0x60
        and     dword ptr [0x%x - 4 + ebx * 4], ~0x60
        shl     ebx, 12
        invlpg  [ebx]
        invlpg  [ebx - 0x1000]
        jmp     9f
8:      cmp     ecx, 3
        jne     2f
        # a 16-bit code page not present (F1000h-FCFFFh)
        mov     edx, eax
        shr     edx, 20
        and     edx, 15
        cmp     edx, 12
        jae     9f
        and     dword ptr [0x%x + 0xF1 * 4 + edx * 4], ~1
        shl     edx, 12
        invlpg  [0xF1000 + edx]
        jmp     9f
2:      cmp     ecx, 4
        jne     2f
        mov     edx, cr3
        mov     cr3, edx
        jmp     9f
2:      cmp     ecx, 5
        jb      9f
        mov     edx, eax
        shr     edx, 20
        and     edx, 15
        cmp     edx, %d
        jae     9f
        mov     edx, [seltab + B + edx * 4]
        cmp     ecx, 8
        jae     3f
        # an LDT descriptor's accessed bit cleared (the next load of the selector sets it again)
        and     edx, 0xFFF8
        and     byte ptr [0x%x + 5 + edx], ~1
        jmp     9f
3:      cmp     ecx, 13
        ja      evct
        # an LDT descriptor not present (Win16 discarded segments): the next load of the selector faults (#NP / #SS),
        # nph marks it present and the instruction runs again. Not the interrupted CS or SS (IRET reloads them).
        mov     ecx, edx
        xor     cx, [ebp + 28]
        test    cx, 0xFFF8
        jz      9f
        test    byte ptr [ebp + 28], 3
        jz      4f
        mov     ecx, edx
        xor     cx, [ebp + 40]
        jmp     5f
4:      mov     cx, ss
        xor     cx, dx
5:      test    cx, 0xFFF8
        jz      9f
        and     edx, 0xFFF8
        and     byte ptr [0x%x + 5 + edx], 0x7F
        jmp     9f
        # the stack's cache set evicted: 8 loads 4 KB apart (200000h + the stack's page offset)
evct:   and     ebx, 0xFFF
        add     ebx, 0x200000
        mov     ecx, 8
2:      mov     edx, [ebx]
        add     ebx, 0x1000
        dec     ecx
        jnz     2b
9:      # (ring 3, 1 in 4) a simulated interrupt, as VMM reflects one into Win16 code: a 16-bit IRET frame (IP CS FLAGS)
        # written below the ring-3 SP, the IRETD goes to r3h (ring 3, 32-bit code on the 16-bit stack) which IRETs back
        test    byte ptr [ebp + 28], 3
        jz      7f
        cmp     word ptr [ebp + 28], 0x1B
        je      7f
        test    eax, 0x30000000
        jnz     7f
        movzx   edx, word ptr [ebp + 40]
        and     edx, 0xFFF8
        mov     ecx, [0x%x + edx + 2]
        and     ecx, 0xFFFFFF
        movzx   ebx, byte ptr [0x%x + edx + 7]
        shl     ebx, 24
        add     ecx, ebx
        mov     ebx, [ebp + 36]
        sub     bx, 6
        mov     [ebp + 36], bx
        movzx   ebx, bx
        add     ecx, ebx
        mov     bx, [ebp + 24]
        mov     [ecx], bx
        mov     bx, [ebp + 28]
        mov     [ecx + 2], bx
        mov     bx, [ebp + 32]
        mov     [ecx + 4], bx
        mov     dword ptr [ebp + 24], OFFSET r3h + B
        mov     dword ptr [ebp + 28], 0x1B
7:      mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     ebp
        pop     ebx
        pop     edx
        pop     ecx
        pop     eax
        iretd
r3h:    push    eax                             # (ring 3, the reflected interrupt's handler)
        push    ds
        mov     ax, 0x%x
        mov     ds, ax
        mov     eax, ds:[0x3F8]
        inc     eax
        mov     ds:[0x3F8], eax
        pop     ds
        pop     eax
        .byte   0x66, 0xCF                      # 16-bit IRET
i42:    push    eax                             # INT 42h (DPL 3): a TLB flush, an LDT accessed bit cleared
        push    edx
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        mov     eax, cr3
        mov     cr3, eax
        inc     dword ptr [0x3008]
        mov     eax, [0x3008]
        xor     edx, edx
        push    ecx
        mov     ecx, %d
        div     ecx
        pop     ecx
        mov     edx, [seltab + B + edx * 4]
        and     edx, 0xFFF8
        and     byte ptr [0x%x + 5 + edx], ~1
        pop     ds
        pop     edx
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
        .org    0x10000''' % (IRQON, LDT, PT, ', '.join('0x%x' % x for x in sels), LDT, LDT, PT, PT, PT, PT, len(sels), LDT, LDT, LDT, LDT, s.dsel[0], len(sels), LDT))
        return '\n'.join(out) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out'); ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--rounds', type=int, default=60)
    ap.add_argument('--loops', type=int, default=3)
    ap.add_argument('--fns', type=int, default=44)
    ap.add_argument('--cpl', type=int, choices=(0, 3), default=None, help='default: by the seed (3 in 3 of 4)')
    ap.add_argument('--perr', action='store_true', help='more GDI functions; half their checks take the error path')
    a = ap.parse_args()
    cpl = a.cpl if a.cpl is not None else (0 if a.seed % 4 == 1 else 3)
    open(a.out, 'w').write(Gen(a.seed, a.rounds, a.loops, cpl, a.fns, a.perr).emit())


if __name__ == '__main__':
    main()
