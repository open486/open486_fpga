#!/usr/bin/env python3
"""Loop benchmark ROM: each block runs N iterations of 16 copies of its body (in the
icache); cycles per body instruction = (block - empty loop) / (16 * N * len(body)).
  gen_loop.py OUT.S NAMES.txt"""
import sys
N = 40
blocks = [
 ('empty loop',     []),
 ('add reg',        ['add     eax, ebx']),
 ('mov [m],eax',    ['mov     dword ptr [0x2010], eax']),
 ('mov eax,[m]',    ['mov     eax, dword ptr [0x2000]']),
 ('fxch',           ['fxch    st(1)']),
 ('fadd st,st1',    ['fadd    st, st(1)']),
 ('fmul st,st1',    ['fmul    st, st(1)']),
 ('fadd m32',       ['fadd    dword ptr [0x2000]']),
 ('fld/fstp st0',   ['fld     dword ptr [0x2000]', 'fstp    st(0)']),
 ('fst m32',        ['fst     dword ptr [0x2010]']),
 ('fst m64',        ['fst     qword ptr [0x2010]']),
 ('fld/fstp m32',   ['fld     dword ptr [0x2000]', 'fstp    dword ptr [0x2010]']),
 ('fist m32',       ['fist    dword ptr [0x2010]']),
 ('fcomp+fnstsw',   ['fld     st(0)', 'fcomp   st(2)', 'fnstsw  ax']),
 ('fdiv st,st1',    ['fdiv    st, st(1)']),
 ('mixed',          ['fld     dword ptr [0x2000]', 'add     eax, ebx', 'fmul    st, st(2)', 'mov     [0x2020], eax', 'fstp    dword ptr [0x2010]', 'inc     esi']),
]
hdr = open('fpu_bench.S').read().split('        # block:')[0]
out = [hdr]
for i, (name, body) in enumerate(blocks):
    out.append('        # block: %s\n        mov     dx, 0x80\n        mov     al, %d\n        out     dx, al\n' % (name, i + 1))
    out.append('        mov     cx, %d\n        .p2align 4\n1:\n' % N)
    for _ in range(16):
        out.append(''.join('        %s\n' % b for b in body))
    out.append('        dec     cx\n        jnz     1b\n')
out.append('        mov     al, 0xEE\n        out     0x80, al\n        xor     al, al\n        mov     dx, SIM_PORT\n        out     dx, al\n9:      hlt\n        jmp     9b\n        .org    0xFFF0\n        ljmp    0xF000, _start\n        .org    0x10000\n')
open(sys.argv[1], 'w').write(''.join(out))
open(sys.argv[2], 'w').write('\n'.join('%s|%d' % (n, len(b)) for n, b in blocks) + '\n')
