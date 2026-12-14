# Core 3 (new) step 1: CLC STC CMC CLD STD CLI STI, NOP, OUT (immediate port, DX), SETcc to memory, a store / load loop.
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
        stc
        cmc
        cmc
        clc
        std
        cld
        mov     eax, 0x5a
        out     0x80, al
        mov     dx, 0x80
        out     dx, al
        mov     ax, 0x1234
        out     dx, ax
        nop
        sti
        cli
        mov     eax, 0xffffffff
        add     eax, 1
        setc    bl
        sbb     ecx, ecx
        mov     edi, 0x23200
        mov     [edi], ecx
        setnc   byte ptr [edi+1]
        mov     edx, [edi]
        xor     eax, eax
        mov     ebx, 0x23300
        mov     ecx, 50
1:      mov     [ebx+ecx*4], ecx
        add     eax, [ebx+ecx*4]
        dec     ecx
        jnz     1b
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
