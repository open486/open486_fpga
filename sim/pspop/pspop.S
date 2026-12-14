# push/pop timing probe (32-bit PM): 200 x (push eax; pop edx), then a call/ret pair loop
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
        mov     ecx, 40
        .p2align 4
1:      push    eax
        pop     edx
        push    ebx
        pop     esi
        push    eax
        push    ebx
        pop     esi
        pop     edx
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
