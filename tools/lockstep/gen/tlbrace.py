#!/usr/bin/env python3
"""tlbrace.py: two "processes" sharing a private arena, switched by rewriting page-directory entries (Windows 95's
private-arena switch), for the lockstep gate (core 3 against QEMU).

  tlbrace.py OUT.S --seed N [--ops N] [--loops N]      then: tools/core3/lsrun.sh pm32 OUT.S

Board (core 3, Windows 95 normal mode): random programs fault - a `pop esi` in KERNEL32 with ESP in the private
arena takes an invalid page fault. Hypothesis: a TLB coherence race (a translation from before a page-directory
rewrite + CR3 reload, or a PTE edit + INVLPG, used after it).

The arena: linear 700000h-83FFFFh (320 pages, two page-directory entries, 1 and 2: the boundary at 800000h is in
it). Process A's pages are at physical 400000h+, B's at 800000h+; each process has its own page tables for the two
entries. Both processes run the same ring-3 loop with their own registers and their own ring-3 stack, which is in
the arena across the PDE boundary (ESP starts at 800000h + 20h); a code page in the arena holds a routine whose
constant differs between the processes (the ITLB / icache side). Each page holds tags at offsets 0, 4, 8, 7FC,
FF8, FFC (the program reads, stores, adds there, and reads across page ends).
  INT 50h (DPL 3): switch process - PUSHAD, the kernel stack saved, PDE 1 / 2 rewritten (stores), MOV CR3, CR3,
           the other process's kernel stack, TSS.ESP0, POPAD, IRETD
  INT 52h: switch process with a CR3 change (two page directories, as two memory contexts)
  INT 51h: remap one arena page of the current process (its PTE <-> a spare frame), INVLPG
  INT 53h: the same with MOV CR3 instead of INVLPG
The PIT's IRQ 0 (RTL only - QEMU gets none; handler skipped in the comparison) does what changes nothing
architecturally: CR3 reloads, INVLPG, PDE rewrites with the same value, a flip to the other process's PDEs that
touches (loads, same-value stores) pages there and flips back with a CR3 reload, the same through CR3, A / D bits
of PTEs cleared, other pages read (TLB evictions). A stale translation anywhere shows as a register difference.
"""
import argparse, random

B = 0xF0000
PDA, PDB = 0x10000, 0x18000     # the two page directories (INT 52h switches CR3 between them)
PT0 = 0x11000                   # identity 0-4 MB (U)
PTS = {(0, 1): 0x12000, (0, 2): 0x13000, (1, 1): 0x14000, (1, 2): 0x15000}   # (process, PDE) -> page table
GDT, TSS, GLB = 0x3000, 0x4000, 0x3800
KTOP = (0x7000, 0x9000)         # the processes' kernel stack tops
W = 0x700000                    # the arena (linear)
NP = 320                        # its pages
FR = (0x400000, 0x800000)       # the processes' frames (physical)
SPARE = 0x600000                # spare frames (INT 51h / 53h): 64
NSP = 64
OFFS = (0, 4, 8, 0x7FC, 0xFF8, 0xFFC)
CP = 7                          # the arena's code page (not remapped)
ESP0 = 0x800020                 # the ring-3 stack (both processes)
# globals (GLB): +0 current process, +4 / +8 saved kernel ESPs, +0x10 LCG, +0x14 IRQ count,
#                +0x20.. the processes' PDE 1 / 2 values (8 bytes each), +0x30 the current PD (CR3)


def pte_addr(p, i):
    """the PTE of arena page i in process p's tables"""
    lin = W + i * 0x1000
    pde = lin >> 22
    return PTS[(p, pde)] + ((lin >> 12) & 0x3FF) * 4


class Gen:
    def __init__(s, seed, ops, loops):
        s.R = random.Random(seed)
        s.ops, s.loops = ops, loops
        s.pit = s.R.choice((30, 45, 60, 100, 150, 250))
        s.irq = s.R.random() < 0.9
        s.lab = 0

    def label(s):
        s.lab += 1
        return 'L%d' % s.lab

    def page(s):
        R = s.R
        r = R.random()
        if r < 0.15: return R.choice((254, 255, 256, 257))         # around the PDE boundary (the stack's pages)
        if r < 0.3: return R.randrange(0, 40)                        # a hot set
        return R.randrange(NP)

    def addr(s, i, o):
        return W + i * 0x1000 + o

    def body(s):
        R = s.R
        L = []
        e = lambda x: L.append('        ' + x)
        for _ in range(s.ops):
            r = R.random()
            i = s.page()
            o = R.choice(OFFS)
            if i in (255, 256) and o in (0, 4, 8, 0xFF8, 0xFFC): o = 0x7FC    # (not the live stack)
            a = s.addr(i, o)
            if r < 0.30:
                e('mov     eax, dword ptr ds:[0x%x]' % a)
                e(R.choice(('xor     esi, eax', 'add     edi, eax', 'sub     esi, eax')))
            elif r < 0.40:
                # (no read-modify-write instruction: on a page INT 54h made not present, core 3 reports a write
                # (W = 1, as hardware that reads for a write), QEMU a read)
                e('mov     eax, dword ptr ds:[0x%x]' % a)
                e('add     eax, ecx')
                e('mov     dword ptr ds:[0x%x], eax' % a)
                e('add     ecx, 0x%x' % R.randrange(1, 1 << 31))
            elif r < 0.48:
                e('mov     dword ptr ds:[0x%x], %s' % (a, R.choice(('esi', 'edi', 'ecx'))))
            elif r < 0.53:
                j = R.randrange(NP - 1)
                if j in (254, 255, 256): j = 100
                e('mov     eax, dword ptr ds:[0x%x]' % s.addr(j, 0xFFE))        # across a page end
                e('xor     edi, eax')
            elif r < 0.60:
                e('mov     ebx, 0x%x' % a)
                e('push    dword ptr [ebx]')
                e('push    esi')
                e('mov     eax, dword ptr ds:[0x%x]' % s.addr(s.page(), 0x7FC))
                e('pop     edx')
                e('pop     esi')                                    # (KERNEL32's `pop esi` with ESP in the arena)
                e('add     edi, edx')
                e('xor     esi, eax')
            elif r < 0.66:
                e('mov     edx, 0x%x' % (W + CP * 0x1000 + 0x100))
                e('call    edx')                                    # the arena's code (per process)
                e('add     esi, eax')
            elif r < 0.71:
                k = R.randrange(1, 9)
                for _ in range(k): e('push    dword ptr ds:[0x%x]' % s.addr(s.page(), 0x7FC))
                for _ in range(k): e('pop     %s' % R.choice(('eax', 'edx', 'ebx')))
                e('add     esi, eax')
                e('add     edi, edx')
            elif r < 0.77:
                e('int     0x%x' % R.choice((0x50, 0x50, 0x52)))     # switch process
            elif r < 0.79:
                j = R.randrange(NP)
                e('mov     eax, %d' % j)
                e('int     0x54')                                    # the page not present (a #PF next)
                if R.random() < 0.5:
                    e('mov     eax, dword ptr ds:[0x%x]' % s.addr(j, R.choice(OFFS[:3] if j not in (255, 256) else (0x7FC,))))
                    e('xor     edi, eax')
            elif r < 0.82:
                j = R.randrange(NP)
                if j == CP: j = CP + 1
                e('mov     eax, %d' % j)
                e('mov     ecx, %d' % R.randrange(NSP))
                e('int     0x%x' % R.choice((0x51, 0x53)))           # remap a page
                e('mov     eax, dword ptr ds:[0x%x]' % s.addr(j, R.choice(OFFS[:3])))
                e('xor     esi, eax')
            else:
                e('mov     eax, dword ptr ds:[0x%x]' % a)
                e('mov     edx, dword ptr ds:[0x%x]' % s.addr(s.page(), R.choice(OFFS)))
                e('add     esi, edx')
                e('xor     edi, eax')
        return L

    def emit(s):
        R = s.R
        out = []
        o = out.append
        o('# tlbrace.py (lockstep gate): seed program - %d ops x %d loops, IRQ 0 %s (PIT count %d)' %
          (s.ops, s.loops, 'on' if s.irq else 'off', s.pit))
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
        .quad   0x00CFFA000000FFFF              # 18 (1B) code32 flat DPL 3
        .quad   0x00CFF2000000FFFF              # 20 (23) data32 flat DPL 3
        .long   0x%04x0067, 0x%08x               # 28 TSS
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
gdtr2:  .word   gdt_end - gdt - 1
        .long   0x%x
idtr:   .word   0x60 * 8 - 1
        .long   B + idt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x5000
        mov     esi, OFFSET gdt + B
        mov     edi, 0x%x
        mov     ecx, (gdt_end - gdt) / 4
        rep     movsd
        lgdt    [B + gdtr2]
        lidt    [B + idtr]
        mov     edi, 0x%x                         # the TSS
        xor     eax, eax
        mov     ecx, 26
        rep     stosd
        mov     dword ptr [0x%x], 0x%x            # ESP0 (process A)
        mov     dword ptr [0x%x], 0x10            # SS0
        mov     word ptr [0x%x], 0x68             # (no I/O map)
        mov     ax, 0x28
        ltr     ax''' % (TSS & 0xFFFF, ((TSS >> 16) & 0xFF) | 0x8900 | (TSS & 0xFF000000), GDT, GDT,
                         TSS, TSS + 4, KTOP[0], TSS + 8, TSS + 0x66))
        # page tables: zero the directories and tables, identity 0-4 MB, the arena's tables
        o('''        mov     edi, 0x%x                         # PDs, PT0, the arena's tables: zero
        xor     eax, eax
        mov     ecx, 0x2000
        rep     stosd
        mov     edi, 0x%x                         # PT0: identity 0-4 MB, U / W
        mov     eax, 7
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b''' % (PDA, PT0))
        for p in (0, 1):
            for pde in (1, 2):
                first = max(W, pde << 22)
                last = min(W + NP * 0x1000, (pde + 1) << 22)
                n = (last - first) >> 12
                i0 = (first - W) >> 12
                o('''        mov     edi, 0x%x
        mov     eax, 0x%x
        mov     ecx, %d
1:      stosd
        add     eax, 0x1000
        loop    1b''' % (PTS[(p, pde)] + ((first >> 12) & 0x3FF) * 4, (FR[p] + i0 * 0x1000) | 7, n))
        o('''        mov     dword ptr [0x%x], 0x%x            # PD A: identity, process A's arena
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x            # PD B: identity, process B's arena
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x''' % (
            PDA, PT0 | 7, PDA + 4, PTS[(0, 1)] | 7, PDA + 8, PTS[(0, 2)] | 7,
            PDB, PT0 | 7, PDB + 4, PTS[(1, 1)] | 7, PDB + 8, PTS[(1, 2)] | 7))
        o('''        mov     dword ptr [0x%x], 0               # globals
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0
        mov     dword ptr [0x%x], 0x%x            # the processes' PDE 1 / 2
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x
        mov     dword ptr [0x%x], 0x%x            # the current PD
        mov     eax, 0x%x
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:''' % (GLB, GLB + 0x10, R.randrange(1, 1 << 31), GLB + 0x14,
                 GLB + 0x20, PTS[(0, 1)] | 7, GLB + 0x24, PTS[(0, 2)] | 7,
                 GLB + 0x28, PTS[(1, 1)] | 7, GLB + 0x2C, PTS[(1, 2)] | 7, GLB + 0x30, PDA, PDA))
        # the arena's contents: both processes (through PD A / PD B), the spares through identity? (above 4 MB: no) -
        # the spares are written through a temporary PTE of page 0 of process A
        for p in (0, 1):
            pd = (PDA, PDB)[p]
            o('''        mov     eax, 0x%x
        mov     cr3, eax
        mov     ebx, 0x%x
        mov     edx, 0x%x
        mov     ecx, %d
1:      mov     [ebx], edx
        lea     eax, [edx + 4]
        mov     [ebx + 4], eax
        lea     eax, [edx + 8]
        mov     [ebx + 8], eax
        lea     eax, [edx + 0x7FC]
        mov     [ebx + 0x7FC], eax
        lea     eax, [edx + 0xFF8]
        mov     [ebx + 0xFF8], eax
        lea     eax, [edx + 0xFFC]
        mov     [ebx + 0xFFC], eax
        add     ebx, 0x1000
        add     edx, 0x%x
        loop    1b''' % (pd, W, (p << 28) | 0x01000000 | (R.randrange(1 << 12) << 12), NP, 0x1000 + R.randrange(1, 0x1000) * 0x10000))
            # the code page: mov eax, imm32 / xor eax, [esp+4] / ret
            c = R.randrange(1 << 32)
            o('''        mov     ebx, 0x%x
        mov     byte ptr [ebx], 0xB8
        mov     dword ptr [ebx + 1], 0x%x
        mov     dword ptr [ebx + 5], 0x04244433       # xor eax, [esp+4]
        mov     byte ptr [ebx + 9], 0xC3
        mov     dword ptr ds:[0x%x], %d             # the loop counter (per process)''' % (
                W + CP * 0x1000 + 0x100, c, W + CP * 0x1000 + 0x200, s.loops))
        # spares: map them one at a time at arena page CP+1 of process B (restored after)
        o('''        mov     ebx, 0x%x                         # process B's PTE of page CP+1
        mov     esi, [ebx]
        mov     edx, 0x%x
        mov     ecx, %d
1:      lea     eax, [edx + 7]
        mov     [ebx], eax
        invlpg  [0x%x]
        mov     edi, 0x%x
        lea     eax, [edx + 0x5000000]
        mov     [edi], eax
        mov     [edi + 4], eax
        mov     [edi + 8], eax
        mov     [edi + 0x7FC], eax
        mov     [edi + 0xFF8], eax
        mov     [edi + 0xFFC], eax
        add     edx, 0x1000
        loop    1b
        mov     [ebx], esi
        invlpg  [0x%x]''' % (pte_addr(1, CP + 1), SPARE, NSP, W + (CP + 1) * 0x1000, W + (CP + 1) * 0x1000,
                             W + (CP + 1) * 0x1000))
        # process B's kernel stack: a POPAD frame (its registers) and an IRETD frame to the loop
        regs = [R.randrange(1 << 32) for _ in range(8)]
        regs[3] = 0     # (ESP: ignored)
        o('        mov     edi, 0x%x' % (KTOP[1] - 52))
        o('        mov     dword ptr [0x%x], 0x%x            # B\'s saved kernel ESP' % (GLB + 8, KTOP[1] - 52))
        for k, v in enumerate(reversed(regs)):      # POPAD: EDI ESI EBP ESP EBX EDX ECX EAX (lowest first)
            o('        mov     dword ptr [edi + %d], 0x%x' % (4 * k, v))
        for k, v in enumerate((B + 0x1000 + 0, 0x1B, 0x202, ESP0, 0x23)):
            o('        mov     dword ptr [edi + %d], 0x%x' % (32 + 4 * k, v))
        o('''        mov     eax, 0x%x
        mov     cr3, eax
        call    irqon                           # (RTL only: the PIT's IRQ 0)
        mov     ax, 0x23
        mov     ds, ax
        mov     es, ax''' % PDA)
        regs = [R.randrange(1 << 32) for _ in range(8)]
        o('        mov     eax, 0x%x' % regs[0]); o('        mov     ecx, 0x%x' % regs[1])
        o('        mov     edx, 0x%x' % regs[2]); o('        mov     ebx, 0x%x' % regs[3])
        o('        mov     ebp, 0x%x' % regs[5]); o('        mov     esi, 0x%x' % regs[6])
        o('        mov     edi, 0x%x' % regs[7])
        o('''        push    0x23                            # to ring 3 (process A)
        push    0x%x
        push    0x202
        push    0x1B
        push    0x%x
        iretd''' % (ESP0, B + 0x1000))
        # the ring-3 loop
        o('        .org    0x1000')
        o('top:')
        out.extend(s.body())
        o('        dec     dword ptr ds:[0x%x]' % (W + CP * 0x1000 + 0x200))
        o('        jz      1f')
        o('        jmp     top')
        o('1:      int     0x41')
        o('ktop:   .long   0x%x, 0x%x' % KTOP)

        o('''# INT 41h: the end
fin:    mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done''')
        # INT 50h / 52h: switch process
        for v, cr3sw in ((0x50, False), (0x52, True)):
            o('''i%x:    pushad
        mov     eax, dword ptr ss:[0x%x]
        mov     dword ptr ss:[0x%x + eax * 4], esp
        xor     eax, 1
        mov     dword ptr ss:[0x%x], eax''' % (v, GLB, GLB + 4, GLB))
            if cr3sw:
                o('''        mov     ebx, 0x%x                       # CR3: the process's PD (its PDEs are its own)
        test    eax, eax
        jz      1f
        mov     ebx, 0x%x
1:      mov     ecx, dword ptr ss:[0x%x + eax * 8]   # (and the PDEs of that PD: as INT 50h left them)
        mov     edx, dword ptr ss:[0x%x + eax * 8]
        mov     dword ptr ss:[ebx + 4], ecx
        mov     dword ptr ss:[ebx + 8], edx
        mov     dword ptr ss:[0x%x], ebx
        mov     cr3, ebx''' % (PDA, PDB, GLB + 0x20, GLB + 0x24, GLB + 0x30))
            else:
                o('''        mov     ebx, dword ptr ss:[0x%x]             # the current PD: its PDE 1 / 2 rewritten
        mov     ecx, dword ptr ss:[0x%x + eax * 8]
        mov     edx, dword ptr ss:[0x%x + eax * 8]
        mov     dword ptr ss:[ebx + 4], ecx
        mov     dword ptr ss:[ebx + 8], edx
        mov     ecx, cr3
        mov     cr3, ecx''' % (GLB + 0x30, GLB + 0x20, GLB + 0x24))
            o('''        mov     esp, dword ptr ss:[0x%x + eax * 4]
        mov     ecx, dword ptr ss:[0x%x + B + ktop + eax * 4]
        mov     dword ptr ss:[0x%x], ecx            # TSS.ESP0
        popad
        iretd''' % (GLB + 4, 0, TSS + 4))
        # INT 54h: arena page EAX of the current process not present (INVLPG); #PF: present again (compared:
        # CR2 and the error code go through registers)
        o('''i54:    push    ebx
        push    edx
        push    esi
        mov     esi, eax
        shl     esi, 12
        add     esi, 0x%x
        mov     edx, esi
        shr     edx, 22
        mov     ebx, dword ptr ss:[0x%x]
        lea     ebx, [ebx + edx * 4]
        mov     edx, 0xFFFFF000                 # (the page table: the PDE's A bit differs - IRQ 0)
        and     edx, dword ptr ss:[ebx]
        mov     ebx, edx
        mov     edx, esi
        shr     edx, 12
        and     edx, 0x3FF
        lea     ebx, [ebx + edx * 4]
        call    pclr                            # P cleared (A / D: IRQ 0 is RTL only - in the skipped range)
        invlpg  [esi]
        pop     esi
        pop     edx
        pop     ebx
        iretd
pf:     push    eax
        push    ebx
        push    edx
        mov     eax, cr2
        mov     edx, dword ptr ss:[esp + 12]    # the error code
        mov     ebx, eax
        shr     ebx, 22
        push    ecx
        mov     ecx, dword ptr ss:[0x%x]
        lea     ebx, [ecx + ebx * 4]
        mov     ecx, 0xFFFFF000
        and     ecx, dword ptr ss:[ebx]
        mov     ebx, ecx
        mov     ecx, eax
        shr     ecx, 12
        and     ecx, 0x3FF
        lea     ebx, [ebx + ecx * 4]
        push    edx
        call    pset                            # P set
        pop     edx
        pop     ecx
        pop     edx
        pop     ebx
        pop     eax
        add     esp, 4
        iretd''' % (W, GLB + 0x30, GLB + 0x30))
        # INT 51h / 53h: remap arena page EAX of the current process (PTE <-> spare ECX)
        for v, inv in ((0x51, True), (0x53, False)):
            o('''i%x:    push    ebx
        push    edx
        push    esi
        mov     esi, eax
        shl     esi, 12
        add     esi, 0x%x                       # the linear page
        mov     edx, esi
        shr     edx, 22
        mov     ebx, dword ptr ss:[0x%x]           # the current PD
        lea     ebx, [ebx + edx * 4]
        mov     edx, 0xFFFFF000                 # (the page table: the PDE's A bit differs - IRQ 0)
        and     edx, dword ptr ss:[ebx]
        mov     ebx, edx                 # its page table
        mov     edx, esi
        shr     edx, 12
        and     edx, 0x3FF
        lea     ebx, [ebx + edx * 4]            # the PTE
        mov     edx, 0xFFFFF000                 # (the frame only: A / D differ - IRQ 0 runs on the RTL only)
        and     edx, dword ptr ss:[ebx]
        sub     edx, 0x%x
        cmp     edx, 0x%x
        jb      1f
        shl     ecx, 12                         # a process frame -> spare ECX
        lea     edx, [ecx + 0x%x]
        jmp     2f
1:      mov     edx, dword ptr ss:[0x%x]           # a spare -> the process's own frame
        shl     edx, 28
        shr     edx, 6                          # (process 0: 400000h, 1: 800000h)
        add     edx, 0x400000
        mov     ecx, esi
        sub     ecx, 0x%x
        lea     edx, [edx + ecx + 7]
2:      mov     dword ptr ss:[ebx], edx''' % (v, W, GLB + 0x30, SPARE, NSP << 12, SPARE + 7, GLB, W))
            if inv: o('        invlpg  [esi]')
            else: o('        mov     ecx, cr3\n        mov     cr3, ecx')
            o('''        pop     esi
        pop     edx
        pop     ebx
        iretd''')
        assert s.ops * 40 < 0xC000
        # handlers (skipped)
        o('''        .org    0xE000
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
# IRQ 0: changes nothing the program can see; makes stale translations likely if the TLB keeps any
irq0:   pushad
        mov     ebp, 0x%x
        mov     eax, dword ptr ss:[ebp + 0x10]  # LCG
        imul    eax, eax, 1103515245
        add     eax, 12345
        mov     dword ptr ss:[ebp + 0x10], eax
        inc     dword ptr ss:[ebp + 0x14]
        mov     edi, eax
        shr     edi, 8
        and     edi, 0x1FF                      # an arena page (0-511: some out of it -> page 0-191)
        cmp     edi, %d
        jb      3f
        sub     edi, 192
3:      shl     edi, 12
        add     edi, 0x%x                       # its linear address
        mov     ecx, eax
        shr     ecx, 20
        and     ecx, 15
        mov     ebx, dword ptr ss:[ebp + 0x30]  # the current PD
        cmp     ecx, 0
        je      .Lcr3
        cmp     ecx, 1
        je      .Linv
        cmp     ecx, 2
        je      .Lpde
        cmp     ecx, 6
        jb      .Lflip
        cmp     ecx, 7
        jb      .Lad
        cmp     ecx, 8
        jb      .Lpdsw
        cmp     ecx, 10
        jb      .Linvm
        cmp     ecx, 12
        jb      .Levict
        jmp     .Lout
.Lcr3:  mov     eax, cr3
        mov     cr3, eax
        jmp     .Lout
.Linv:  invlpg  [edi]
        jmp     .Lout
.Lpde:  mov     eax, dword ptr ss:[ebx + 4]     # PDE 1 / 2 rewritten with their values, CR3 reloaded
        mov     dword ptr ss:[ebx + 4], eax
        mov     eax, dword ptr ss:[ebx + 8]
        mov     dword ptr ss:[ebx + 8], eax
        mov     eax, cr3
        mov     cr3, eax
        jmp     .Lout
.Lflip: mov     esi, dword ptr ss:[ebp]         # PDE 1 / 2 -> the other process's, touch, back
        xor     esi, 1
        mov     eax, dword ptr ss:[ebp + 0x20 + esi * 8]
        mov     edx, dword ptr ss:[ebp + 0x24 + esi * 8]
        push    dword ptr ss:[ebx + 4]
        push    dword ptr ss:[ebx + 8]
        mov     dword ptr ss:[ebx + 4], eax
        mov     dword ptr ss:[ebx + 8], edx
        mov     eax, cr3
        mov     cr3, eax
        call    touch
        pop     dword ptr ss:[ebx + 8]
        pop     dword ptr ss:[ebx + 4]
        test    ecx, 1
        jz      4f
        mov     eax, cr3                        # (odd: INVLPG the touched pages first, then the reload)
        call    touchi
4:      mov     eax, cr3
        mov     cr3, eax
        jmp     .Lout
.Lad:   mov     eax, edi                        # A / D of a PTE cleared (no INVLPG: allowed)
        shr     eax, 22
        mov     esi, dword ptr ss:[ebx + eax * 4]
        and     esi, 0xFFFFF000
        mov     eax, edi
        shr     eax, 12
        and     eax, 0x3FF
        and     dword ptr ss:[esi + eax * 4], ~0x60
        jmp     .Lout
.Lpdsw: mov     eax, 0x%x                       # CR3 -> the other PD (with the other process's PDEs), touch, back
        cmp     ebx, eax
        jne     5f
        mov     eax, 0x%x
5:      mov     esi, dword ptr ss:[ebp]
        xor     esi, 1
        push    dword ptr ss:[eax + 4]
        push    dword ptr ss:[eax + 8]
        mov     edx, dword ptr ss:[ebp + 0x20 + esi * 8]
        mov     dword ptr ss:[eax + 4], edx
        mov     edx, dword ptr ss:[ebp + 0x24 + esi * 8]
        mov     dword ptr ss:[eax + 8], edx
        mov     cr3, eax
        call    touch
        mov     cr3, ebx
        pop     dword ptr ss:[eax + 8]
        pop     dword ptr ss:[eax + 4]
        jmp     .Lout
.Linvm: call    touchi
        jmp     .Lout
.Levict:mov     esi, 0x100000                   # other pages read (identity): TLB evictions
        mov     ecx, 48
6:      mov     eax, dword ptr ss:[esi]
        add     esi, 0x1000
        loop    6b
.Lout:  mov     al, 0x20
        out     0x20, al
        popad
        iretd
# touch: 4-19 pages of the arena (LCG): loads, same-value stores (A / D set in the tables in use)
touch:  push    ecx
        push    eax
        mov     eax, dword ptr ss:[ebp + 0x10]
        mov     ecx, eax
        shr     ecx, 26
        and     ecx, 15
        add     ecx, 4
7:      imul    eax, eax, 1103515245
        add     eax, 12345
        mov     esi, eax
        shr     esi, 16
        and     esi, 0xFF
        add     esi, 0x%x
        shl     esi, 12
        add     esi, 0x%x
        push    ebx                             # (only present pages: INT 54h's are not)
        mov     ebx, cr3
        mov     edx, esi
        shr     edx, 22
        lea     ebx, [ebx + edx * 4]
        mov     edx, 0xFFFFF000                 # (the page table: the PDE's A bit differs - IRQ 0)
        and     edx, dword ptr ss:[ebx]
        mov     ebx, edx
        mov     edx, esi
        shr     edx, 12
        and     edx, 0x3FF
        test    byte ptr ss:[ebx + edx * 4], 1
        pop     ebx
        jz      8f
        mov     edx, dword ptr ss:[esi + 0xFFC]
        test    al, 0x40
        jz      9f
        mov     dword ptr ss:[esi + 0xFFC], edx
9:      add     edx, dword ptr ss:[esi]
8:      loop    7b
        pop     eax
        pop     ecx
        ret
# touchi: INVLPG of 4-19 arena pages (the same LCG walk)
touchi: push    ecx
        push    eax
        mov     eax, dword ptr ss:[ebp + 0x10]
        mov     ecx, eax
        shr     ecx, 26
        and     ecx, 15
        add     ecx, 4
7:      imul    eax, eax, 1103515245
        add     eax, 12345
        mov     esi, eax
        shr     esi, 16
        and     esi, 0xFF
        add     esi, 0x%x
        shl     esi, 12
        add     esi, 0x%x
        invlpg  [esi]
        loop    7b
        pop     eax
        pop     ecx
        ret
# PTE byte 0 edits for INT 54h / #PF (skipped: the byte's A / D bits differ from QEMU's - IRQ 0 walks on the RTL
# only; both clear them, so EDX leaves the same)
pclr:   movzx   edx, byte ptr ss:[ebx]
        mov     dl, byte ptr ss:[B + clrp + edx]
        mov     byte ptr ss:[ebx], dl
        ret
pset:   movzx   edx, byte ptr ss:[ebx]
        mov     dl, byte ptr ss:[B + setp + edx]
        mov     byte ptr ss:[ebx], dl
        ret
clrp:   .byte   0x0, 0x0, 0x2, 0x2, 0x4, 0x4, 0x6, 0x6, 0x8, 0x8, 0xa, 0xa, 0xc, 0xc, 0xe, 0xe, 0x10, 0x10, 0x12, 0x12, 0x14, 0x14, 0x16, 0x16, 0x18, 0x18, 0x1a, 0x1a, 0x1c, 0x1c, 0x1e, 0x1e, 0x0, 0x0, 0x2, 0x2, 0x4, 0x4, 0x6, 0x6, 0x8, 0x8, 0xa, 0xa, 0xc, 0xc, 0xe, 0xe, 0x10, 0x10, 0x12, 0x12, 0x14, 0x14, 0x16, 0x16, 0x18, 0x18, 0x1a, 0x1a, 0x1c, 0x1c, 0x1e, 0x1e, 0x0, 0x0, 0x2, 0x2, 0x4, 0x4, 0x6, 0x6, 0x8, 0x8, 0xa, 0xa, 0xc, 0xc, 0xe, 0xe, 0x10, 0x10, 0x12, 0x12, 0x14, 0x14, 0x16, 0x16, 0x18, 0x18, 0x1a, 0x1a, 0x1c, 0x1c, 0x1e, 0x1e, 0x0, 0x0, 0x2, 0x2, 0x4, 0x4, 0x6, 0x6, 0x8, 0x8, 0xa, 0xa, 0xc, 0xc, 0xe, 0xe, 0x10, 0x10, 0x12, 0x12, 0x14, 0x14, 0x16, 0x16, 0x18, 0x18, 0x1a, 0x1a, 0x1c, 0x1c, 0x1e, 0x1e, 0x80, 0x80, 0x82, 0x82, 0x84, 0x84, 0x86, 0x86, 0x88, 0x88, 0x8a, 0x8a, 0x8c, 0x8c, 0x8e, 0x8e, 0x90, 0x90, 0x92, 0x92, 0x94, 0x94, 0x96, 0x96, 0x98, 0x98, 0x9a, 0x9a, 0x9c, 0x9c, 0x9e, 0x9e, 0x80, 0x80, 0x82, 0x82, 0x84, 0x84, 0x86, 0x86, 0x88, 0x88, 0x8a, 0x8a, 0x8c, 0x8c, 0x8e, 0x8e, 0x90, 0x90, 0x92, 0x92, 0x94, 0x94, 0x96, 0x96, 0x98, 0x98, 0x9a, 0x9a, 0x9c, 0x9c, 0x9e, 0x9e, 0x80, 0x80, 0x82, 0x82, 0x84, 0x84, 0x86, 0x86, 0x88, 0x88, 0x8a, 0x8a, 0x8c, 0x8c, 0x8e, 0x8e, 0x90, 0x90, 0x92, 0x92, 0x94, 0x94, 0x96, 0x96, 0x98, 0x98, 0x9a, 0x9a, 0x9c, 0x9c, 0x9e, 0x9e, 0x80, 0x80, 0x82, 0x82, 0x84, 0x84, 0x86, 0x86, 0x88, 0x88, 0x8a, 0x8a, 0x8c, 0x8c, 0x8e, 0x8e, 0x90, 0x90, 0x92, 0x92, 0x94, 0x94, 0x96, 0x96, 0x98, 0x98, 0x9a, 0x9a, 0x9c, 0x9c, 0x9e, 0x9e
setp:   .byte   0x1, 0x1, 0x3, 0x3, 0x5, 0x5, 0x7, 0x7, 0x9, 0x9, 0xb, 0xb, 0xd, 0xd, 0xf, 0xf, 0x11, 0x11, 0x13, 0x13, 0x15, 0x15, 0x17, 0x17, 0x19, 0x19, 0x1b, 0x1b, 0x1d, 0x1d, 0x1f, 0x1f, 0x1, 0x1, 0x3, 0x3, 0x5, 0x5, 0x7, 0x7, 0x9, 0x9, 0xb, 0xb, 0xd, 0xd, 0xf, 0xf, 0x11, 0x11, 0x13, 0x13, 0x15, 0x15, 0x17, 0x17, 0x19, 0x19, 0x1b, 0x1b, 0x1d, 0x1d, 0x1f, 0x1f, 0x1, 0x1, 0x3, 0x3, 0x5, 0x5, 0x7, 0x7, 0x9, 0x9, 0xb, 0xb, 0xd, 0xd, 0xf, 0xf, 0x11, 0x11, 0x13, 0x13, 0x15, 0x15, 0x17, 0x17, 0x19, 0x19, 0x1b, 0x1b, 0x1d, 0x1d, 0x1f, 0x1f, 0x1, 0x1, 0x3, 0x3, 0x5, 0x5, 0x7, 0x7, 0x9, 0x9, 0xb, 0xb, 0xd, 0xd, 0xf, 0xf, 0x11, 0x11, 0x13, 0x13, 0x15, 0x15, 0x17, 0x17, 0x19, 0x19, 0x1b, 0x1b, 0x1d, 0x1d, 0x1f, 0x1f, 0x81, 0x81, 0x83, 0x83, 0x85, 0x85, 0x87, 0x87, 0x89, 0x89, 0x8b, 0x8b, 0x8d, 0x8d, 0x8f, 0x8f, 0x91, 0x91, 0x93, 0x93, 0x95, 0x95, 0x97, 0x97, 0x99, 0x99, 0x9b, 0x9b, 0x9d, 0x9d, 0x9f, 0x9f, 0x81, 0x81, 0x83, 0x83, 0x85, 0x85, 0x87, 0x87, 0x89, 0x89, 0x8b, 0x8b, 0x8d, 0x8d, 0x8f, 0x8f, 0x91, 0x91, 0x93, 0x93, 0x95, 0x95, 0x97, 0x97, 0x99, 0x99, 0x9b, 0x9b, 0x9d, 0x9d, 0x9f, 0x9f, 0x81, 0x81, 0x83, 0x83, 0x85, 0x85, 0x87, 0x87, 0x89, 0x89, 0x8b, 0x8b, 0x8d, 0x8d, 0x8f, 0x8f, 0x91, 0x91, 0x93, 0x93, 0x95, 0x95, 0x97, 0x97, 0x99, 0x99, 0x9b, 0x9b, 0x9d, 0x9d, 0x9f, 0x9f, 0x81, 0x81, 0x83, 0x83, 0x85, 0x85, 0x87, 0x87, 0x89, 0x89, 0x8b, 0x8b, 0x8d, 0x8d, 0x8f, 0x8f, 0x91, 0x91, 0x93, 0x93, 0x95, 0x95, 0x97, 0x97, 0x99, 0x99, 0x9b, 0x9b, 0x9d, 0x9d, 0x9f, 0x9f
spur:   push    eax
        mov     al, 0x20
        out     0x20, al
        pop     eax
        iretd
unexp:  cli
        mov     al, 0xBD
        out     0x80, al
        hlt
        jmp     unexp
''' % (0xFE if s.irq else 0xFF, s.pit & 0xFF, s.pit >> 8, GLB, NP, W, PDA, PDB, 0, W, 0, W))
        # (touch / touchi: pages 0-255 + 0: in the arena; offsets are +0 and +FFC)
        # IDT
        o('        .org    0xF000')
        o('idt:')
        for v in range(0x60):
            h, dpl = 'unexp', 0
            if v == 0x20: h = 'irq0'
            elif 0x21 <= v <= 0x2F: h = 'spur'
            elif v == 0x41: h, dpl = 'fin', 3
            elif v in (0x50, 0x51, 0x52, 0x53, 0x54): h, dpl = 'i%x' % v, 3
            elif v == 14: h = 'pf'
            o('        .word   %s, 0x08, 0x%04x, 0x000F' % (h, 0x8E00 | (dpl << 13)))
        o('''        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000''')
        return '\n'.join(out) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('out'); ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--ops', type=int, default=600)
    ap.add_argument('--loops', type=int, default=20)
    a = ap.parse_args()
    open(a.out, 'w').write(Gen(a.seed, a.ops, a.loops).emit())


if __name__ == '__main__':
    main()
