#!/usr/bin/env python3
"""Lockstep checker: random integer instruction programs (64 KB ROM at F0000).

  gen_rand.py OUT.S --seed N [--count N] [--mode pm32|pm32p|real]

smc: pm32 + self-modifying code: 16 subroutines in RAM at 30000h (mov eax, imm32 / add ebx,
imm32 / ret) are rewritten (immediates, sometimes single bytes) and called again, after a
jump as the 486 requires: checks the dcache -> icache invalidation path.

v86: random real-mode code in virtual-8086 mode under a ring-0 monitor (no paging): a TSS
with an I/O bitmap allowing every port but some of 81h-8Fh (OUTs there test the bitmap check), IOPL 0 - CLI STI PUSHF POPF INT n IRET fault to the
monitor (#GP(0): EAX = vector, EBP = error code, compared), which skips the instruction
(recovery address in FS:[0], FS = 2500h) and IRETDs back into V86 mode.

pm16: the real-mode program run in 16-bit protected mode at CPL 0 (Win16 code's machinery): GDT entries whose
selectors equal the real-mode segment values (1000h -> base 10000h, F000h -> a 16-bit code segment at F0000h, SS =
18h: a 16-bit stack at 0), 16-bit interrupt gates for INT 60h / 61h - every segment load, far transfer and
interrupt goes through descriptors, 16-bit code and stack.

ring3: sys's exceptions and INT n, run at CPL 3: a TSS (ESP0 / SS0), user code / data
segments, user-accessible pages, DPL 3 gates; every fault / INT goes to ring 0 with a stack
switch and returns by IRET to the outer level (IOPL 3 so the program's OUTs still work;
CR3 reloads / INVLPG through a ring-0 service, int 81h).

sys: pm32p + exceptions and segments: a GDT in RAM (limited, read-only, expand-down,
not-present, DPL3 data segments), a stub per vector (EAX = vector, EBP = error code, both
compared; return to the recovery address the program stored before the risky instruction),
#DE, #BR, INTO, INT3, INT n, #UD (incl. LOCK on a register), selector loads into
DS/ES/FS/GS/SS (good and bad), accesses through limited / read-only / expand-down segments,
LAR/LSL/VERR/VERW, LDS/LES/LFS/LGS, push/pop of segment registers, far CALL/JMP/RET.

task: sys + hardware task switches and LDTs. Three 32-bit TSSs (A at 26000h: the program; B at 26100h; C at
26200h) and two LDTs (A's at 26400h: flat / offset / read-only / not-present / DPL 3 data and a flat code segment;
B's at 26480h: data at 10800h and flat). A calls B (CALL to its TSS, through a GDT task gate, INT 90h through an
IDT task gate) and B returns by IRET (NT); A JMPs to C (own page directory: CR3 loaded) and C JMPs back. B and C
write through their LDT segments into the data area (B: its STR / SLDT / NT bit too). A loads LDT selectors (good
and bad), runs LAR / LSL / VERR / VERW on LDT / system selectors, LLDT (good, null, bad), far CALLs into the LDT
code segment (switching tasks from there: CS = an LDT selector in the saved state), CALL to its own busy TSS and
JMP to an LDT descriptor (#GP). The checksums cover the TSSs, the LDTs and the GDT (busy bits) too.

pm32p: 32-bit PM with paging (CR0.WP=1). Linear 400000h-40FFFFh = 16 pages mapped onto the
4 data pages (10000h-13FFFh) with random not-present / read-only entries; the #PF handler
puts CR2 and the error code in registers (compared), fixes the entry, flushes (INVLPG or a
CR3 reload) and restarts the instruction. The generator re-randomizes entries now and then;
the checksums cover the data pages and the page tables (accessed / dirty bits).

The ROM enters 32-bit flat protected mode (or stays in real mode), fills a 4 KB data area
with pseudo-random dwords, loads random registers and runs COUNT random instructions.
Every 200 instructions a checksum of the data area is folded into EAX (memory differences
show up in the register trace). Instructions with undefined flags never have those flags
consumed: before any flag reader the generator emits a `cmp` that defines all six
(the checker masks undefined flags per instruction: compare.py undef_flags).
Results the 486 leaves undefined are avoided (BSF/BSR of 0, shift counts >= the operand
width for 8/16-bit operands, #DE in DIV/IDIV)."""
import argparse, random

R32 = ['eax', 'ebx', 'ecx', 'edx', 'esi', 'edi', 'ebp']
R16 = ['ax', 'bx', 'cx', 'dx', 'si', 'di', 'bp']
R8 = ['al', 'bl', 'cl', 'dl', 'ah', 'bh', 'ch', 'dh']
W = {32: R32, 16: R16, 8: R8}
SZ = {32: 'dword', 16: 'word', 8: 'byte'}
CC = ['o', 'no', 'b', 'ae', 'e', 'ne', 'be', 'a', 's', 'ns', 'p', 'np', 'l', 'ge', 'le', 'g']
DATA = 0x10000          # pm32: linear; real: segment 0x1000, offset 0
LIN = 0x400000          # pm32p: the paged test window (16 pages, page table PT1)
PD, PT0, PT1, IDT = 0x20000, 0x21000, 0x22000, 0x23000
GDT, RECOVER = 0x24000, 0x25000
CODE = 0x30000          # smc: 16 subroutines of 16 bytes
# sys-mode GDT: selector -> descriptor
GDT_SYS = [0, 0x00CF9B000000FFFF, 0x00CF93000000FFFF,
           0x0040930100000FFF,   # 0x18: data, base 10000h, limit FFFh (byte granular)
           0x00CF13000000FFFF,   # 0x20: data, not present
           0x00CFF3000000FFFF,   # 0x28: data, DPL 3
           0x0040910100000FFF,   # 0x30: read-only data, base 10000h, limit FFFh
           0x00409701000007FF,   # 0x38: expand-down data, base 10000h, limit 7FFh (valid 800h-FFFFh)
           0x00CF9B000000FFFF]   # 0x40: a second flat code segment
TSS = 0x26000
GDT_R3 = [0x00CFFB000000FFFF,   # 0x48: user code, DPL 3 (accessed: QEMU does not set it on IRET)
          0x00CFF3000000FFFF,   # 0x50: user data, DPL 3
          0x0000890000000067 | ((TSS & 0xFFFFFF) << 16) | ((TSS >> 24) << 56),   # 0x58: 32-bit TSS, limit 67h
          0x0000EC0200080000,   # 0x60: call gate, 32-bit, DPL 3, 2 parameters -> 0x08:gate60 (ring 0; offset set at run time)
          0x0000EC00004B0000]   # 0x68: call gate, 32-bit, DPL 3 -> 0x4B:gate68 (ring 3, same level)
# task mode: GDT entries from 48h, TSSs, LDTs, C's page directory
TSSA, TSSB, TSSC, LDTA, LDTB, PD2 = 0x26000, 0x26100, 0x26200, 0x26400, 0x26480, 0x27000
def dsys(base, limit, typ): return limit | ((base & 0xFFFFFF) << 16) | (typ << 40) | ((base >> 24) << 56)
GDT_TASK = [dsys(LDTA, 0x2F, 0x82),     # 0x48: A's LDT (6 entries)
            dsys(LDTB, 0x0F, 0x82),     # 0x50: B's LDT (2 entries)
            dsys(TSSA, 0x67, 0x89),     # 0x58: TSS A (the program; busy after LTR)
            dsys(TSSB, 0x67, 0x89),     # 0x60: TSS B (CALL / task gates, IRET back)
            dsys(TSSC, 0x67, 0x89),     # 0x68: TSS C (JMP there and back)
            (0x60 << 16) | (0x85 << 40)]  # 0x70: task gate -> TSS B
LDT_A = [0x00CF93000000FFFF,            # 0x04: flat data
         0x0040930100000FFF,            # 0x0C: data, base 10000h, limit FFFh
         0x0040910100000FFF,            # 0x14: read-only data, base 10000h
         0x00CF13000000FFFF,            # 0x1C: not present
         0x00CFF3000000FFFF,            # 0x24: data, DPL 3
         0x00CF9B000000FFFF]            # 0x2C: flat code
LDT_B = [0x0040930108000FFF,            # 0x04: data, base 10800h, limit FFFh
         0x00CF93000000FFFF]            # 0x0C: flat data
SEL_GOOD = [0x10, 0x18, 0x28 | 0, 0x30, 0x38, 0x08, 0x00]
SEL_BAD = [0x20, 0x48, 0x50, 0x13, 0x2b, 0x40 | 4, 0x44]   # not present, beyond limit, RPL>DPL, LDT (no LDT), ...

class Gen:
    def __init__(self, rnd, mode):
        self.r = rnd; self.mode = mode; self.out = []; self.dirty = False; self.lbl = 0
        self.p5 = False     # (--p5) the CPU586 personality's instructions too (p5op)
    def e(self, s): self.out.append('        ' + s)
    def reg(self, w, avoid=()):
        return self.r.choice([x for x in W[w] if x not in avoid])
    def imm(self, w):
        return self.r.choice([0, 1, 0x7f, 0x80, 0xff, (1 << w) - 1, 1 << (w - 1), self.r.getrandbits(w)])
    def clean(self):
        """define all six flags if an earlier instruction left some undefined"""
        if self.dirty:
            self.e('cmp     eax, ebx'); self.dirty = False
    def mem(self, w, avoid=(), rmw=False, q8=False):
        """a memory operand inside the data area; sets up its address registers first"""
        if self.mode == 'real':
            # every 16-bit form: [bx+si] [bx+di] [bp+si] [bp+di] [si] [di] [bp] [bx] [disp16], disp 0 / 8 / 16 bits;
            # the registers are random so the sum often wraps at 64 KB, the result lands in the data area
            r = self.r; t = r.randrange(0, 0xf00) & ~(r.choice([0, 1]))
            form = r.choice([('bx', 'si'), ('bx', 'di'), ('bp', 'si'), ('bp', 'di'), ('si',), ('di',), ('bp',), ('bx',), ()])
            sg = r.choice(['ds', 'ds', 'es', 'es', 'none'])                       # (ES = DS = 1000h; none = the default segment)
            if sg == 'none' and form and form[0] == 'bp': sg = 'es'               # ([bp...] would default to SS)
            pf = '' if sg == 'none' else sg + ':'
            if not form: return '%s ptr %s[%d]' % (SZ[w], pf or 'ds:', t)
            disp = r.choice([0, r.randrange(-128, 128), r.randrange(-32768, 32768)])
            if form == ('bp',) and disp == 0: disp = 2                         # ([bp] alone has no encoding)
            if len(form) == 2:
                v1 = r.getrandbits(16); self.e('mov     %s, %d' % (form[0], v1))
                self.e('mov     %s, %d' % (form[1], (t - disp - v1) & 0xffff))
            else: self.e('mov     %s, %d' % (form[0], (t - disp) & 0xffff))
            return '%s ptr %s[%s%+d]' % (SZ[w], pf, '+'.join(form), disp)
        base = self.r.choice([x for x in ['ebx', 'esi', 'edi', 'ebp', 'eax', 'ecx', 'edx'] if x not in avoid])
        off = DATA + self.r.randrange(0, 0xe00)
        if self.mode in ('pm32p', 'sys', 'ring3', 'task'):
            pg = self.r.randrange(0, 15)
            o = self.r.choice([self.r.randrange(0, 0xf80), self.r.randrange(0xfe0, 0x1000)])   # page-crossing too
            if rmw: o = min(o, 0xff8 if q8 else 0xffc)   # (RMW across a page: our core and QEMU fault on different pages, CPU_DIFFERENCES P1)
            self.e('mov     %s, %d' % (base, LIN + pg * 0x1000 + o))
            return '%s ptr [%s]' % (SZ[w], base)
        if self.r.random() < 0.4:
            idx = self.r.choice([x for x in ['esi', 'edi', 'ecx', 'edx'] if x != base and x not in avoid])
            sc = self.r.choice([1, 2, 4, 8])
            self.e('mov     %s, %d' % (base, off)); self.e('mov     %s, %d' % (idx, self.r.randrange(0, 0x20)))
            return '%s ptr [%s+%s*%d+%d]' % (SZ[w], base, idx, sc, self.r.randrange(0, 0x80))
        self.e('mov     %s, %d' % (base, off))
        return '%s ptr [%s+%d]' % (SZ[w], base, self.r.randrange(-0x40, 0x80))

    def p5op(self):
        """(--p5, CPU586) CMPXCHG8B m64, RDTSC, MOV CR4, RDMSR / WRMSR 10h; at CPL 3 (ring3, V86) RDMSR's #GP"""
        r = self.r
        cpl3 = self.mode == 'ring3' or getattr(self, 'v86', False)
        k = r.randrange(5)
        if k <= 1:                                  # CMPXCHG8B: EDX:EAX from the operand half the time (equal)
            m = self.mem(32, avoid=('eax', 'edx'), rmw=True, q8=True)
            hi = m[:-1] + '+4]'
            if r.random() < 0.5:
                self.e('mov     eax, %s' % m); self.e('mov     edx, %s' % hi)
                if r.random() < 0.3: self.e('xor     %s, %d' % (r.choice(['eax', 'edx']), 1 << r.randrange(32)))
            pf = r.choice(['', '', 'lock '])       # (no 66: ignored by a Pentium and our core, #UD in QEMU - p5_cx8s.S)
            self.e('%scmpxchg8b %s' % (pf, m.replace('dword ptr', 'qword ptr')))
        elif k == 2:                                # RDTSC: no other effect (EAX / EDX overwritten at once: tsc-value)
            self.e('rdtsc')
            self.e('mov     eax, %d' % r.getrandbits(32)); self.e('mov     edx, %d' % r.getrandbits(32))
        elif cpl3:                                  # RDMSR at CPL 3: #GP(0)
            if getattr(self, 'v86', False):
                self.lbl += 1; n = self.lbl % 1000
                self.e('mov     dword ptr fs:[0], OFFSET 5%03df' % n)
                self.e('mov     ecx, 0x10'); self.e('rdmsr'); self.out.append('5%03d:' % n)
            else:
                end = self.recover(); self.e('mov     ecx, 0x10'); self.e('rdmsr'); self.out.append(end)
            self.dirty = True
        elif k == 3:                                # MOV CR4 (0 / TSD) and back
            self.e('mov     eax, %d' % r.choice([0, 4])); self.e('mov     cr4, eax')
            self.e('mov     %s, cr4' % r.choice(['eax', 'ebx', 'esi']))
        else:                                       # RDMSR / WRMSR 10h (CPL 0)
            self.e('mov     ecx, 0x10')
            if r.random() < 0.5:
                self.e('rdmsr'); self.e('mov     eax, %d' % r.getrandbits(32)); self.e('mov     edx, %d' % r.getrandbits(32))
            else:
                self.e('mov     eax, %d' % r.getrandbits(32)); self.e('mov     edx, %d' % r.getrandbits(32)); self.e('wrmsr')

    def one(self):
        if self.p5 and self.r.random() < 0.03: return self.p5op()
        r = self.r; w = r.choice([32, 32, 16, 8])
        k = r.randrange(26)
        if k < 6:                                   # ALU, all forms
            op = r.choice(['add', 'or', 'adc', 'sbb', 'and', 'sub', 'xor', 'cmp'])
            if op in ('adc', 'sbb'): self.clean()
            f = r.randrange(4)
            if f == 0: self.e('%-7s %s, %s' % (op, self.reg(w), self.reg(w)))
            elif f == 1: self.e('%-7s %s, %d' % (op, self.reg(w), self.imm(w)))
            elif f == 2:
                m = self.mem(w); self.e('%-7s %s, %s' % (op, self.reg(w), m))
            else:
                m = self.mem(w, rmw=op != 'cmp'); self.e('%-7s %s, %s' % (op, m, self.reg(w)))
            if op in ('and', 'or', 'xor'): self.dirty = True          # AF undefined
        elif k == 6:
            op = r.choice(['inc', 'dec', 'neg', 'not'])
            self.e('%-7s %s' % (op, self.reg(w) if r.random() < 0.6 else self.mem(w, rmw=True)))
        elif k == 7:
            self.e('test    %s, %s' % (self.reg(w), self.reg(w))); self.dirty = True
        elif k == 8:                                # shifts / rotates
            op = r.choice(['rol', 'ror', 'rcl', 'rcr', 'shl', 'shr', 'sar'])
            if op in ('rcl', 'rcr'): self.clean()
            lim = 32 if w == 32 else w              # (8/16-bit: counts < width only)
            f = r.randrange(3)
            dst = self.reg(w, avoid=('cl', 'cx', 'ecx')) if f == 2 else self.reg(w)
            if f == 0: self.e('%-7s %s, 1' % (op, dst))
            elif f == 1: self.e('%-7s %s, %d' % (op, dst, r.randrange(0, lim)))
            else:
                self.e('mov     cl, %d' % r.randrange(0, lim)); self.e('%-7s %s, cl' % (op, dst))
            self.dirty = True
        elif k == 9:                                # mul / imul
            w2 = r.choice([32, 16, 8])
            f = r.randrange(3)
            if f == 0: self.e('%-7s %s' % (r.choice(['mul', 'imul']), self.reg(w2)))
            elif f == 1 and w2 != 8: self.e('imul    %s, %s' % (self.reg(w2), self.reg(w2)))
            elif w2 != 8: self.e('imul    %s, %s, %d' % (self.reg(w2), self.reg(w2), self.imm(16) - 0x8000))
            else: self.e('mul     %s' % self.reg(8))
            self.dirty = True
        elif k == 10:                               # div / idiv without #DE
            w2 = r.choice([32, 16])
            a, d = ('eax', 'edx') if w2 == 32 else ('ax', 'dx')
            src = self.reg(w2, avoid=(a, d, 'eax', 'edx', 'ax', 'dx'))
            self.e('mov     %s, %d' % (src, r.randrange(1, 1 << (w2 - 1))))
            if r.random() < 0.5: self.e('xor     %s, %s' % (d, d)); self.e('div     %s' % src)
            else: self.e('%s' % ('cdq' if w2 == 32 else 'cwd')); self.e('idiv    %s' % src)
            self.dirty = True
        elif k == 11:                               # movzx / movsx / mov
            if w != 8 and r.random() < 0.6:
                src = self.reg(8) if r.random() < 0.5 else self.mem(8)
                self.e('%-7s %s, %s' % (r.choice(['movzx', 'movsx']), self.reg(w), src))
            else:
                self.e('mov     %s, %s' % (self.reg(w), self.mem(w)) if r.random() < 0.5 else 'mov     %s, %d' % (self.reg(w), self.imm(w)))
        elif k == 12:                               # store
            m = self.mem(w); self.e('mov     %s, %s' % (m, self.reg(w)))
        elif k == 13:                               # lea
            if self.mode != 'real':
                self.e('lea     %s, [%s+%s*%d+%d]' % (self.reg(32), self.reg(32), self.reg(32, avoid=('esp',)), r.choice([1, 2, 4, 8]), r.randrange(-1000, 1000)))
        elif k == 14:                               # bit ops
            op = r.choice(['bt', 'bts', 'btr', 'btc'])
            w2 = r.choice([32, 16])
            f = r.randrange(4)
            if f == 0: self.e('%-7s %s, %d' % (op, self.reg(w2), r.randrange(0, w2)))
            elif f == 1: self.e('%-7s %s, %s' % (op, self.reg(w2), self.reg(w2)))
            elif f == 2:                                # memory, immediate bit number
                self.e('%-7s %s, %d' % (op, self.mem(w2, rmw=op != 'bt'), r.randrange(0, 256)))
            else:                                       # memory, register bit offset: moves the operand (+0..127 bytes)
                o = r.choice(['ecx', 'edx'])
                self.e('mov     %s, %d' % (o, r.randrange(0, 1024)))
                m = self.mem(w2, avoid=('ecx', 'edx'), rmw=op != 'bt')
                self.e('%-7s %s, %s' % (op, m, o if w2 == 32 else o[1:]))
            self.dirty = True
        elif k == 15:                               # bsf / bsr with a nonzero source
            w2 = r.choice([32, 16]); src = self.reg(w2)
            self.e('or      %s, %d' % (src, 1 << r.randrange(0, w2)))
            self.e('%-7s %s, %s' % (r.choice(['bsf', 'bsr']), self.reg(w2), src)); self.dirty = True
        elif k == 16:                               # xchg / xadd / cmpxchg / bswap
            f = r.randrange(4)
            if f == 0: self.e('xchg    %s, %s' % (self.reg(w), self.reg(w) if r.random() < 0.5 else self.mem(w, rmw=True)))
            elif f == 1: self.e('xadd    %s, %s' % (self.reg(w) if r.random() < 0.5 else self.mem(w, rmw=True), self.reg(w)))
            elif f == 2: self.e('cmpxchg %s, %s' % (self.reg(w) if r.random() < 0.5 else self.mem(w, rmw=True), self.reg(w)))
            else: self.e('bswap   %s' % self.reg(32))
        elif k == 17:                               # flag readers
            self.clean()
            f = r.randrange(5)
            if f == 0: self.e('set%-4s %s' % (r.choice(CC), self.reg(8)))
            elif f == 1: self.e('lahf')
            elif f == 2 and getattr(self, 'v86', False): self.e('lahf')          # (pushf traps in V86)
            elif f == 2: self.e('pushf'); self.e('pop     %s' % self.reg(32 if self.mode != 'real' else 16))
            elif f == 3:
                self.lbl += 1
                self.e('j%-6s 7%03df' % (r.choice(CC), self.lbl % 1000))
                for _ in range(r.randrange(1, 4)): self.e('inc     %s' % self.reg(32))
                self.out.append('7%03d:' % (self.lbl % 1000))
            else: self.e(r.choice(['clc', 'stc', 'cmc']))
        elif k == 18:                               # sahf / popf (flags from data)
            if r.random() < 0.5 or getattr(self, 'v86', False):
                self.e('sahf')                      # (not OF: an undefined OF stays undefined)
                return
            else:
                self.e('push    %s' % self.reg(32 if self.mode != 'real' else 16))
                self.e('and     dword ptr [esp], 0x8d5' if self.mode != 'real' else 'and     word ptr ss:[0x6ffe], 0x8d5')
                self.e('popf')
            self.dirty = False
        elif k == 19:                               # BCD
            self.clean()
            op = r.choice(['daa', 'das', 'aaa', 'aas', 'aam', 'aad'])
            self.e(op); self.dirty = True
        elif k == 20:                               # cbw / cwde / cdq / cwd
            self.e(r.choice(['cbw', 'cwde', 'cdq', 'cwd']))
        elif k == 21:                               # push / pop
            n = r.randrange(1, 4)
            regs = [self.reg(32 if self.mode != 'real' else 16) for _ in range(n)]
            for x in regs: self.e('push    %s' % x)
            for x in reversed(regs): self.e('pop     %s' % self.reg(32 if self.mode != 'real' else 16))
        elif k == 22 and self.mode != 'real':       # shld / shrd (32-bit only)
            dst, src = self.reg(32), self.reg(32)
            self.e('%-7s %s, %s, %d' % (r.choice(['shld', 'shrd']), dst, src, r.randrange(0, 32))); self.dirty = True
        elif k == 22 and self.mode == 'real' and r.random() < 0.5:   # far transfers (Wolf3D's compiled scalers: call far [mem])
            f = r.randrange(5 if getattr(self, 'v86', False) else 7); p = r.randrange(0, 0x100) * 4
            if f == 6:                              # IRETD with a 32-bit frame built by hand (INT pushes a 16-bit one)
                self.lbl += 1; n = self.lbl % 1000
                self.e('pushfd'); self.e('push    dword ptr 0xF000'); self.e('push    dword ptr OFFSET 6%03df' % n)
                self.e('mov     ax, %d' % r.getrandbits(16)); self.e('jmp     h_iretd'); self.out.append('6%03d:' % n)
                self.dirty = True
                return
            if f >= 5 and getattr(self, 'pm16', False):    # INT n through a 16-bit interrupt gate (set in the head)
                self.e('mov     ax, %d' % r.getrandbits(16)); self.e('int     0x%x' % r.choice([0x60, 0x61]))
                self.dirty = True
                return
            if f >= 5:                              # INT n -> a handler returning with IRET (IVT entry set here)
                v = r.choice([0x60, 0x61])
                self.e('push    ds'); self.e('xor     ax, ax'); self.e('mov     ds, ax')
                self.e('mov     word ptr ds:[%d], OFFSET h_iret' % (v * 4))
                self.e('mov     word ptr ds:[%d], 0xF000' % (v * 4 + 2)); self.e('pop     ds')
                self.e('mov     ax, %d' % r.getrandbits(16)); self.e('int     0x%x' % v)
                self.dirty = True
                return
            if f == 0:                              # call far m16:16 (FF /3) -> a routine that writes through ES:[DI+disp16]
                self.e('mov     word ptr ds:[%d], OFFSET far_ret' % p); self.e('mov     word ptr ds:[%d], 0xF000' % (p + 2))
                self.e('mov     di, %d' % (r.randrange(0, 0x400) * 2)); self.e('mov     si, %d' % (r.randrange(0, 0x400) * 2))
                self.e('call    dword ptr ds:[%d]' % p)
            elif f == 1:                            # call far ptr16:16 (9A) -> RETF 2 after a pushed word
                self.e('push    %s' % self.reg(16)); self.e('lcall   0xF000, OFFSET far_ret2')
            elif f == 2:                            # jmp far m16:16 (FF /5) and back with jmp far imm
                self.lbl += 1; n = self.lbl % 1000
                self.e('mov     word ptr ds:[%d], OFFSET 8%03df' % (p, n)); self.e('mov     word ptr ds:[%d], 0xF000' % (p + 2))
                self.e('jmp     dword ptr ds:[%d]' % p); self.e('nop'); self.out.append('8%03d:' % n)
            elif f == 3:                            # 32-bit far call / RETFD in real mode
                self.e('.byte   0x66, 0x9A'); self.e('.long   OFFSET far_retd'); self.e('.word   0xF000')   # (ptr16:32)
            else:                                   # a TSR's chain: call far cs:[ptr] (the pointer in the code segment)
                self.e('mov     di, %d' % (r.randrange(0, 0x400) * 2)); self.e('mov     si, %d' % (r.randrange(0, 0x400) * 2))
                self.e('call    dword ptr cs:[far_ptr]')
            self.dirty = True
        elif k == 23 and self.mode == 'real':       # rep string op, 16-bit addressing (DS = ES = 1000h)
            self.e('cld' if r.random() < 0.7 else 'std')
            self.e('mov     si, %d' % (0x400 + r.randrange(0, 0x100) * 2)); self.e('mov     di, %d' % (0x800 + r.randrange(0, 0x100) * 2))
            self.e('mov     cx, %d' % r.randrange(0, 40))
            op = r.choice(['movsb', 'movsw', 'movsd', 'stosb', 'stosw', 'stosd', 'lodsw', 'cmpsb', 'cmpsw', 'scasb', 'scasw'])
            pre = 'repe' if op[:4] in ('cmps', 'scas') and r.random() < 0.6 else ('repne' if op[:4] in ('cmps', 'scas') else ('rep' if op[:4] != 'lods' else ''))
            self.e('%s %s' % (pre, op) if pre else op)
            self.e('cld')
            if op[:4] in ('cmps', 'scas'): self.dirty = True
        elif k == 23 and self.mode == 'pm32':       # rep string op inside the data area
            self.e('cld' if r.random() < 0.7 else 'std')
            self.e('mov     esi, %d' % (DATA + 0x400 + r.randrange(0, 0x100) * 4))
            self.e('mov     edi, %d' % (DATA + 0x800 + r.randrange(0, 0x100) * 4))
            self.e('mov     ecx, %d' % r.randrange(0, 40))
            op = r.choice(['movsb', 'movsw', 'movsd', 'stosb', 'stosd', 'lodsd', 'cmpsb', 'scasd'])
            pre = 'repe' if op in ('cmpsb', 'scasd') and r.random() < 0.7 else ('rep' if op not in ('lodsd', 'cmpsb', 'scasd') else '')
            self.e('%s %s' % (pre, op) if pre else op)
            self.e('cld')

        elif k == 24:                               # PUSHA/POPA, ENTER/LEAVE, POP r/m, SALC, CPUID
            rl = self.mode in ('real',) or getattr(self, 'v86', False)
            sp, bp = ('sp', 'bp') if rl else ('esp', 'ebp')
            f = r.randrange(5)
            if f == 0:
                pu, po = ('pusha', 'popa') if rl else r.choice([('pushad', 'popad'), ('pushaw', 'popaw')])
                self.e(pu)
                for _ in range(r.randrange(1, 4)): self.e('mov     %s, %d' % (self.reg(32), r.getrandbits(32)))
                if not rl and r.random() < 0.5: self.e('mov     word ptr [esp+%d], %d' % (r.randrange(0, 8) * (4 if pu == 'pushad' else 2), r.getrandbits(16)))
                self.e(po)
            elif f == 1:
                self.e('mov     %s, %s' % (bp, sp))
                dn = r.randrange(0, 16) * 2
                self.e('sub     %s, %d' % (sp, dn))
                self.e('%s %d, %d' % ('enter  ' if rl else r.choice(['enter  ', 'enterw ']), r.randrange(0, 64), r.randrange(0, 4)))
                self.e('mov     %s, %d' % (self.reg(32, avoid=('esp', 'ebp')), r.getrandbits(32)))
                self.e('leave' if rl else ('leavew' if 'enterw' in self.out[-2] else 'leave'))
                self.e('add     %s, %d' % (sp, dn))                          # (SP back where the real-mode POPF test expects it)
            elif f == 2:
                ww = 16 if rl else r.choice([32, 16])
                self.e('push    %s' % self.reg(ww))
                self.e('pop     %s' % self.mem(ww))
            elif f == 3: self.clean(); self.e('.byte   0xD6')          # SALC
            else: self.e('pushf' if not getattr(self, 'v86', False) else 'nop'); self.e('popf' if not getattr(self, 'v86', False) else 'nop')   # (CPUID: implementation-defined, not compared)
        elif k == 25 and self.mode in ('pm32', 'pm32p', 'real', 'smc'):   # INS / OUTS (ports 100h: unmapped, 80h: POST)
            rl = self.mode == 'real' or getattr(self, 'v86', False)
            si, di, cx = ('si', 'di', 'cx') if rl else ('esi', 'edi', 'ecx')
            if rl: lo = 0x400
            elif self.mode == 'pm32p': lo = LIN + r.randrange(0, 15) * 0x1000
            else: lo = DATA + 0x400
            self.e('cld' if r.random() < 0.7 else 'std')
            self.e('mov     %s, %d' % (si if r.random() < 0.5 else di, lo + r.randrange(0, 0x100) * 4))
            self.e('mov     %s, %d' % (di if self.out[-1].split()[1].rstrip(',') == si else si, lo + r.randrange(0, 0x100) * 4))
            self.e('mov     %s, %d' % (cx, r.randrange(0, 8)))
            if r.random() < 0.5: self.e('mov     dx, 0x80'); op = r.choice(['outsb', 'outsw', 'outsd'])
            else: self.e('mov     dx, 0x100'); op = r.choice(['insb', 'insw', 'insd'])
            self.e(('rep ' if r.random() < 0.7 else '') + op)
            self.e('cld')

    def smcop(self):
        """rewrite part of a RAM subroutine (or not), jump, call it (smc mode)"""
        r = self.r; slot = r.randrange(16); base = CODE + slot * 16
        f = r.randrange(4)
        if f == 0: self.e('mov     dword ptr ds:[%d], %d' % (base + 1, r.getrandbits(32)))     # mov eax, imm32
        elif f == 1: self.e('mov     dword ptr ds:[%d], %d' % (base + 7, r.getrandbits(32)))   # add ebx, imm32
        elif f == 2: self.e('mov     byte ptr ds:[%d], %d' % (base + r.choice([1, 2, 3, 4, 7, 8, 9, 10]), r.getrandbits(8)))
        self.lbl += 1; n = self.lbl % 1000
        self.e('jmp     1%03df' % n); self.out.append('1%03d:' % n)
        self.e('mov     ecx, %d' % base); self.e('call    ecx')
        self.dirty = True

    def v86op(self):
        """an IOPL-sensitive instruction in V86 mode: #GP to the monitor, skipped"""
        r = self.r; self.lbl += 1; n = self.lbl % 1000
        self.e('mov     dword ptr fs:[0], OFFSET 5%03df' % n)
        if r.random() < 0.4:            # I/O through the TSS bitmap: ports 81h-8Fh, some denied (#GP), byte / word / dword
            w = r.choice(['al', 'ax', 'eax'])      # (all bytes inside 81h-8Fh: 92h is the fast-reset port)
            port = r.randrange(0x81, {'al': 0x90, 'ax': 0x8F, 'eax': 0x8D}[w])
            if r.random() < 0.5: self.e('out     %d, %s' % (port, w))
            else: self.e('mov     dx, %d' % port); self.e('out     dx, %s' % w)
        else:
            self.e(r.choice(['cli', 'sti', 'pushf', 'popf', 'int     %d' % r.randrange(0x20, 0x100), 'iret', 'pushfd', 'popfd']))
        self.out.append('5%03d:' % n)
        self.dirty = True

    def sweep_one(self, it):
        """one opcode form from the sweep: fresh registers, a recovery address, the raw bytes"""
        r = self.r; pre, ops, modrm, imm = it
        end = self.recover()
        self.e('mov     esp, 0x7000'); self.e('mov     ebp, esp')
        for x in ('eax', 'ecx', 'edx'): self.e('mov     %s, %d' % (x, r.getrandbits(32)))
        self.e('mov     ebx, %d' % (LIN + 0x800)); self.e('mov     esi, %d' % (LIN + 0x400)); self.e('mov     edi, %d' % (LIN + 0x900))
        if r.random() < 0.5: self.e('cmp     eax, ecx')
        b = list(pre) + list(ops)
        if modrm is not None:
            b.append(modrm)
            if modrm >> 6 == 1: b.append(r.randrange(0, 0x40))            # [ebx + disp8]
        if len(ops) == 1 and 0xA0 <= ops[0] <= 0xA3:                       # moffs: an address in the window
            imm = 0; b += list((LIN + 0x800 + r.randrange(0, 0x100)).to_bytes(4, 'little'))
        b += [r.getrandbits(8) for _ in range(imm)]
        self.e('.byte   ' + ', '.join('0x%02x' % x for x in b))
        self.out.append(end)
        self.dirty = True

    def recover(self):
        self.lbl += 1
        self.e('mov     dword ptr ss:[%d], OFFSET 5%03df + 0xF0000' % (RECOVER, self.lbl % 1000))
        return '5%03d:' % (self.lbl % 1000)

    def sysop(self):
        """one exception / segment test (sys mode)"""
        r = self.r; k = r.randrange(12)
        if self.mode == 'ring3': k = r.choice([0, 1, 2, 2, 3, 7, 9])          # (no selector loads / far transfers)
        end = self.recover()
        if k == 0:                                  # #DE: divide by zero / IDIV overflow
            if r.random() < 0.5:
                d = self.reg(32, avoid=('eax', 'edx')); self.e('xor     %s, %s' % (d, d)); self.e('div     %s' % d)
            else:
                self.e('mov     eax, 0x80000000'); self.e('cdq'); self.e('mov     ebx, -1'); self.e('idiv    ebx')
        elif k == 1:                                # BOUND (#BR when outside)
            m = self.mem(32, avoid=('eax',))
            self.e('bound   eax, qword ptr %s' % m.split(' ptr ')[1])
        elif k == 2:                                # INTO / INT3 / INT n
            self.clean()
            f = r.randrange(3)
            if f == 0: self.e('into')
            elif f == 1: self.e('int3')
            else: self.e('int     %d' % r.randrange(0x20, 0x100))
        elif k == 3:                                # #UD
            self.e(r.choice(['.byte 0x0f, 0x0b', '.byte 0x0f, 0xff', '.byte 0xf0, 0x01, 0xc0', '.byte 0x0f, 0xa6', '.byte 0x8f, 0xc8', '.byte 0x8c, 0xf0']))
        elif k in (4, 5):                           # selector load into DS/ES/FS/GS, maybe use it
            sreg = r.choice(['ds', 'es', 'fs', 'gs'])
            sel = r.choice(SEL_GOOD + SEL_BAD)
            self.e('push    %d' % sel); self.e('pop     %s' % sreg)
            if sel in (0x10, 0x28) and r.random() < 0.7:   # an access through a flat writable one (QEMU does
                                                            # not check data-segment limits / types: no tests of those)
                off = DATA + r.randrange(0, 0xffc)
                rg = self.reg(32, avoid=('ebx',)); self.e('mov     ebx, %d' % off)
                if r.random() < 0.5: self.e('mov     %s, %s:[ebx]' % (rg, sreg))
                else: self.e('mov     %s:[ebx], %s' % (sreg, self.reg(8)))
            self.out.append(end); self.e('push    0x10'); self.e('pop     %s' % sreg)
            self.dirty = True; return
        elif k == 6:                                # SS loads
            self.e('push    %d' % r.choice([0x10, 0x30, 0x00, 0x20, 0x28, 0x38]))
            self.e('pop     ss')
            self.out.append(end); self.e('push    0x10'); self.e('pop     ss'); self.e('mov     esp, 0x7000')
            self.dirty = True; return
        elif k == 7:                                # LAR / LSL / VERR / VERW
            rg = self.reg(32); self.e('mov     %s, %d' % (rg, r.choice(SEL_GOOD + SEL_BAD + [0x50, 0x0b])))
            op = r.choice(['lar', 'lsl', 'verr', 'verw'])
            if op in ('lar', 'lsl'):
                dst = self.reg(32); self.e('%-7s %s, %s' % (op, dst, rg))
                if op == 'lar': self.e('and     %s, 0xFFF0FFFF' % dst)     # (bits 19:16 undefined, CPU_DIFFERENCES I4)
            else: self.e('%-7s %s' % (op, {'eax': 'ax', 'ebx': 'bx', 'ecx': 'cx', 'edx': 'dx', 'esi': 'si', 'edi': 'di', 'ebp': 'bp'}[rg]))
            self.dirty = True
        elif k == 8:                                # LDS/LES/LFS/LGS from a far pointer in memory
            sreg = r.choice(['ds', 'es', 'fs', 'gs'])
            self.e('mov     ebx, %d' % (DATA + 0x200 + r.randrange(0, 0x40) * 8))
            self.e('mov     dword ptr ss:[ebx], %d' % r.getrandbits(32))
            self.e('mov     word ptr ss:[ebx+4], %d' % r.choice(SEL_GOOD + SEL_BAD))
            self.e('l%ss    %s, fword ptr ss:[ebx]' % (sreg[0], self.reg(32, avoid=('ebx',))))
            self.out.append(end); self.e('push    0x10'); self.e('pop     %s' % sreg)
            self.dirty = True; return
        elif k == 9:                                # push/pop segment registers
            sreg = r.choice(['ds', 'es', 'fs', 'gs'])
            self.e('mov     dword ptr [esp-4], 0')      # (push sreg may write only 16 bits: CPU_DIFFERENCES I3)
            self.e('push    %s' % sreg); self.e('pop     %s' % self.reg(32)); self.e('push    %s' % sreg); self.e('pop     %s' % sreg)
        elif k == 10:                               # far call / jmp / ret through 08h and 40h
            self.lbl += 1; n = self.lbl % 1000
            sel = r.choice([0x08, 0x40])
            if r.random() < 0.5:
                self.e('call    0x%x:OFFSET 4%03df + 0xF0000' % (sel, n)); self.e('jmp     3%03df' % n)
                self.out.append('4%03d:' % n); self.e('inc     %s' % self.reg(32)); self.e('retf')
                self.out.append('3%03d:' % n)
                self.e('jmp     0x08:OFFSET 2%03df + 0xF0000' % n); self.out.append('2%03d:' % n)
            else:
                self.e('jmp     0x%x:OFFSET 4%03df + 0xF0000' % (sel, n)); self.out.append('4%03d:' % n)
                self.e('jmp     0x08:OFFSET 2%03df + 0xF0000' % n); self.out.append('2%03d:' % n)
        else:                                       # (limit / type violations on data accesses: not
            self.e('nop')                           #  checkable against QEMU, see CPU_DIFFERENCES)
        self.out.append(end)
        self.dirty = True

    def taskop(self):
        """one task-switch / LDT test (task mode)"""
        r = self.r; k = r.randrange(9)
        self.clean()                                # (defined flags: the TSS's saved EFLAGS is checksummed)
        if k == 0:                                  # LDT selector load into DS..GS, maybe used
            sreg = r.choice(['ds', 'es', 'fs', 'gs'])
            sel = r.choice([0x04, 0x0C, 0x14, 0x24, 0x2C, 0x04, 0x0C, 0x1C, 0x34, 0x3C])
            end = self.recover()
            self.e('push    %d' % sel); self.e('pop     %s' % sreg)
            if sel in (0x04, 0x0C) and r.random() < 0.8:
                off = r.randrange(0, 0xffc); rg = self.reg(32, avoid=('ebx',))
                self.e('mov     ebx, %d' % (off + (DATA if sel == 0x04 else 0)))
                if r.random() < 0.5: self.e('mov     %s, %s:[ebx]' % (rg, sreg))
                else: self.e('add     %s:[ebx], %s' % (sreg, self.reg(32, avoid=('ebx',))))
            self.out.append(end); self.e('push    0x10'); self.e('pop     %s' % sreg)
        elif k == 1:                                # LAR / LSL / VERR / VERW: LDT and system selectors
            rg = self.reg(32)
            self.e('mov     %s, %d' % (rg, r.choice([0x04, 0x0C, 0x14, 0x1C, 0x24, 0x2C, 0x34, 0x48, 0x50, 0x58, 0x60, 0x68, 0x70, 0x2F, 0x07])))
            op = r.choice(['lar', 'lsl', 'verr', 'verw'])
            if op in ('lar', 'lsl'):
                dst = self.reg(32); self.e('%-7s %s, %s' % (op, dst, rg))
                if op == 'lar': self.e('and     %s, 0xFFF0FFFF' % dst)
            else: self.e('%-7s %s' % (op, rg.replace('e', '', 1) if rg != 'ebp' else 'bp'))
        elif k in (2, 3, 4):                        # A -> B: CALL TSS / CALL task gate / INT 90h; B IRETs back
            via = r.choice(['call    0x60:0', 'call    0x70:0', 'int     0x90'])
            keep = r.random() < 0.4                 # an LDT selector in A's state across the switch
            if keep: sreg = r.choice(['ds', 'fs', 'gs']); self.e('push    0x04'); self.e('pop     %s' % sreg)
            self.e(via)
            if keep:
                self.e('mov     ebx, %d' % (DATA + r.randrange(0, 0xffc)))
                self.e('add     %s, %s:[ebx]' % (self.reg(32, avoid=('ebx',)), sreg))
                self.e('push    0x10'); self.e('pop     %s' % sreg)
        elif k == 5:                                # A -> C by JMP; C JMPs back to A
            self.e('jmp     0x68:0')
        elif k == 6:                                # errors: own busy TSS, an LDT descriptor as a target, LLDT
            end = self.recover()
            f = r.randrange(4)
            if f == 0: self.e('call    0x58:0')                     # A's own TSS: busy -> #GP(58h)
            elif f == 1: self.e('jmp     0x48:0')                   # an LDT descriptor: #GP(48h)
            elif f == 2: self.e('mov     ax, %d' % r.choice([0x58, 0x70, 0x10, 0x4C])); self.e('lldt    ax')   # not an LDT: #GP
            else: self.e('xor     eax, eax'); self.e('lldt    ax'); self.e('push    0x04'); self.e('pop     es')   # null LDT: #GP(4)
            self.out.append(end)
            self.e('mov     ax, 0x48'); self.e('lldt    ax'); self.e('push    0x10'); self.e('pop     es')
        elif k == 7:                                # far CALL into the LDT code segment (2Ch); maybe a task switch there
            self.lbl += 1; n = self.lbl % 1000
            self.e('call    0x2C:OFFSET 4%03df + 0xF0000' % n); self.e('jmp     3%03df' % n)
            self.out.append('4%03d:' % n); self.e('inc     %s' % self.reg(32))
            if r.random() < 0.5: self.e(r.choice(['call    0x60:0', 'int     0x90', 'jmp     0x68:0']))
            self.e('retf'); self.out.append('3%03d:' % n)
        else:                                       # STR / SLDT, LLDT reload
            self.e('str     %s' % self.reg(16)); self.e('sldt    %s' % self.reg(16))
            if r.random() < 0.5: self.e('mov     ax, 0x48'); self.e('lldt    ax')
        self.dirty = True

    def repage(self):
        """make a few PT1 entries not-present or read-only again, then flush"""
        r = self.r
        for _ in range(r.randrange(1, 4)):
            pg = r.randrange(0, 16)
            self.e('and     dword ptr ds:[%d], %d' % (PT1 + pg * 4, r.choice([~1, ~2, ~3]) & 0xffffffff))
        if self.mode == 'ring3': self.e('int     0x81')                       # (ring-0 service: reload CR3)
        elif r.random() < 0.5: self.e('mov     eax, cr3'); self.e('mov     cr3, eax')
        else:
            self.e('mov     ebx, %d' % LIN)
            for pg in range(16): self.e('invlpg  [ebx+%d]' % (pg * 0x1000))
        self.dirty = True

    def checksum(self, blk):
        if self.mode in ('pm32p', 'task'):
            self.e('mov     al, %d' % (blk & 0xff)); self.e('out     0x80, al')
            self.e('push    esi'); self.e('push    ecx')
            self.e('xor     eax, eax')
            regs = ((DATA, 4096), (PD, 2), (PT0, 256), (PT1, 16))
            if self.mode == 'task': regs = ((DATA, 1024), (PD, 2), (PT0, 256), (PT1, 16), (TSSA, 0x4A0 // 4), (GDT, (9 + len(GDT_TASK)) * 2))
            for lo, n in regs:
                self.lbl += 1
                self.e('mov     esi, %d' % lo); self.e('mov     ecx, %d' % n)
                self.out.append('6%03d:' % (self.lbl % 1000))
                self.e('rol     eax, 5'); self.e('add     eax, [esi]'); self.e('add     esi, 4'); self.e('dec     ecx'); self.e('jnz     6%03db' % (self.lbl % 1000))
            self.e('pop     ecx'); self.e('pop     esi'); self.e('cmp     eax, ebx')
            self.dirty = False
            return
        if self.mode == 'pm32':
            self.e('mov     al, %d' % (blk & 0xff)); self.e('out     0x80, al')
            self.e('push    esi'); self.e('push    ecx')
            self.e('mov     esi, %d' % DATA); self.e('mov     ecx, 1024'); self.e('xor     eax, eax')
            self.out.append('8%03d:' % (blk % 1000))
            self.e('rol     eax, 5'); self.e('add     eax, [esi]'); self.e('add     esi, 4'); self.e('dec     ecx'); self.e('jnz     8%03db' % (blk % 1000))
            self.e('pop     ecx'); self.e('pop     esi'); self.e('cmp     eax, ebx')
        else:
            self.e('mov     al, %d' % (blk & 0xff)); self.e('out     0x80, al')
            self.e('push    si'); self.e('push    cx')
            self.e('xor     si, si'); self.e('mov     cx, 1024'); self.e('xor     eax, eax')
            self.out.append('8%03d:' % (blk % 1000))
            self.e('rol     eax, 5'); self.e('add     eax, ds:[si]'); self.e('add     si, 4'); self.e('dec     cx'); self.e('jnz     8%03db' % (blk % 1000))
            self.e('pop     cx'); self.e('pop     si'); self.e('cmp     eax, ebx')
        self.dirty = False

# ---------------------------------------------------------------- the opcode sweep
# one-byte opcodes: immediate bytes (v = 2 / 4 by operand size); None = no ModR/M
IB = set([0x04,0x0C,0x14,0x1C,0x24,0x2C,0x34,0x3C,0x6A,0x6B,0x80,0x82,0x83,0xA8,0xC0,0xC1,0xC6,0xD4,0xD5] + list(range(0xB0,0xB8)))
IV = set([0x05,0x0D,0x15,0x1D,0x25,0x2D,0x35,0x3D,0x68,0x69,0x81,0xA9,0xC7] + list(range(0xB8,0xC0)))
NOMODRM = set(list(range(0x04,0x06))+list(range(0x0C,0x0E))+list(range(0x14,0x16))+list(range(0x1C,0x1E))+list(range(0x24,0x26))+
              list(range(0x2C,0x2E))+list(range(0x34,0x36))+list(range(0x3C,0x3E))+[0x06,0x0E,0x16,0x1E,0x27,0x2F,0x37,0x3F]+
              list(range(0x40,0x62))+[0x68,0x6A]+list(range(0x90,0xA0))+list(range(0xA4,0xB0))+list(range(0xB0,0xC0))+
              [0xC8,0xC9,0xD4,0xD5,0xD6,0xD7,0xF1,0xF5,0xF8,0xF9,0xFA,0xFB,0xFC,0xFD,0x9B,0xA0,0xA1,0xA2,0xA3])
GROUP = set([0x80,0x81,0x82,0x83,0xC0,0xC1,0xD0,0xD1,0xD2,0xD3,0xF6,0xF7,0xFE,0xFF,0x8F,0xC6,0xC7] + list(range(0xD8,0xE0)))
# left out (tested elsewhere / would derail the test): prefixes, segment loads and far pointers,
# control transfers, HLT, port I/O, POPF, CPUID, system / control-register instructions
SKIP1 = set([0x07,0x0F,0x17,0x1F,0x26,0x2E,0x36,0x3E,0x64,0x65,0x66,0x67,0xF0,0xF2,0xF3,0x8E,0x9A,0x9D,0xC4,0xC5,
             0xC2,0xC3,0xCA,0xCB,0xCC,0xCD,0xCE,0xCF,0xEA,0xF4] + list(range(0x70,0x80)) + list(range(0xE0,0xF0)) +
            list(range(0x6C,0x70)))
SKIP2 = set([0x00,0x01,0x20,0x21,0x22,0x23,0x24,0x26,0xA1,0xA9,0xA2,0xB2,0xB4,0xB5] + list(range(0x80,0x90)))
IB2 = set([0xA4,0xAC,0xBA])
def sweep_items(seed):
    items = []
    for op in range(256):
        if op in SKIP1: continue
        regs = range(8) if op in GROUP else [None]
        for rf in regs:
            if op in (0xFE,) and rf not in (0, 1): continue                  # (FE /2../7: undefined; tested below as invalid)
            if op == 0xFF and rf in (2, 3, 4, 5): continue                  # (calls / jumps)
            for osz in ((), (0x66,)):
                imm = 1 if op in IB else (2 if osz else 4) if op in IV else 0
                if op in (0xF6, 0xF7) and rf in (0, 1): imm = 1 if op == 0xF6 else (2 if osz else 4)
                if op == 0xC8: imm = 3
                if op in NOMODRM: items.append((osz, (op,), None, imm)); continue
                r_ = rf if rf is not None else 0
                for mod in (1, 3):
                    if mod == 3 and op in (0x8D, 0x62, 0xC4, 0xC5): continue     # (register forms invalid: still try one)
                    reg = rf if rf is not None else [0, 1, 2, 3, 6, 7][(op + mod) % 6]
                    rm = 3 if mod == 1 else [0, 1, 2, 3, 6, 7][(op * 3 + reg) % 6]
                    items.append((osz, (op,), (mod << 6) | (reg << 3) | rm, imm))
    for op in range(256):                                                     # 0F xx
        if op in SKIP2: continue
        for osz in ((), (0x66,)):
            imm = 1 if op in IB2 else 0
            if op in (0x06, 0x08, 0x09, 0xA0, 0xA8, 0x31, 0x0B) or 0xC8 <= op <= 0xCF or op in (0x30, 0x32, 0x33, 0x34, 0x35, 0x77):
                items.append((osz, (0x0F, op), None, imm)); continue
            regs = range(8) if op in (0xBA, 0x18) else [None]
            for rf in regs:
                for mod in (1, 3):
                    reg = rf if rf is not None else [0, 1, 2, 3, 6, 7][(op + mod) % 6]
                    rm = 3 if mod == 1 else [0, 1, 2, 3, 6, 7][(op * 5 + reg) % 6]
                    items.append((osz, (0x0F, op), (mod << 6) | (reg << 3) | rm, imm))
    return items[(seed - 1) % 3::3]                                           # (a third per ROM: seeds 1, 2, 3)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out'); ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--count', type=int, default=3000)
    ap.add_argument('--mode', choices=['pm32', 'pm32p', 'sys', 'ring3', 'task', 'v86', 'pm16', 'smc', 'real', 'sweep'], default='pm32')
    ap.add_argument('--p5', action='store_true', help='(CPU586) CMPXCHG8B, RDTSC, MOV CR4, RDMSR / WRMSR 10h too')
    a = ap.parse_args()
    if a.mode == 'v86':
        return main_v86(a)
    if a.mode == 'pm16':
        return main_pm16(a)
    g = Gen(random.Random(a.seed), a.mode); g.p5 = a.p5
    head = ['        .intel_syntax noprefix', '        .code16', '        .set SIM_PORT, 0x888C', '        .text', '_start:',
            '        cli', '        cld', '        xor     ax, ax', '        mov     ss, ax', '        mov     sp, 0x7000']
    paged = a.mode in ('pm32p', 'sys', 'ring3', 'task', 'sweep')
    sysm = a.mode in ('sys', 'ring3', 'task', 'sweep')
    xgdt = GDT_R3 if a.mode == 'ring3' else GDT_TASK if a.mode == 'task' else []
    if a.mode in ('pm32', 'pm32p', 'sys', 'ring3', 'task', 'smc', 'sweep'):
        head += ['        lgdtd   cs:[gdtr]', '        mov     eax, cr0', '        or      al, 1', '        mov     cr0, eax',
                 '        .byte   0x66, 0xEA', '        .long   0xF0000 + pm32', '        .word   0x08', '        .p2align 3',
                 'gdt:    .quad   0', '        .quad   0x00CF9A000000FFFF', '        .quad   0x00CF92000000FFFF',
                 'gdtr:   .word   23', '        .long   0xF0000 + gdt', '        .code32',
                 'pm32:   mov     ax, 0x10', '        mov     ds, ax', '        mov     es, ax', '        mov     ss, ax',
                 '        mov     esp, 0x7000',
                 # fill the data area: x = x * 1103515245 + 12345
                 '        mov     edi, %d' % DATA, '        mov     ecx, 1024', '        mov     eax, %d' % a.seed,
                 '9:      imul    eax, eax, 1103515245', '        add     eax, 12345', '        mov     [edi], eax',
                 '        add     edi, 4', '        dec     ecx', '        jnz     9b']
        if a.mode == 'smc':
            # 16 subroutines: B8 imm32 (mov eax) ; 81 C3 imm32 (add ebx) ; C3 (ret)
            srnd = random.Random(a.seed * 17 + 3)
            for k in range(16):
                b = CODE + k * 16
                head += ['        mov     byte ptr [%d], 0xB8' % b, '        mov     dword ptr [%d], %d' % (b + 1, srnd.getrandbits(32)),
                         '        mov     word ptr [%d], 0xC381' % (b + 5), '        mov     dword ptr [%d], %d' % (b + 7, srnd.getrandbits(32)),
                         '        mov     byte ptr [%d], 0xC3' % (b + 11)]
        if sysm:
            # the GDT in RAM (descriptors with the accessed bit already set), loaded here
            for i, d in enumerate(GDT_SYS + xgdt):
                head += ['        mov     dword ptr [%d], %d' % (GDT + i * 8, d & 0xffffffff),
                         '        mov     dword ptr [%d], %d' % (GDT + i * 8 + 4, d >> 32)]
            head += ['        lgdt    [0xF0000 + gdtr_sys]',
                     '        jmp     0x08:OFFSET 1f + 0xF0000', '1:      mov     ax, 0x10', '        mov     ds, ax',
                     '        mov     es, ax', '        mov     fs, ax', '        mov     gs, ax', '        mov     ss, ax']
        if paged:
            prnd = random.Random(a.seed * 13 + 5)
            head += [
                # IDT: every vector -> unexpected (ends the test), 14 -> pf
                '        mov     edi, %d' % IDT, '        mov     ecx, 256',
                '5:      mov     eax, %s' % ('256 - 0xF0000' if not sysm else '256'),
                '        sub     eax, ecx', '        shl     eax, 4', '        add     eax, OFFSET stubs + 0xF0000' if sysm else '        mov     eax, OFFSET unexpected + 0xF0000',
                '        mov     [edi], ax', '        mov     word ptr [edi+2], 0x08',
                '        mov     word ptr [edi+4], %s' % ('0xEE00' if a.mode == 'ring3' else '0x8E00'), '        shr     eax, 16', '        mov     [edi+6], ax',
                '        add     edi, 8', '        dec     ecx', '        jnz     5b',
                '        mov     eax, OFFSET pf + 0xF0000', '        mov     [%d], ax' % (IDT + 14 * 8), '        shr     eax, 16', '        mov     [%d], ax' % (IDT + 14 * 8 + 6),
                '        lidt    [0xF0000 + idtr]',
                # PD: 0 -> PT0 (identity 0-4 MB), 1 -> PT1; the rest not present
                '        mov     edi, %d' % PD, '        mov     ecx, 1024', '        xor     eax, eax', '        rep stosd',
                '        mov     dword ptr [%d], %d' % (PD, PT0 | 7), '        mov     dword ptr [%d], %d' % (PD + 4, PT1 | 7),
                '        mov     edi, %d' % PT0, '        mov     eax, %d' % (7 if a.mode == 'ring3' else 3), '        mov     ecx, 1024',
                '4:      mov     [edi], eax', '        add     eax, 0x1000', '        add     edi, 4', '        dec     ecx', '        jnz     4b',
                '        mov     edi, %d' % PT1, '        mov     ecx, 1024', '        xor     eax, eax', '        rep stosd']
            for pg in range(16):
                phys = DATA + prnd.randrange(0, 4) * 0x1000
                flags = prnd.choice([3, 3, 3, 1, 2, 0])
                head.append('        mov     dword ptr [%d], %d' % (PT1 + pg * 4, phys | flags | (4 if a.mode == 'ring3' else 0)))
            head += ['        mov     eax, %d' % PD, '        mov     cr3, eax',
                     '        mov     eax, cr0', '        or      eax, 0x80010000', '        mov     cr0, eax',   # PG + WP
                     '        jmp     3f', '3:']
            if a.mode == 'task':
                trnd = random.Random(a.seed * 11 + 9)
                head += ['        mov     edi, %d' % TSSA, '        mov     ecx, 0x500 / 4', '        xor     eax, eax', '        rep stosd',
                         '        mov     esi, %d' % PD, '        mov     edi, %d' % PD2, '        mov     ecx, 1024', '        rep movsd']
                for i, d in enumerate(LDT_A): head += ['        mov     dword ptr [%d], %d' % (LDTA + i * 8, d & 0xffffffff), '        mov     dword ptr [%d], %d' % (LDTA + i * 8 + 4, d >> 32)]
                for i, d in enumerate(LDT_B): head += ['        mov     dword ptr [%d], %d' % (LDTB + i * 8, d & 0xffffffff), '        mov     dword ptr [%d], %d' % (LDTB + i * 8 + 4, d >> 32)]
                def tss(b, cr3, eip, esp, ldt, init):
                    t = ['        mov     dword ptr [%d], %d' % (b + 0x1C, cr3), '        mov     word ptr [%d], 0x68' % (b + 0x66),
                         '        mov     word ptr [%d], %d' % (b + 0x60, ldt)]
                    if init:
                        t += ['        mov     dword ptr [%d], OFFSET %s + 0xF0000' % (b + 0x20, eip), '        mov     dword ptr [%d], 2' % (b + 0x24),
                              '        mov     dword ptr [%d], %d' % (b + 0x38, esp)]
                        for o in (0x28, 0x2C, 0x30, 0x34, 0x3C, 0x40, 0x44): t.append('        mov     dword ptr [%d], %d' % (b + o, trnd.getrandbits(32)))
                        for o, v in ((0x48, 0x10), (0x4C, 0x08), (0x50, 0x10), (0x54, 0x10), (0x58, 0x10), (0x5C, 0x10)): t.append('        mov     word ptr [%d], %d' % (b + o, v))
                    return t
                head += tss(TSSA, PD, None, 0, 0x48, False) + tss(TSSB, PD, 't_b', 0x6800, 0x50, True) + tss(TSSC, PD2, 't_c', 0x6000, 0x48, True)
                head += ['        mov     dword ptr [%d], 0x600000' % (IDT + 0x90 * 8), '        mov     dword ptr [%d], 0x8500' % (IDT + 0x90 * 8 + 4),
                         '        mov     ax, 0x58', '        ltr     ax', '        mov     ax, 0x48', '        lldt    ax']
            if a.mode == 'ring3':
                head += ['        mov     dword ptr [%d], 0x8000' % (TSS + 4), '        mov     dword ptr [%d], 0x10' % (TSS + 8),
                         '        mov     word ptr [%d], 0xFFFF' % (TSS + 0x66),          # (no I/O bitmap: IOPL 3 instead)
                         '        mov     ax, 0x58', '        ltr     ax',
                         # the service gate 81h: ring-0 CR3 reload
                         '        mov     eax, OFFSET flush81 + 0xF0000', '        mov     [%d], ax' % (IDT + 0x81 * 8), '        shr     eax, 16', '        mov     [%d], ax' % (IDT + 0x81 * 8 + 6),
                         '        mov     eax, OFFSET gate60 + 0xF0000', '        mov     [%d], ax' % (GDT + 0x60), '        shr     eax, 16', '        mov     [%d], ax' % (GDT + 0x66),
                         '        mov     eax, OFFSET gate68 + 0xF0000', '        mov     [%d], ax' % (GDT + 0x68), '        shr     eax, 16', '        mov     [%d], ax' % (GDT + 0x6E),
                         '        mov     eax, OFFSET ret82 + 0xF0000', '        mov     [%d], ax' % (IDT + 0x82 * 8), '        shr     eax, 16', '        mov     [%d], ax' % (IDT + 0x82 * 8 + 6),
                         '        mov     ax, 0x53', '        mov     ds, ax', '        mov     es, ax', '        mov     fs, ax', '        mov     gs, ax',
                         '        push    0x53', '        push    0x7000', '        push    0x3002', '        push    0x4B', '        push    OFFSET 2f + 0xF0000',
                         '        iretd', '2:']
    else:
        head += ['        or      esp, 0x5a5a0000',                     # (a 16-bit stack with junk in ESP's upper half, as after a return from protected mode)
                 '        mov     ax, 0x1000', '        mov     ds, ax', '        mov     es, ax',
                 '        xor     di, di', '        mov     cx, 1024', '        mov     eax, %d' % a.seed,
                 '9:      imul    eax, eax, 1103515245', '        add     eax, 12345', '        mov     ds:[di], eax',
                 '        add     di, 4', '        dec     cx', '        jnz     9b']
    rnd = random.Random(a.seed * 7 + 1)
    for x in R32: head.append('        mov     %s, %d' % (x, rnd.getrandbits(32)))
    head.append('        cmp     eax, ebx')
    if a.mode == 'sweep':                               # every opcode form, each with a recovery address
        for n, it in enumerate(sweep_items(a.seed)):
            if n % 200 == 0: g.checksum(n // 200)
            g.sweep_one(it)
    for i in range(a.count if a.mode != 'sweep' else 0):
        if i % 200 == 0: g.checksum(i // 200)
        if paged and i % 50 == 25: g.repage()
        if a.mode in ('sys', 'ring3', 'task') and g.r.random() < (0.05 if a.mode == 'task' else 0.08): g.sysop()
        if a.mode == 'task' and g.r.random() < 0.05: g.taskop()
        if a.mode == 'ring3' and g.r.random() < 0.01: g.e('int     0x82')               # ring-0 service returning by RETF 4
        if a.mode == 'ring3' and g.r.random() < 0.01:                                  # far CALL through a call gate
            if g.r.random() < 0.6:
                g.e('push    %d' % g.r.getrandbits(31)); g.e('push    %s' % g.reg(32))
                g.e('.byte   0x9A'); g.e('.long   0'); g.e('.word   0x63')               # -> ring 0, 2 parameters, RETF 8
            else:
                g.e('.byte   0x9A'); g.e('.long   0'); g.e('.word   0x6B')               # -> ring 3 (same level), RETF
        elif a.mode == 'smc' and g.r.random() < 0.15: g.smcop()
        else: g.one()
    g.checksum(255)
    tail = ['        mov     al, 0xEE', '        out     0x80, al', '        xor     al, al', '        mov     dx, SIM_PORT',
            '        out     dx, al', 'done:   hlt', '        jmp     done']
    if a.mode == 'real':                            # far-call targets (a compiled-scaler-like routine)
        tail += ['far_ret: mov     al, [si+0x123]', '        mov     es:[di+0x456], al', '        mov     al, [si+0x37]', '        mov     es:[di+0x2a8], al', '        retf',
                 'far_ret2: retf    2', 'far_retd: .byte 0x66', '        retf',
                 '        .p2align 2', 'far_ptr: .word   OFFSET far_ret, 0xF000',
                 'h_iret: add     ax, 0x1111', '        iret', 'h_iretd: xor     ax, 0x2222', '        .byte   0x66', '        iret']
    if a.mode == 'task':
        # task B (entered by CALL / task gates, back by IRET): its own registers, its LDT's data segment at 10800h
        tail += ['t_b:    mov     ax, 0x04', '        mov     ds, ax', '        add     ebx, 0x9E3779B9', '        xor     [0x10], ebx',
                 '        mov     ecx, [0x20]', '        add     ecx, ebx', '        mov     [0x24], ecx',
                 '        str     ax', '        sldt    dx', '        mov     [0x28], ax', '        mov     [0x2A], dx',
                 '        pushfd', '        pop     eax', '        and     eax, 0x4000', '        mov     [0x2C], eax',
                 '        mov     ax, 0x0C', '        mov     es, ax', '        iretd', '        jmp     t_b',
                 # task C (entered by JMP, back by JMP): A's LDT, its own page directory
                 't_c:    mov     ax, 0x0C', '        mov     fs, ax', '        add     edx, 0x7F4A7C15', '        xor     fs:[0x40], edx',
                 '        mov     eax, cr3', '        mov     fs:[0x44], eax', '        pushfd', '        pop     eax', '        mov     fs:[0x48], eax',
                 '        jmp     0x58:0', '        jmp     t_c']
    if a.mode == 'ring3':
        tail += ['ret82:  add     dword ptr [esp+4], 0', '        retf    4']        # EIP CS [EFLAGS skipped] ESP SS
        tail += ['gate60: add     ebx, [esp+8]', '        xor     ebx, [esp+12]', '        mov     ecx, [esp+16]', '        retf    8',   # EIP CS p0 p1 ESP SS
                 'gate68: xor     ecx, [esp+4]', '        retf']
        tail += ['flush81: push    eax', '        mov     eax, cr3', '        mov     cr3, eax', '        pop     eax', '        iretd']
    if sysm:
        # one 16-byte stub per vector: push the error code (0 if the vector has none), the
        # vector, then the common handler: EAX = vector, EBP = error code (compared), return
        # to [RECOVER] (cleared after use; none -> end of test)
        tail += ['        .p2align 4', 'stubs:']
        for v in range(256):
            if v == 14: tail += ['        jmp     pf', '        .p2align 4']; continue
            if v not in (8, 10, 11, 12, 13, 17): tail.append('        push    0')
            tail += ['        push    %d' % v, '        jmp     xh', '        .p2align 4']
        tail += ['xh:     xchg    eax, [esp]', '        xchg    ebp, [esp+4]', '        push    ebx',
                 '        mov     ebx, ss:[%d]' % RECOVER, '        test    ebx, ebx', '        jz      unexpected',
                 '        mov     dword ptr ss:[%d], 0' % RECOVER, '        mov     [esp+12], ebx',
                 '        pop     ebx', '        pop     eax', '        xchg    ebp, [esp]',
                 '        add     esp, 4', '        iretd',
                 '        .p2align 3', 'gdtr_sys: .word %d' % ((len(GDT_SYS) + len(xgdt)) * 8 - 1), '        .long   %d' % GDT]
    if paged:
        tail += ['        .p2align 3', 'idtr:   .word   256*8-1', '        .long   %d' % IDT,
                 # #PF: CR2 and the error code into registers (compared by the checker), make the
                 # entry present + writable, flush (INVLPG), restart the instruction
                 'pf:     xchg    ebp, [esp]', '        push    eax', '        mov     eax, cr2',
                 '        push    eax', '        shr     eax, 12', '        and     eax, 0x3ff',
                 '        cmp     eax, 16', '        jae     unexpected',
                 # (P | RW | A: QEMU sets A on the allowed read half of a faulting RMW, our core does not -
                 # docs/CPU_DIFFERENCES.md P1; setting A here keeps the page tables comparable)
                 '        or      dword ptr [%d + eax*4], 0x23' % PT1, '        pop     eax', '        invlpg  [eax]',
                 '        pop     eax', '        pop     ebp', '        iretd',
                 'unexpected: jmp done']
    if a.mode != 'real': tail.append('        .code16')
    tail += ['        .org    0xFFF0', '        ljmp    0xF000, _start', '        .org    0x10000']
    open(a.out, 'w').write('\n'.join(head + g.out + tail) + '\n')

GDT16 = 0x40000         # pm16: the GDT (selectors up to F000h: 61 KB)
def main_pm16(a):
    """pm16 mode: the 'real' generator's code in 16-bit protected mode, selectors = the real-mode segments"""
    g = Gen(random.Random(a.seed), 'real'); g.pm16 = True; g.p5 = a.p5
    ents = {0x08: 0x00CF9A000000FFFF, 0x10: 0x00CF92000000FFFF,
            0x18: 0x000092000000FFFF,                              # SS: 16-bit data, base 0
            0x1000: 0x000092010000FFFF,                            # DS / ES: base 10000h
            0xF000: 0x00009A0F0000FFFF}                            # CS: 16-bit code, base F0000h
    head = ['        .intel_syntax noprefix', '        .code16', '        .set SIM_PORT, 0x888C', '        .text', '_start:',
            '        cli', '        cld', '        xor     ax, ax', '        mov     ss, ax', '        mov     sp, 0x7000',
            '        lgdtd   cs:[gdtr]', '        mov     eax, cr0', '        or      al, 1', '        mov     cr0, eax',
            '        .byte   0x66, 0xEA', '        .long   0xF0000 + pm32', '        .word   0x08', '        .p2align 3',
            'gdt:    .quad   0', '        .quad   0x00CF9A000000FFFF', '        .quad   0x00CF92000000FFFF',
            'gdtr:   .word   23', '        .long   0xF0000 + gdt', '        .code32',
            'pm32:   mov     ax, 0x10', '        mov     ds, ax', '        mov     es, ax', '        mov     ss, ax', '        mov     esp, 0x8000',
            # the big GDT in RAM
            '        mov     edi, %d' % GDT16, '        mov     ecx, 0xF008 / 4', '        xor     eax, eax', '        rep stosd']
    for sel, d in ents.items():
        head += ['        mov     dword ptr [%d], %d' % (GDT16 + sel, d & 0xFFFFFFFF), '        mov     dword ptr [%d], %d' % (GDT16 + sel + 4, d >> 32)]
    head += ['        lgdt    [0xF0000 + gdtr16]',
            # IDT: 16-bit interrupt gates 60h / 61h -> F000h:h_iret; every other vector not present (#NP -> stops the test)
            '        mov     edi, %d' % IDT, '        mov     ecx, 512', '        xor     eax, eax', '        rep stosd',
            '        mov     word ptr [%d], OFFSET h_iret' % (IDT + 0x60 * 8), '        mov     word ptr [%d], 0xF000' % (IDT + 0x60 * 8 + 2),
            '        mov     word ptr [%d], 0x8600' % (IDT + 0x60 * 8 + 4),
            '        mov     word ptr [%d], OFFSET h_iret' % (IDT + 0x61 * 8), '        mov     word ptr [%d], 0xF000' % (IDT + 0x61 * 8 + 2),
            '        mov     word ptr [%d], 0x8600' % (IDT + 0x61 * 8 + 4),
            '        lidt    [0xF0000 + idtr]',
            # into the 16-bit code segment F000h
            '        .byte   0xEA', '        .long   OFFSET pm16', '        .word   0xF000', '        .code16',
            'pm16:   mov     ax, 0x18', '        mov     ss, ax', '        mov     esp, 0x5a5a7000',
            '        mov     ax, 0x1000', '        mov     ds, ax', '        mov     es, ax',
            '        xor     di, di', '        mov     cx, 1024', '        mov     eax, %d' % a.seed,
            '9:      imul    eax, eax, 1103515245', '        add     eax, 12345', '        mov     ds:[di], eax',
            '        add     di, 4', '        dec     cx', '        jnz     9b']
    rnd = random.Random(a.seed * 7 + 1)
    for x in R32: head.append('        mov     %s, %d' % (x, rnd.getrandbits(32)))
    head.append('        cmp     eax, ebx')
    for i in range(a.count):
        if i % 200 == 0: g.checksum(i // 200)
        g.one()
    g.checksum(255)
    tail = ['        mov     al, 0xEE', '        out     0x80, al', '        xor     al, al', '        mov     dx, SIM_PORT',
            '        out     dx, al', 'done:   hlt', '        jmp     done',
            '        .p2align 3', 'gdtr16: .word   0xF007', '        .long   %d' % GDT16,
            'idtr:   .word   256*8-1', '        .long   %d' % IDT,
            'far_ret: mov     al, [si+0x123]', '        mov     es:[di+0x456], al', '        mov     al, [si+0x37]', '        mov     es:[di+0x2a8], al', '        retf',
            'far_ret2: retf    2', 'far_retd: .byte 0x66', '        retf', '        .p2align 2', 'far_ptr: .word   OFFSET far_ret, 0xF000',
            'h_iret: add     ax, 0x1111', '        iret', 'h_iretd: xor     ax, 0x2222', '        .byte   0x66', '        iret',
            '        .org    0xFFF0', '        ljmp    0xF000, _start', '        .org    0x10000']
    open(a.out, 'w').write('\n'.join(head + g.out + tail) + '\n')

def main_v86(a):
    """v86 mode: PM monitor setup, then the 'real' generator's code run in V86 mode"""
    g = Gen(random.Random(a.seed), 'real'); g.v86 = True; g.p5 = a.p5
    head = ['        .intel_syntax noprefix', '        .code16', '        .set SIM_PORT, 0x888C', '        .text', '_start:',
            '        cli', '        cld', '        xor     ax, ax', '        mov     ss, ax', '        mov     sp, 0x7000',
            '        lgdtd   cs:[gdtr]', '        mov     eax, cr0', '        or      al, 1', '        mov     cr0, eax',
            '        .byte   0x66, 0xEA', '        .long   0xF0000 + pm32', '        .word   0x08', '        .p2align 3',
            'gdt:    .quad   0', '        .quad   0x00CF9A000000FFFF', '        .quad   0x00CF92000000FFFF',
            '        .quad   %d' % (0x0000890000000000 | (0x68 + 0x2000) | ((TSS & 0xFFFFFF) << 16) | ((TSS >> 24) << 56)),   # 0x18: TSS + I/O bitmap
            'gdtr:   .word   31', '        .long   0xF0000 + gdt', '        .code32',
            'pm32:   mov     ax, 0x10', '        mov     ds, ax', '        mov     es, ax', '        mov     ss, ax', '        mov     esp, 0x8000',
            # the data area (V86: segment 1000h)
            '        mov     edi, %d' % DATA, '        mov     ecx, 1024', '        mov     eax, %d' % a.seed,
            '9:      imul    eax, eax, 1103515245', '        add     eax, 12345', '        mov     [edi], eax', '        add     edi, 4', '        dec     ecx', '        jnz     9b',
            # TSS: ESP0 / SS0, I/O bitmap at 68h: all ports allowed (zeros, then FFh)
            '        mov     edi, %d' % TSS, '        mov     ecx, (0x68 + 0x2000) / 4 + 1', '        xor     eax, eax', '        rep stosd',
            '        mov     dword ptr [%d], 0x8000' % (TSS + 4), '        mov     dword ptr [%d], 0x10' % (TSS + 8),
            '        mov     word ptr [%d], 0x68' % (TSS + 0x66), '        mov     byte ptr [%d], 0xFF' % (TSS + 0x68 + 0x2000),
            # ports 80h-8Fh: 85h 87h 89h 8Ch 8Eh denied (v86op's bitmap I/O; 80h-83h stay allowed: OUTS to 80h)
            '        mov     word ptr [%d], 0x52A0' % (TSS + 0x68 + 0x10),
            '        mov     ax, 0x18', '        ltr     ax',
            # IDT: one stub per vector (interrupt gates, DPL 0)
            '        mov     edi, %d' % IDT, '        mov     ecx, 256',
            '5:      mov     eax, 256', '        sub     eax, ecx', '        shl     eax, 4', '        add     eax, OFFSET stubs + 0xF0000',
            '        mov     [edi], ax', '        mov     word ptr [edi+2], 0x08', '        mov     word ptr [edi+4], 0x8E00', '        shr     eax, 16',
            '        mov     [edi+6], ax', '        add     edi, 8', '        dec     ecx', '        jnz     5b',
            '        lidt    [0xF0000 + idtr]',
            '        mov     dword ptr [%d], 0' % RECOVER,
            # into V86 mode: GS FS DS ES SS ESP EFLAGS (VM, IOPL 0) CS EIP
            '        push    0', '        push    0x2500', '        push    0x1000', '        push    0x1000', '        push    0',
            '        push    0x7000', '        push    0x20002', '        push    0xF000', '        push    OFFSET v86', '        iretd',
            '        .code16', 'v86:']
    rnd = random.Random(a.seed * 7 + 1)
    for x in R32: head.append('        mov     %s, %d' % (x, rnd.getrandbits(32)))
    head.append('        cmp     eax, ebx')
    for i in range(a.count):
        if i % 200 == 0: g.checksum(i // 200)
        if g.r.random() < 0.05: g.v86op()
        else: g.one()
    g.checksum(255)
    tail = ['        mov     al, 0xEE', '        out     0x80, al', '        xor     al, al', '        mov     dx, SIM_PORT',
            '        out     dx, al', 'done:   hlt', '        jmp     done', '        .code32',
            '        .p2align 3', 'idtr:   .word   256*8-1', '        .long   %d' % IDT, '        .p2align 4', 'stubs:']
    for v in range(256):
        if v not in (8, 10, 11, 12, 13, 14, 17): tail.append('        push    0')
        tail += ['        push    %d' % v, '        jmp     xh', '        .p2align 4']
    tail += ['xh:     xchg    eax, [esp]', '        xchg    ebp, [esp+4]', '        push    ebx',
             '        mov     ebx, ss:[%d]' % RECOVER, '        test    ebx, ebx', '        jz      unexpected',
             '        mov     dword ptr ss:[%d], 0' % RECOVER, '        mov     [esp+12], ebx',
             '        pop     ebx', '        pop     eax', '        xchg    ebp, [esp]', '        add     esp, 4', '        iretd',
             'unexpected: jmp    unexpected', '        .code16',
             'far_ret: mov     al, [si+0x123]', '        mov     es:[di+0x456], al', '        mov     al, [si+0x37]', '        mov     es:[di+0x2a8], al', '        retf',
             'far_ret2: retf    2', 'far_retd: .byte 0x66', '        retf', '        .p2align 2', 'far_ptr: .word   OFFSET far_ret, 0xF000',
             'h_iret: add     ax, 0x1111', '        iret', 'h_iretd: xor     ax, 0x2222', '        .byte   0x66', '        iret',
             '        .org    0xFFF0', '        ljmp    0xF000, _start', '        .org    0x10000']
    open(a.out, 'w').write('\n'.join(head + g.out + tail) + '\n')

if __name__ == '__main__':
    main()
