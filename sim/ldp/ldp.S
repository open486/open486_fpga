# load timing probe: 8 independent loads per iteration
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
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
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebx, 0x2000
        mov     ecx, 40
        .p2align 4
1:      mov     eax, [ebx]
        mov     edx, [ebx+4]
        mov     esi, [ebx+8]
        mov     edi, [ebx+12]
        mov     eax, [ebx+16]
        mov     edx, [ebx+20]
        mov     esi, [ebx+24]
        mov     edi, [ebx+28]
        dec     ecx
        jnz     1b
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
