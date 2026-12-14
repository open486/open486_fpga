# Core 3 (new) step 1: throughput. Ten timed loops of 100 iterations, 32 instructions a body (post codes 10-19 stamp\nthe cycle count): loop overhead alone, loads, stores, add r,[m], push, pop, register ALU, taken JMP, store then\nload of the same address, load + store mixed. CPI = (cycles - loop overhead) / 3200.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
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
        mov     esi, 0x30000
        mov     edi, 0x31000
        xor     eax, eax
        xor     ebx, ebx
        xor     edx, edx
        xor     ebp, ebp
        mov     al, 0x10
        out     0x80, al
        mov     ecx, 100
        .p2align 4
16:
        dec     ecx
        jnz     16b
        mov     al, 0x11
        out     0x80, al
        mov     ecx, 100
        .p2align 4
17:
        mov     eax, [esi+0]
        mov     ebx, [esi+4]
        mov     edx, [esi+8]
        mov     ebp, [esi+12]
        mov     eax, [esi+16]
        mov     ebx, [esi+20]
        mov     edx, [esi+24]
        mov     ebp, [esi+28]
        mov     eax, [esi+32]
        mov     ebx, [esi+36]
        mov     edx, [esi+40]
        mov     ebp, [esi+44]
        mov     eax, [esi+48]
        mov     ebx, [esi+52]
        mov     edx, [esi+56]
        mov     ebp, [esi+60]
        mov     eax, [esi+64]
        mov     ebx, [esi+68]
        mov     edx, [esi+72]
        mov     ebp, [esi+76]
        mov     eax, [esi+80]
        mov     ebx, [esi+84]
        mov     edx, [esi+88]
        mov     ebp, [esi+92]
        mov     eax, [esi+96]
        mov     ebx, [esi+100]
        mov     edx, [esi+104]
        mov     ebp, [esi+108]
        mov     eax, [esi+112]
        mov     ebx, [esi+116]
        mov     edx, [esi+120]
        mov     ebp, [esi+124]
        dec     ecx
        jnz     17b
        mov     al, 0x12
        out     0x80, al
        mov     ecx, 100
        .p2align 4
18:
        mov     [edi+0], eax
        mov     [edi+4], ebx
        mov     [edi+8], edx
        mov     [edi+12], ebp
        mov     [edi+16], eax
        mov     [edi+20], ebx
        mov     [edi+24], edx
        mov     [edi+28], ebp
        mov     [edi+32], eax
        mov     [edi+36], ebx
        mov     [edi+40], edx
        mov     [edi+44], ebp
        mov     [edi+48], eax
        mov     [edi+52], ebx
        mov     [edi+56], edx
        mov     [edi+60], ebp
        mov     [edi+64], eax
        mov     [edi+68], ebx
        mov     [edi+72], edx
        mov     [edi+76], ebp
        mov     [edi+80], eax
        mov     [edi+84], ebx
        mov     [edi+88], edx
        mov     [edi+92], ebp
        mov     [edi+96], eax
        mov     [edi+100], ebx
        mov     [edi+104], edx
        mov     [edi+108], ebp
        mov     [edi+112], eax
        mov     [edi+116], ebx
        mov     [edi+120], edx
        mov     [edi+124], ebp
        dec     ecx
        jnz     18b
        mov     al, 0x13
        out     0x80, al
        mov     ecx, 100
        .p2align 4
19:
        add     eax, [esi+0]
        add     ebx, [esi+4]
        add     edx, [esi+8]
        add     ebp, [esi+12]
        add     eax, [esi+16]
        add     ebx, [esi+20]
        add     edx, [esi+24]
        add     ebp, [esi+28]
        add     eax, [esi+32]
        add     ebx, [esi+36]
        add     edx, [esi+40]
        add     ebp, [esi+44]
        add     eax, [esi+48]
        add     ebx, [esi+52]
        add     edx, [esi+56]
        add     ebp, [esi+60]
        add     eax, [esi+64]
        add     ebx, [esi+68]
        add     edx, [esi+72]
        add     ebp, [esi+76]
        add     eax, [esi+80]
        add     ebx, [esi+84]
        add     edx, [esi+88]
        add     ebp, [esi+92]
        add     eax, [esi+96]
        add     ebx, [esi+100]
        add     edx, [esi+104]
        add     ebp, [esi+108]
        add     eax, [esi+112]
        add     ebx, [esi+116]
        add     edx, [esi+120]
        add     ebp, [esi+124]
        dec     ecx
        jnz     19b
        mov     al, 0x14
        out     0x80, al
        mov     ecx, 100
        .p2align 4
20:
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        push    eax
        push    ebx
        push    edx
        push    ebp
        add     esp, 128
        dec     ecx
        jnz     20b
        mov     al, 0x15
        out     0x80, al
        mov     ecx, 100
        .p2align 4
21:
        sub     esp, 128
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        pop     eax
        pop     ebx
        pop     edx
        pop     ebp
        dec     ecx
        jnz     21b
        mov     al, 0x16
        out     0x80, al
        mov     ecx, 100
        .p2align 4
22:
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        add     eax, ebx
        xor     ebx, edx
        sub     edx, ebp
        or     ebp, eax
        dec     ecx
        jnz     22b
        mov     al, 0x17
        out     0x80, al
        mov     ecx, 100
        .p2align 4
23:
        jmp     100f
100:
        jmp     101f
101:
        jmp     102f
102:
        jmp     103f
103:
        jmp     104f
104:
        jmp     105f
105:
        jmp     106f
106:
        jmp     107f
107:
        jmp     108f
108:
        jmp     109f
109:
        jmp     110f
110:
        jmp     111f
111:
        jmp     112f
112:
        jmp     113f
113:
        jmp     114f
114:
        jmp     115f
115:
        jmp     116f
116:
        jmp     117f
117:
        jmp     118f
118:
        jmp     119f
119:
        jmp     120f
120:
        jmp     121f
121:
        jmp     122f
122:
        jmp     123f
123:
        jmp     124f
124:
        jmp     125f
125:
        jmp     126f
126:
        jmp     127f
127:
        jmp     128f
128:
        jmp     129f
129:
        jmp     130f
130:
        jmp     131f
131:
        dec     ecx
        jnz     23b
        mov     al, 0x18
        out     0x80, al
        mov     ecx, 100
        .p2align 4
24:
        mov     [edi+0], eax
        mov     ebx, [edi+0]
        mov     [edi+4], eax
        mov     ebx, [edi+4]
        mov     [edi+8], eax
        mov     ebx, [edi+8]
        mov     [edi+12], eax
        mov     ebx, [edi+12]
        mov     [edi+16], eax
        mov     ebx, [edi+16]
        mov     [edi+20], eax
        mov     ebx, [edi+20]
        mov     [edi+24], eax
        mov     ebx, [edi+24]
        mov     [edi+28], eax
        mov     ebx, [edi+28]
        mov     [edi+32], eax
        mov     ebx, [edi+32]
        mov     [edi+36], eax
        mov     ebx, [edi+36]
        mov     [edi+40], eax
        mov     ebx, [edi+40]
        mov     [edi+44], eax
        mov     ebx, [edi+44]
        mov     [edi+48], eax
        mov     ebx, [edi+48]
        mov     [edi+52], eax
        mov     ebx, [edi+52]
        mov     [edi+56], eax
        mov     ebx, [edi+56]
        mov     [edi+60], eax
        mov     ebx, [edi+60]
        dec     ecx
        jnz     24b
        mov     al, 0x19
        out     0x80, al
        mov     ecx, 100
        .p2align 4
25:
        mov     eax, [esi+0]
        mov     [edi+0], edx
        mov     ebx, [esi+4]
        mov     [edi+4], ebp
        mov     edx, [esi+8]
        mov     [edi+8], eax
        mov     ebp, [esi+12]
        mov     [edi+12], ebx
        mov     eax, [esi+16]
        mov     [edi+16], edx
        mov     ebx, [esi+20]
        mov     [edi+20], ebp
        mov     edx, [esi+24]
        mov     [edi+24], eax
        mov     ebp, [esi+28]
        mov     [edi+28], ebx
        mov     eax, [esi+32]
        mov     [edi+32], edx
        mov     ebx, [esi+36]
        mov     [edi+36], ebp
        mov     edx, [esi+40]
        mov     [edi+40], eax
        mov     ebp, [esi+44]
        mov     [edi+44], ebx
        mov     eax, [esi+48]
        mov     [edi+48], edx
        mov     ebx, [esi+52]
        mov     [edi+52], ebp
        mov     edx, [esi+56]
        mov     [edi+56], eax
        mov     ebp, [esi+60]
        mov     [edi+60], ebx
        dec     ecx
        jnz     25b
        mov     al, 0x1f
        out     0x80, al
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
