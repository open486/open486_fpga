#!/usr/bin/env python3
"""Writes gen.c: runs each ALU operation natively on this x86 host (built with -m32) with
random operands and incoming flags, and prints test vectors for the cpu_alu testbench:
  op sz a b cnt flags_in result flags_out undefined_mask      (hex, EFLAGS layout)"""
OPS = ['add','or','adc','sbb','and','sub','xor','cmp','inc','dec','neg','not','rol','ror','rcl','rcr','shl','shr','sar',
       'shld','shrd','daa','das','aaa','aas','bt','bts','btr','btc','bsf','bsr','bswap']
SUF = {0: 'b', 1: 'w', 2: 'l'}; REG = {0: 'b', 1: 'w', 2: 'k'}
cases = []
for op_i, op in enumerate(OPS):
    for sz in (0, 1, 2):
        s, rr = SUF[sz], REG[sz]
        if op in ('shld', 'shrd', 'bt', 'bts', 'btr', 'btc', 'bsf', 'bsr') and sz == 0: continue
        if op in ('daa', 'das') and sz != 0: continue
        if op in ('aaa', 'aas') and sz != 1: continue
        if op == 'bswap' and sz != 2: continue
        pre = 'push %[fi]; popf; '
        post = '; pushf; pop %[fo]'
        if op in ('add','or','adc','sbb','and','sub','xor','cmp'):
            body = '%s%s %%%s[b], %%%s[r]' % (op, s, rr, rr)
            asm = 'asm volatile("%s%s%s" : [r]"+q"(r), [fo]"=&r"(f) : [b]"q"(b), [fi]"r"(fi) : "cc");' % (pre, body, post)
        elif op in ('inc','dec','neg','not'):
            asm = 'asm volatile("%s%s%s %%%s[r]%s" : [r]"+q"(r), [fo]"=&r"(f) : [fi]"r"(fi) : "cc");' % (pre, op, s, rr, post)
        elif op in ('rol','ror','rcl','rcr','shl','shr','sar'):
            asm = 'asm volatile("%s%s%s %%%%cl, %%%s[r]%s" : [r]"+q"(r), [fo]"=&r"(f) : "c"(c), [fi]"r"(fi) : "cc");' % (pre, op, s, rr, post)
        elif op in ('shld','shrd'):
            asm = 'asm volatile("%s%s%s %%%%cl, %%%s[b], %%%s[r]%s" : [r]"+r"(r), [fo]"=&r"(f) : [b]"r"(b), "c"(c), [fi]"r"(fi) : "cc");' % (pre, op, s, rr, rr, post)
        elif op in ('daa','das','aaa','aas'):
            asm = 'asm volatile("%s%s%s" : "+a"(r), [fo]"=&r"(f) : [fi]"r"(fi) : "cc");' % (pre, op, post)
        elif op in ('bt','bts','btr','btc'):
            asm = 'asm volatile("%s%s%s %%%s[b], %%%s[r]%s" : [r]"+r"(r), [fo]"=&r"(f) : [b]"r"(b), [fi]"r"(fi) : "cc");' % (pre, op, s, rr, rr, post)
        elif op in ('bsf','bsr'):
            asm = 'asm volatile("%s%s%s %%%s[b], %%%s[r]%s" : [r]"+r"(r), [fo]"=&r"(f) : [b]"r"(b), [fi]"r"(fi) : "cc");' % (pre, op, s, rr, rr, post)
        else:
            asm = 'asm volatile("%sbswap %%[r]%s" : [r]"+r"(r), [fo]"=&r"(f) : [fi]"r"(fi) : "cc");' % (pre, post)
        cases.append((op_i, op, sz, asm))
src = ['#include <stdio.h>', '#include <stdint.h>', '#include <stdlib.h>',
       'static uint32_t rnd(void){ return ((uint32_t)rand() << 17) ^ ((uint32_t)rand() << 3) ^ (uint32_t)rand(); }',
       'static uint32_t pick(void){ switch(rand() % 6){ case 0: return 0; case 1: return 0xFFFFFFFF; case 2: return 0x80000000u >> (rand() % 32);'
       ' case 3: return 0x7FFFFFFF; case 4: return rand() % 256; default: return rnd(); } }',
       'int main(void){ srand(7);',
       ' for(int it = 0; it < %d; it++){' % 400]
for op_i, op, sz, asm in cases:
    w = (8, 16, 32)[sz]
    src.append('  { uint32_t a = pick(), b = pick(), c = rand() % 32, fi = (rnd() & 0x8D5) | 2, f, r; (void)c;')
    if op in ('shl', 'shr', 'sar') and sz < 2: src.append('    c = rand() %% %d;' % w)          # (counts >= width: undefined)
    if op in ('shld', 'shrd') and sz == 1: src.append('    c = rand() % 16;')
    if op in ('bt', 'bts', 'btr', 'btc'): src.append('    b &= %d;' % (w - 1))
    if op in ('daa', 'das', 'aaa', 'aas'): src.append('    a &= 0xFFFF;')
    src.append('    r = a; %s' % asm)
    src.append('    printf("%d %d %%08x %%08x %%02x %%08x %%08x %%08x\\n", a, b, c, fi, r, f); }' % (op_i, sz))
src += [' }', ' return 0; }']
open('gen.c', 'w').write('\n'.join(src) + '\n')
print(len(cases), 'operation / size cases')
