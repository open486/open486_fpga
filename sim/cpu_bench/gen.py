#!/usr/bin/env python3
"""Integer instruction benchmark ROM (64 KB, real mode, caches on): each block runs N
iterations of 16 copies of its body; cycles per unit = (block - empty loop) / (16 * N * units).
Timed by the testbench's POST-code cycle stamps ("[post] xx at cycle n").
  gen.py OUT.S NAMES.txt [pm]   (NAMES: name|units|486 cycles)
pm: the blocks run in 32-bit protected mode (flat segments, no operand-size prefixes - what
Windows 95's 32-bit code runs); default: real mode, where every 32-bit instruction carries a
0x66 prefix (a decode cycle on ao486, where these benchmarks started)."""
import sys
N = 20
# name, body, units per body, Intel 486 cycles per unit (cache hit, from the 486 manual)
blocks = [
 ('empty loop',      [], 0, ''),
 ('add r32,r32',     ['add     eax, ebx'], 1, '1'),
 ('mov r32,r32',     ['mov     eax, ebx'], 1, '1'),
 ('add indep regs',  ['add     eax, ebx', 'add     edx, ebx', 'add     esi, ebx', 'add     edi, ebx'], 4, '1'),
 ('mov dep chain',   ['mov     eax, ebx', 'mov     ebx, eax'], 2, '1'),
 ('lea dep chain',   ['lea     eax, [eax+1]'], 1, '1'),
 ('add dep, no flag use', ['add     eax, 1'], 1, '1'),
 ('add+mov mix',     ['add     eax, ebx', 'mov     edx, esi'], 2, '1'),
 ('nop',             ['nop'], 1, '1'),
 ('inc r32',         ['inc     esi'], 1, '1'),
 ('lea r32,[r+r*2+d]', ['lea     eax, [ebx+esi*2+8]'], 1, '1-2'),
 ('mov [m],r32',     ['mov     dword ptr [0x2010], eax'], 1, '1'),
 ('mov r32,[m]',     ['mov     eax, dword ptr [0x2000]'], 1, '1'),
 ('add r32,[m]',     ['add     eax, dword ptr [0x2000]'], 1, '2'),
 ('add [m],r32',     ['add     dword ptr [0x2010], eax'], 1, '3'),
 ('push/pop r32',    ['push    eax', 'pop     edx'], 2, '1 / 4'),
 ('call/ret near',   ['call    7f', 'jmp     8f', '7:      ret', '8:'], 3, '3 / 5 (+jmp 3)'),
 ('jmp short',       ['jmp     7f', '7:'], 1, '3'),
 ('cmp+jcc not taken', ['cmp     eax, eax', 'jne     7f', '7:'], 2, '1 / 1'),
 ('cmp+jcc taken fwd', ['cmp     eax, eax', 'je      7f', 'nop', '7:'], 2, '1 / 3'),
 ('jcc taken back x4',  ['mov     edx, 4', '7:      dec     edx', 'jnz     7b'], 9, '1 / 3'),
 ('ret only (call+ret-call)', ['call    7f', 'jmp     8f', '7:      ret', '8:'], 3, '5'),
 ('shl r32,imm',     ['shl     eax, 3'], 1, '2'),
 ('shl r32,cl',      ['shl     eax, cl'], 1, '3'),
 ('movzx r32,r8',    ['movzx   eax, bl'], 1, '3'),
 ('xchg r32,r32',    ['xchg    eax, edx'], 1, '3'),
 ('imul r32,r32',    ['imul    eax, ebx'], 1, '13-42'),
 ('mul r32',         ['mul     ebx'], 1, '13-42'),
 ('div r32',         ['xor     edx, edx', 'mov     eax, 1000000', 'div     ebx'], 1, '40 (+2)'),
 ('lodsb',           ['lodsb'], 1, '5'),
 ('rep movsd x64',   ['push    cx', 'mov     cx, 64', 'mov     si, 0x3000', 'mov     di, 0x4000', 'rep     movsd', 'pop     cx'], 64, '3 per dword'),
 ('rep stosd x64',   ['push    cx', 'mov     cx, 64', 'mov     di, 0x4000', 'rep     stosd', 'pop     cx'], 64, '4 per dword'),
 ('rep movsb x256',  ['push    cx', 'mov     cx, 256', 'mov     si, 0x3000', 'mov     di, 0x4000', 'rep     movsb', 'pop     cx'], 256, '3 per byte'),
 ('mov ds,r16',      ['mov     ds, ax'], 1, '3 (real) / 9 (PM)'),
 ('pushf/popf',      ['pushf', 'popf'], 2, '4 / 9'),
 ('in al,imm (0x61)', ['in      al, 0x61'], 1, '14 (real)'),
]
# mem: pm, with blocks that leave the L1 - the memory unit's miss / uncached paths. Each entry:
# name, init (run once before the block's loop), body, units, note. EDI / ESI walk forward.
mem_blocks = [
 ('empty loop',             [], [], 0, ''),
 ('LFB store (uncached)',   ['mov     edi, 0xE0000000'], ['mov     dword ptr [edi], eax', 'add     edi, 4'], 1, 'framebuffer write'),
 ('LFB rep stosd x64',      ['mov     edi, 0xE0010000'], ['push    ecx', 'mov     ecx, 64', 'rep     stosd', 'pop     ecx'], 64, 'per dword'),
 ('LFB load (uncached)',    ['mov     esi, 0xE0020000'], ['mov     eax, dword ptr [esi]', 'add     esi, 4'], 1, 'framebuffer read'),
 ('RAM load, new line',     ['mov     esi, 0x00100000'], ['mov     eax, dword ptr [esi]', 'add     esi, 32'], 1, 'L1 miss'),
 ('RAM store, new line',    ['mov     edi, 0x00180000'], ['mov     dword ptr [edi], eax', 'add     edi, 32'], 1, 'write-through'),
 ('RAM rep movsd x64 new',  ['mov     esi, 0x00200000', 'mov     edi, 0x00280000'], ['push    ecx', 'mov     ecx, 64', 'rep     movsd', 'pop     ecx'], 64, 'per dword'),
 ('RAM load, same line',    ['mov     esi, 0x00300000'], ['mov     eax, dword ptr [esi]'], 1, 'L1 hit'),
]
# fpu: pm, x87 throughput (dependent chains on ST0 / ST1 = 1.0; memory operands at 0x2000 = 1.0f / 1)
fpu_blocks = [
 ('empty loop',             ['fninit', 'fld1', 'fld1'], [], 0, ''),
 ('fadd st,st(1)',          ['fninit', 'fld1', 'fld1'], ['fadd    st, st(1)'], 1, '8-20'),
 ('fmul st,st(1)',          ['fninit', 'fld1', 'fld1'], ['fmul    st, st(1)'], 1, '16'),
 ('fdiv st,st(1)',          ['fninit', 'fld1', 'fld1'], ['fdiv    st, st(1)'], 1, '73'),
 ('fsqrt',                  ['fninit', 'fld1', 'fld1'], ['fsqrt'], 1, '83-87'),
 ('fxch st(1)',             ['fninit', 'fld1', 'fld1'], ['fxch    st(1)'], 1, '4'),
 ('fld st / fstp st',       ['fninit', 'fld1', 'fld1'], ['fld     st(0)', 'fstp    st(0)'], 2, '4 / 3'),
 ('fld m32 / fstp m32',     ['fninit', 'fld1', 'fld1', 'mov     dword ptr [0x2000], 0x3F800000'], ['fld     dword ptr [0x2000]', 'fstp    dword ptr [0x2004]'], 2, '3 / 7'),
 ('fmul m32',               ['fninit', 'fld1', 'fld1', 'mov     dword ptr [0x2000], 0x3F800000'], ['fmul    dword ptr [0x2000]'], 1, '11'),
 ('fild m32 / fistp m32',   ['fninit', 'fld1', 'fld1', 'mov     dword ptr [0x2008], 1'], ['fild    dword ptr [0x2008]', 'fistp   dword ptr [0x200C]'], 2, '13 / 29'),
 ('fsin',                   ['fninit', 'fld1', 'fld1'], ['fsin'], 1, '257-354'),
]
pm = len(sys.argv) > 3 and sys.argv[3] in ('pm', 'mem', 'fpu')
mem = len(sys.argv) > 3 and sys.argv[3] == 'mem'
if len(sys.argv) > 3 and sys.argv[3] == 'fpu':
    mem_blocks = fpu_blocks; mem = True
inits = [[] for _ in blocks]
if mem:
    blocks = [(n, b, u, r) for n, i, b, u, r in mem_blocks]
    inits = [i for n, i, b, u, r in mem_blocks]
out = ['''        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     ebx, 7
        mov     cl, 3
''']
if pm:
    # flat 4 GB code (0x08) and data (0x10) segments; the ROM is at linear 0xF0000
    out.append('''        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebx, 7
        mov     cl, 3
''')
    w = {'push    cx': 'push    ecx', 'pop     cx': 'pop     ecx', 'mov     cx, ': 'mov     ecx, ',
         'mov     si, ': 'mov     esi, ', 'mov     di, ': 'mov     edi, '}
    def fix(b):
        for k, v in w.items(): b = b.replace(k, v)
        return b
    if not mem: blocks = [(n, [fix(b) for b in body], u, r) for n, body, u, r in blocks]
    # (pm only: absolute targets) near indirect jumps / calls - C9 predicts them at fetch
    if not mem: blocks += [
     ('jmp r32 (+mov)',    ['mov     edx, offset 7f + 0xF0000', 'jmp     edx', '7:'], 2, '1 + 5'),
     ('jmp [m] (+mov [m])', ['mov     dword ptr [0x2020], offset 7f + 0xF0000', 'jmp     dword ptr [0x2020]', '7:'], 2, '1 + 5'),
     ('jmp short, 1 per 8 bytes', ['jmp     7f', '.byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90', '7:'], 1, '3'),
     ('jmp short +2 (skips 2 nops)', ['jmp     7f', 'nop', 'nop', '7:'], 1, '3'),
     ('call r32/ret (+mov,jmp)', ['mov     edx, offset 7f + 0xF0000', 'call    edx', 'jmp     8f', '7:      ret', '8:'], 4, '1 + 5 + 3 + 5'),
    ]
inits += [[] for _ in range(len(blocks) - len(inits))]
cx = 'ecx' if pm else 'cx'
for i, (name, body, units, ref) in enumerate(blocks):
    out.append('        # block: %s\n        mov     al, %d\n        out     0x80, al\n' % (name, i + 1))
    out.append('        mov     ax, 0x10\n        mov     esi, 0x3000\n        mov     edi, 0x4000\n' if pm else '        xor     ax, ax\n')
    out.append(''.join('        %s\n' % b for b in inits[i]))
    out.append('        mov     ebx, 7\n        push    %s\n        mov     %s, %d\n        .p2align 4\n1:\n' % (cx, cx, N))
    for _ in range(16):
        out.append(''.join('        %s\n' % b for b in body))
    out.append('        dec     %s\n        jnz     1b\n        pop     %s\n' % (cx, cx))
out.append('        mov     al, 0xEE\n        out     0x80, al\n        xor     al, al\n        mov     dx, SIM_PORT\n        out     dx, al\n9:      hlt\n        jmp     9b\n' + ('        .code16\n' if pm else '') + '        .org    0xFFF0\n        ljmp    0xF000, _start\n        .org    0x10000\n')
open(sys.argv[1], 'w').write(''.join(out))
open(sys.argv[2], 'w').write('\n'.join('%s|%d|%s' % (n, u, r) for n, b, u, r in blocks) + '\n')
