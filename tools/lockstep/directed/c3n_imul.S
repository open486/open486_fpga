# Core 3 (new) step 1: IMUL r, r/m, imm and IMUL r, r/m (16 / 32 bits, registers and memory; overflow CF / OF), the prologue's LCG loop.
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
        mov     eax, 1
        mov     ecx, 100
1:      imul    eax, eax, 1103515245
        add     eax, 12345
        dec     ecx
        jnz     1b
        mov     ebx, -7
        mov     edx, 9
        imul    edx, ebx
        imul    esi, ebx, 1000
        imul    edi, edx, -3
        mov     ebp, 0x10000
        imul    ebp, ebp
        mov     ax, 300
        imul    ax, ax, 300
        mov     bx, -2
        imul    bx, ax
        mov     edi, 0x23100
        mov     dword ptr [edi], 12345
        imul    eax, [edi]
        imul    ecx, [edi], 7
        imul    dx, word ptr [edi], 3
        mov     eax, 0x7fffffff
        imul    eax, eax, 2
        mov     ebx, 0x40000000
        imul    ebx, ebx, 2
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
