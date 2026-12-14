# Core 3 (new) step 1: Jcc (every condition, taken and not, rel8 and rel32), JMP rel8 / rel32 / register / memory, loops, SETcc.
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
        mov     eax, 5
        mov     ebx, 7
        cmp     eax, ebx
        jo      1f
        jno     1f
        nop
1:      jb      2f
        nop
2:      jae     3f
        jbe     3f
        nop
3:      ja      4f
        jz      4f
        jnz     4f
        nop
4:      js      5f
        jns     5f
        nop
5:      jp      6f
        jnp     6f
        nop
6:      jl      7f
        nop
7:      jge     8f
        jle     8f
        nop
8:      jg      9f
        mov     ecx, 3
9:      cmp     ebx, eax
        jg      10f
        nop
10:     mov     edx, 0x7fffffff
        add     edx, 1
        jo      11f
        nop
11:     jmp     12f
        .rept 200
        nop
        .endr
12:     mov     esi, offset 13f + 0xF0000
        jmp     esi
        nop
13:     mov     edi, 0x22000
        mov     dword ptr [edi], offset 14f + 0xF0000
        jmp     dword ptr [edi]
        nop
14:     mov     ecx, 10
        xor     eax, eax
15:     add     eax, ecx
        dec     ecx
        jnz     15b
        mov     ecx, 4
16:     sub     eax, 1
        cmp     ecx, 2
        je      17f
        dec     ecx
        jmp     16b
17:     sete    bl
        setne   bh
        setl    cl
        setg    ch
        setb    dl
        seta    dh
        mov     edi, 0x22010
        setz    byte ptr [edi]
        setnz   byte ptr [edi+1]
        mov     eax, [edi]
        .byte   0x0f, 0x84
        .long   18f - 19f
19:     nop
        .byte   0x0f, 0x85
        .long   18f - 20f
20:     nop
18:     nop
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
