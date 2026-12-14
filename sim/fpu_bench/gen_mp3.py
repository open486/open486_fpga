#!/usr/bin/env python3
"""MP3 synthesis benchmark ROM (x87 speed, #53): Winamp 2.95 in_mp3.dll's polyphase synthesis inner loop
(10013482-100134dd: 4 accumulators, fld m32 / fmul m32 pairs, faddp, fxch, index add / and) and its parts.
Each block runs N iterations of 16 copies of its body (in the caches); report.py gives cycles per body
instruction = (block - empty loop) / (16 * N * len(body)).
  cd sim/fpu_bench && python3 gen_mp3.py mp3_bench.S mp3_names.txt
  cd ../pc_soc && make verilator ROM=cpu_smoke ROM_SRC=../fpu_bench/mp3_bench.S DEFINES="..." > log
  python3 ../fpu_bench/report.py log ../fpu_bench/mp3_names.txt"""
import sys
N = 40                                  # (report.py assumes 40)
# the decoder's body, register for register (16-bit addressing here: [bx + table] stands for [edi + ebx * 4 +
# table], [si + coef] for [ecx + esi * 4 + coef]); the stack holds 4 accumulators, the body pushes and pops 4
mp3 = ['fld     dword ptr [bx+0x2040]', 'fmul    dword ptr [si+0x3000]',
       'fld     dword ptr [bx+0x2840]', 'fmul    dword ptr [si+0x3000]',
       'fxch    st(1)', 'faddp   st(2), st', 'add     bx, 0x20', 'faddp   st(2), st', 'and     bx, 0x1FC',
       'fld     dword ptr [bx+0x2000]', 'fmul    dword ptr [si+0x300C]',
       'fld     dword ptr [bx+0x2800]', 'fmul    dword ptr [si+0x300C]',
       'fld     dword ptr [bx+0x2040]', 'fmul    dword ptr [si+0x3008]',
       'fld     dword ptr [bx+0x2840]', 'fmul    dword ptr [si+0x3008]',
       'fxch    st(3)', 'faddp   st(6), st', 'add     bx, 0x20', 'faddp   st(3), st', 'and     bx, 0x1FC',
       'faddp   st(5), st', 'faddp   st(2), st']
blocks = [
 ('empty loop',     []),
 ('add reg',        ['add     eax, ebx']),
 ('fld m32/fstp st0', ['fld     dword ptr [bx+0x2000]', 'fstp    st(0)']),
 ('fld st1/fstp st0', ['fld     st(1)', 'fstp    st(0)']),
 ('fmul m32',       ['fmul    dword ptr [si+0x3000]']),
 ('fmul st,st1',    ['fmul    st, st(1)']),
 ('fadd st1,st',    ['fadd    st(1), st']),
 ('fxch',           ['fxch    st(1)']),
 ('fld+fmul+faddp', ['fld     dword ptr [bx+0x2000]', 'fmul    dword ptr [si+0x3000]', 'faddp   st(1), st']),
 ('fst m32',        ['fst     dword ptr [0x2F00]'], ['fstp    st(0)', 'fld     dword ptr [0x7004]']),   # (ST0 an ordinary number again: the fmul blocks grew it past single range)
 ('fstp m32 + fld m32', ['fstp    dword ptr [0x2F00]', 'fld     dword ptr [0x7004]']),
 ('mp3 synthesis',  mp3),
 ('mp3, x87 only',  [b for b in mp3 if b.startswith('f')]),
]
hdr = open('fpu_bench.S').read().split('        # block:')[0]
# memory: 1.5f in the tables; the stack: pi, pi, 1.0000001, 1.0000001 - ordinary numbers all the way (zeros and
# ones take the FPU's fast special-value paths); the body's stack peaks at 8
init = ('        mov     di, 0x2000\n        mov     cx, 0x0C00\n        mov     eax, 0x3FC00000\n'
        '8:      mov     dword ptr [di], eax\n        add     di, 4\n        loop    8b\n'
        '        mov     dword ptr [0x7004], 0x3F800001\n'
        '        fninit\n        fld     dword ptr [0x7004]\n        fld     dword ptr [0x7004]\n        fldpi\n        fldpi\n'
        '        xor     bx, bx\n        xor     si, si\n')
out = [hdr.replace('        fninit\n        fld1\n        fld1\n        fld1\n', init)]
for i, blk in enumerate(blocks):
    name, body = blk[0], blk[1]
    out.append(''.join('        %s\n' % b for b in (blk[2] if len(blk) > 2 else [])))      # (setup, untimed)
    out.append('        # block: %s\n        mov     dx, 0x80\n        mov     al, %d\n        out     dx, al\n' % (name, i + 1))
    out.append('        mov     cx, %d\n        .p2align 4\n1:\n' % N)
    for _ in range(16):
        out.append(''.join('        %s\n' % b for b in body))
    out.append('        dec     cx\n        jnz     1b\n')
out.append('        mov     al, 0xEE\n        out     0x80, al\n        xor     al, al\n        mov     dx, SIM_PORT\n'
           '        out     dx, al\n9:      hlt\n        jmp     9b\n        .org    0xFFF0\n        ljmp    0xF000, _start\n'
           '        .org    0x10000\n')
open(sys.argv[1], 'w').write(''.join(out))
open(sys.argv[2], 'w').write('\n'.join('%s|%d' % (b[0], len(b[1])) for b in blocks) + '\n')
