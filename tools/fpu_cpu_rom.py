#!/usr/bin/env python3
"""Random x87 programs through the whole CPU (core 2 + our FPU) in the pc_soc simulation,
checked against the host x87.

  fpu_cpu_rom.py gen OUT.S EXPECT.txt [--programs N] [--length L] [--seed S]
  fpu_cpu_rom.py check EXPECT.txt SIM.log

gen: the programs of tools/fpu_programs.py (same generator, same host reference), as a
64 KB test ROM. The ROM switches to 32-bit flat protected mode, CR0.NE = 1, and runs
each program: FNINIT, then per instruction: the operand area gets the instruction's input
bytes, the instruction runs with its memory operand at [EBX], then the ROM prints
"I <AX> <SW> <operand bytes>" on the debug console and does FNCLEX if ES is set; at the
end FNSAVE [EBX] and "S <108 bytes>". The operand area moves between programs: aligned,
odd, and across a 4 KB page boundary (split accesses).
check: compares a simulation log with the host's results, with the rules of
sim/fpu/tb_fpu.v (environment pointers masked; FNSAVE: registers of non-empty slots).
"""
import argparse, os, random, re, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fpu_programs
from fpu_programs import ROOT

AREAS = [0x00200000, 0x00200003, 0x00200FFA, 0x00201011]


def opsize(esc, modrm):
    """bytes of the memory operand (0: register form)"""
    if modrm >= 0xC0: return 0
    reg = (modrm >> 3) & 7
    if esc == 0: return 4
    if esc == 1: return {4: 28, 5: 2, 6: 28, 7: 2}.get(reg, 4)
    if esc == 2: return 4
    if esc == 3: return 10 if reg in (5, 7) else 4
    if esc == 4: return 8
    if esc == 5: return {4: 108, 6: 108, 7: 2}.get(reg, 8)
    if esc == 6: return 2
    return {4: 10, 5: 8, 6: 10, 7: 8}.get(reg, 2)


def is_env(esc, modrm):
    return modrm < 0xC0 and esc == 1 and ((modrm >> 3) & 7) in (4, 6)


def gen(a):
    r = random.Random(a.seed)
    exe = os.path.join(ROOT, 'build', 'fpu', 'x87prog')
    src = os.path.join(ROOT, 'tools', 'x87prog.c')
    if not os.path.exists(exe) or os.path.getmtime(exe) < os.path.getmtime(src):
        subprocess.check_call(['gcc', '-O1', '-o', exe, src])
    progs = [[fpu_programs.instr(r) for _ in range(r.randint(4, a.length))] for _ in range(a.programs)]
    inp = []
    for prog in progs:
        inp.append('P')
        for esc, modrm, data in prog:
            inp.append('I %d %02X %s' % (esc, modrm, data.ljust(108, b'\0').hex().upper()))
        inp.append('E')
    out = iter(subprocess.run([exe], input='\n'.join(inp) + '\n', capture_output=True, text=True,
                              check=True).stdout.split('\n'))
    asm = []
    exp = []
    rs = random.Random(a.seed * 7919 + 1)
    for pi, prog in enumerate(progs):
        area = AREAS[pi % len(AREAS)]
        asm.append('        mov     ebx, 0x%08X' % area)
        asm.append('        fninit')
        asm.append('        call    prog_start')
        exp.append('P')
        for esc, modrm, data in prog:
            _, sw, ax, after = next(out).split()
            n = opsize(esc, modrm)
            if n == 108: raise SystemExit('FRSTOR / FNSAVE are not generated')
            buf = data.ljust(108, b'\0')
            for i in range(0, n, 4):                        # input bytes (rounded up to dwords)
                asm.append('        mov     dword ptr [ebx + %d], 0x%08X' % (i, int.from_bytes(buf[i:i + 4], 'little')))
            if a.paging:
                asm.append('        call    unmap_area')        # the operand pages fault
            asm.append('        .byte   0x%02X, 0x%02X' % (0xD8 + esc, modrm))
            asm.append('        mov     [0x1000], ax')
            asm.append('        fnstsw  ax')
            asm.append('        mov     ecx, %d' % n)
            asm.append('        call    dump_i')
            exp.append('I %d %02X %d %s %s %s' % (esc, modrm, n, ax, sw, after))
            if a.switch and rs.random() < 0.3:              # a 'thread switch': state out and back
                asm.append('        call    ctx_switch')
        asm.append('        fnsave  [ebx]')
        asm.append('        call    dump_s')
        exp.append('S %s' % next(out).split()[1])
    body = '\n'.join(asm)
    with open(a.out, 'w') as f:
        f.write(TEMPLATE.replace('@BODY@', body).replace('@PAGING@', '1' if a.paging else '0'))
    with open(a.expect, 'w') as f:
        f.write('\n'.join(exp) + '\n')
    print('wrote %d programs (%d instructions) to %s' % (len(progs), sum(map(len, progs)), a.out))


def check(a):
    exp = [l.split() for l in open(a.expect) if l.strip()]
    got = []
    # (the SD card model's "[sd] ..." lines and core 3's "[c3 ferr] ..." monitor land in the middle of the program's UART lines: drop them first)
    log = re.sub(r'\[(sd|c3 [a-z]+)\][^\n]*\n', '', open(a.log, errors='replace').read())
    for l in log.split('\n'):
        l = l.strip()
        if l.startswith('I ') or l.startswith('S ') or l == 'P':
            got.append(l.split())
    fails = 0; ins = 0; pi = -1; ii = 0
    gi = iter(got)
    for e in exp:
        if e[0] == 'P':
            pi += 1; ii = 0
            g = next(gi, None)
            if g != ['P']: print('program %d: log out of step: %s' % (pi, g)); return 1
            continue
        g = next(gi, None)
        if g is None: print('log ends at program %d instruction %d' % (pi, ii)); return 1
        if e[0] == 'I':
            esc, modrm, n, ax, sw, after = int(e[1]), int(e[2], 16), int(e[3]), e[4], e[5], e[6]
            ins += 1
            gax, gsw = g[1], g[2]
            gmem = bytes.fromhex(g[3]) if len(g) > 3 else b''
            wmem = bytes.fromhex(after)[:n]
            bad = []
            if gsw.upper() != sw.upper(): bad.append('SW %s want %s' % (gsw, sw))
            if esc == 7 and modrm == 0xE0 and gax.upper() != ax.upper(): bad.append('AX %s want %s' % (gax, ax))
            for k in range(n):
                if is_env(esc, modrm) and 12 <= k < 28: continue
                if gmem[k] != wmem[k]: bad.append('mem %s want %s' % (gmem.hex(), wmem.hex())); break
            if bad:
                fails += 1
                if fails <= 20:
                    print('program %d instr %d: %d %02X: %s' % (pi, ii, esc, modrm, '; '.join(bad)))
            ii += 1
        else:
            gimg = bytes.fromhex(g[1]); wimg = bytes.fromhex(e[1])
            bad = [k for k in range(28) if not (12 <= k < 28) and gimg[k] != wimg[k]]
            tw = wimg[8] | (wimg[9] << 8); top = (wimg[5] >> 3) & 7
            for slot in range(8):
                if (tw >> (((top + slot) % 8) * 2)) & 3 != 3:
                    if gimg[28 + slot * 10: 38 + slot * 10] != wimg[28 + slot * 10: 38 + slot * 10]:
                        bad.append('ST%d' % slot)
            if bad:
                fails += 1
                if fails <= 20:
                    print('program %d FNSAVE: differs at %s\n   got  %s\n   want %s' % (pi, bad, gimg.hex(), wimg.hex()))
    print('%d instructions, %d failures' % (ins, fails))
    print('PASS' if fails == 0 else 'FAIL')
    return 1 if fails else 0


TEMPLATE = r'''# Generated by tools/fpu_cpu_rom.py - random x87 programs through the whole CPU.
        .intel_syntax noprefix
        .set ROM_BASE, 0xF0000
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .code16
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:gdt_ptr
        mov     eax, cr0
        and     eax, ~0x0C              # EM = 0, TS = 0
        or      eax, 0x23               # PE, MP, NE
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   ROM_BASE + pm32
        .word   0x08
        .code32
pm32:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x80000
        # IDT at 0x102000: every vector -> bad_vec, 14 -> pf_handler
        mov     edi, 0x102000
        xor     ecx, ecx
1:      mov     eax, offset ROM_BASE + bad_vec
        cmp     ecx, 14
        jne     2f
        mov     eax, offset ROM_BASE + pf_handler
2:      mov     word ptr [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [edi + 6], ax
        add     edi, 8
        inc     ecx
        cmp     ecx, 32
        jb      1b
        lidt    [ROM_BASE + idt_ptr]
        mov     dword ptr [0x1004], 0
.if @PAGING@
        # identity-mapped first 4 MB: page directory 0x100000, page table 0x101000
        mov     edi, 0x101000
        mov     eax, 0x003
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        cmp     edi, 0x102000
        jb      3b
        mov     dword ptr [0x100000], 0x101003
        mov     edi, 0x100004
4:      mov     dword ptr [edi], 0
        add     edi, 4
        cmp     edi, 0x101000
        jb      4b
        mov     eax, 0x100000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     5f
5:
.endif
@BODY@
        mov     al, 'F'
        call    putc
        mov     eax, [0x1004]
        call    hex16
        mov     al, 10
        call    putc
        mov     al, 'E'
        call    putc
        mov     al, 10
        call    putc
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

idt_ptr:
        .word   32 * 8 - 1
        .long   0x102000

bad_vec:                                # any other exception: report and stop
        mov     al, '!'
        call    putc
        mov     al, 10
        call    putc
        mov     al, 2
        mov     dx, SIM_PORT
        out     dx, al
        hlt

pf_handler:                             # map the page and retry (counts faults at 0x1004)
        push    eax
        mov     eax, cr2
        shr     eax, 12
        or      dword ptr [0x101000 + eax * 4], 1
        inc     dword ptr [0x1004]
        mov     eax, cr2
        invlpg  [eax]
        pop     eax
        add     esp, 4                  # error code
        iret

unmap_area:                             # the operand pages (EBX, EBX + 4 KB) and the switch area
.if @PAGING@
        push    eax
        mov     eax, ebx
        shr     eax, 12
        and     dword ptr [0x101000 + eax * 4], ~1
        and     dword ptr [0x101004 + eax * 4], ~1
        and     dword ptr [0x101000 + 0x204 * 4], ~1
        and     dword ptr [0x101000 + 0x205 * 4], ~1
        invlpg  [ebx]
        invlpg  [ebx + 0x1000]
        invlpg  [0x204000]
        invlpg  [0x205000]
        pop     eax
.endif
        ret

ctx_switch:                             # save, scramble, restore: must change nothing
        push    eax
        mov     [0x1008], ax
        fnsave  [0x204FD6]              # crosses into 0x205000
        fld1
        fldpi
        fldz
        fdiv    st, st(0)
        fnclex
        fninit
.if @PAGING@
        call    unmap_area
.endif
        frstor  [0x204FD6]
        pop     eax
        ret

prog_start:
        mov     al, 'P'
        call    putc
        mov     al, 10
        jmp     putc

# after an instruction: [0x1000] = AX after it, AX = its status word, ECX = operand bytes
dump_i:
        push    eax
        mov     dx, ax
        mov     al, 'I'
        call    putc
        mov     al, ' '
        call    putc
        mov     ax, [0x1000]
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, dx
        call    hex16
        test    ecx, ecx
        jz      2f
        mov     al, ' '
        call    putc
        xor     esi, esi
1:      mov     al, [ebx + esi]
        call    hex8
        inc     esi
        cmp     esi, ecx
        jb      1b
2:      mov     al, 10
        call    putc
        pop     eax
        test    al, 0x80
        jz      3f
        fnclex
3:      ret

dump_s:
        mov     al, 'S'
        call    putc
        mov     al, ' '
        call    putc
        xor     esi, esi
1:      mov     al, [ebx + esi]
        call    hex8
        inc     esi
        cmp     esi, 108
        jb      1b
        mov     al, 10
        jmp     putc

putc:   push    edx
        mov     dx, DBG_PORT
        out     dx, al
        pop     edx
        ret
hex16:  push    eax
        mov     al, ah
        call    hex8
        pop     eax
hex8:   push    eax
        push    ecx
        mov     ah, al
        mov     ecx, 2
4:      rol     ah, 4
        mov     al, ah
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     5f
        add     al, 'A' - '9' - 1
5:      call    putc
        loop    4b
        pop     ecx
        pop     eax
        ret

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdt_end:
gdt_ptr:
        .word   gdt_end - gdt - 1
        .long   ROM_BASE + gdt

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
'''


def main():
    p = argparse.ArgumentParser()
    sp = p.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen'); g.add_argument('out'); g.add_argument('expect')
    g.add_argument('--programs', type=int, default=40); g.add_argument('--length', type=int, default=24)
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--paging', action='store_true', help='paging on; the operand pages are unmapped before every instruction (page faults inside x87 instructions)')
    g.add_argument('--switch', action='store_true', help='random FNSAVE / scramble / FRSTOR between instructions (save area across a page boundary)')
    c = sp.add_parser('check'); c.add_argument('expect'); c.add_argument('log')
    a = p.parse_args()
    if a.cmd == 'gen': gen(a)
    else: sys.exit(check(a))


if __name__ == '__main__':
    main()
