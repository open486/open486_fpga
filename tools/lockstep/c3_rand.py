# Core 3 step 1: random programs of the step-1 instruction set (body only; tools/lockstep/c3_mk.py wraps it).
# python3 c3_rand.py SEED COUNT BODY.txt; python3 c3_mk.py OUT.S "comment" BODY.txt; DEFINES=CORE3 tools/lockstep/run.sh OUT.S pm32
# random step-1 programs for core 3: ALU / MOV / MOVZX / LEA / memory / stack / shifts / IMUL / short Jcc
import random, sys
seed, n, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
R = random.Random(seed)
r32 = ['eax','ebx','ecx','edx','esi','ebp']       # edi = data base, esp = stack
r16 = ['ax','bx','cx','dx','si','bp']
r8  = ['al','ah','bl','bh','cl','ch','dl','dh']
alu = ['add','or','adc','sbb','and','sub','xor','cmp','test']
sh  = ['shl','shr','sar','rol','ror','rcl','rcr']
cc  = ['jo','jno','jb','jae','je','jne','jbe','ja','js','jns','jp','jnp','jl','jge','jle','jg']
def m(sz):
    p = {1:'byte',2:'word',4:'dword'}[sz]
    k = R.choice(['[edi+%d]' % R.randrange(0, 120), '[edi+esi*1+%d]', '[edi+%d]' % (R.randrange(0, 30) * 4)])
    if '%d' in k: k = '[edi+%d]' % R.randrange(0, 120)
    return '%s ptr %s' % (p, k)
def reg(sz): return R.choice({1:r8,2:r16,4:r32}[sz])
def imm(sz): return str(R.choice([0, 1, 0x7f, 0x80, 0xff, R.randrange(1 << (8*sz))]))
L = ['        mov     edi, 0x70000', '        mov     esi, 0']
for i in range(32): L.append('        mov     dword ptr [edi+%d], 0x%08x' % (i*4, R.randrange(1 << 32)))
for r in r32: L.append('        mov     %s, 0x%08x' % (r, R.randrange(1 << 32)))
lab = 0; depth = 0
for i in range(n):
    sz = R.choice([1,2,4,4,4])
    t = R.randrange(20)
    if t < 4:   L.append('        %s %s, %s' % (R.choice(alu), reg(sz), R.choice([reg(sz), imm(sz), m(sz)])))
    elif t < 6: L.append('        %s %s, %s' % (R.choice(alu[:8]), m(sz), R.choice([reg(sz), imm(sz)])))
    elif t < 8: L.append('        mov     %s, %s' % (reg(sz), R.choice([reg(sz), imm(sz), m(sz)])))
    elif t < 9: L.append('        mov     %s, %s' % (m(sz), R.choice([reg(sz), imm(sz)])))
    elif t < 10: L.append('        %s %s' % (R.choice(['inc','dec','neg','not']), R.choice([reg(sz), m(sz)])))
    elif t < 11:
        d = R.choice(r32)
        L.append('        %s %s, %s' % (R.choice(['movzx','movsx']), d, R.choice([reg(1), reg(2), m(1), m(2)])))
    elif t < 12:
        L.append('        %s %s, %s' % (R.choice(sh), R.choice([reg(sz), m(sz)]), R.choice(['1', 'cl', str(R.randrange(32))])))
        L.append('        cmp     %s, %s' % (R.choice(r32), imm(4)))     # (flags a shift leaves undefined)
    elif t < 13:
        s = R.choice([2,4]); L.append('        imul    %s, %s, %s' % (reg(s), R.choice([reg(s), m(s)]), imm(min(s, 2))))
        L.append('        cmp     %s, %s' % (R.choice(r32), imm(4)))
    elif t < 14:
        L.append('        imul    %s, %s' % (R.choice(r32), R.choice(r32 + [m(4)])))
        L.append('        cmp     %s, %s' % (R.choice(r32), imm(4)))
    elif t < 15: L.append('        lea     %s, [%s+%s*%d+%d]' % (R.choice(r32), R.choice(r32 + ['edi']), R.choice(r32), R.choice([1,2,4,8]), R.randrange(-200, 200)))
    elif t < 17:
        if depth < 6 and R.random() < 0.6:
            L.append('        push    %s' % R.choice(r32 + ['dword ptr 5'] if False else r32 + [str(R.randrange(1 << 16))])); depth += 1
        elif depth > 0:
            L.append('        pop     %s' % R.choice(r32)); depth -= 1
    elif t < 18:
        lab += 1; L.append('        %s     9%d f' % (R.choice(cc), lab)); L.append('        %s %s, %s' % (R.choice(alu), reg(4), imm(4))); L.append('9%d:' % lab)
    elif t < 19: L.append('        %s' % R.choice(['clc','stc','cmc','nop']))
    else: L.append('        set%s %s' % (R.choice(cc)[1:], R.choice([reg(1), m(1)])))
while depth > 0: L.append('        pop     eax'); depth -= 1
L.append('        mov     eax, [edi]')
for i in range(0, 128, 4): L.append('        add     eax, [edi+%d]' % i)
open(out, 'w').write('\n'.join(L).replace('9%d f', '9%d f').replace(' f\n', 'f\n') + '\n')
