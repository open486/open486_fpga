# Core 3 step 4: branch prediction throughput. Timed loops (post codes 30-38 stamp the cycle count): loop overhead,
# forward JMP in a loop, CALL / RET, nested CALL / RET, indirect JMP, alternating Jcc (mispredicts), never-taken Jcc,
# a JMP chain over lines, a loop of 4 taken branches. cycles / iteration = section cycles / iterations.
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

        mov     al, 0x30
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
30:     dec     ecx
        jnz     30b
        mov     al, 0x31
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
31:     add     eax, 1
        jmp     1f
        .p2align 4
1:      add     ebx, 2
        dec     ecx
        jnz     31b
        mov     al, 0x32
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
32:     call    f1
        dec     ecx
        jnz     32b
        mov     al, 0x33
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
33:     call    f2
        dec     ecx
        jnz     33b
        mov     al, 0x34
        out     0x80, al
        mov     ecx, 1000
        .byte   0xBA                    # mov edx, imm32
        .long   0xF0000 + 2f
        .p2align 4
34:     jmp     edx
        .p2align 4
2:      add     eax, 3
        dec     ecx
        jnz     34b
        mov     al, 0x35
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
35:     test    cl, 1
        jz      3f
        add     eax, 1
3:      dec     ecx
        jnz     35b
        mov     al, 0x36
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
36:     test    ecx, 0x40000000
        jnz     4f
        add     eax, 1
4:      dec     ecx
        jnz     36b
        mov     al, 0x37
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
37:     jmp     5f
        .p2align 5
5:      jmp     6f
        .p2align 5
6:      jmp     7f
        .p2align 5
7:      dec     ecx
        jnz     37b
        mov     al, 0x38
        out     0x80, al
        mov     ecx, 1000
        .p2align 4
38:     add     eax, 1
        add     ebx, 1
        add     edx, 1
        add     esi, 1
        add     edi, 1
        add     ebp, 1
        add     eax, 2
        add     ebx, 2
        dec     ecx
        jnz     38b
        mov     al, 0x39
        out     0x80, al
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 4
f1:     add     eax, 1
        ret
        .p2align 4
f2:     add     ebx, 1
        call    f1
        add     ebx, 2
        ret
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
