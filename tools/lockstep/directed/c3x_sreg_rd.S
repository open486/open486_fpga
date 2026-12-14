# Core 3 (gdifix): a segment register read right after it was loaded - PUSH sreg / MOV r/m, sreg / MOV r, sreg take
# the selector at D2; MOV / POP / LDS / LES / LFS / LGS / LSS write it at W. Every pairing, back to back and one
# instruction apart, 16- and 32-bit operand sizes, register and memory destinations; the values are summed in EBP.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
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
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0x00CF92000000FFFF              # 18 data32 (another selector)
        .quad   0x00CF92000000FFFF              # 20
        .quad   0x00CF92000000FFFF              # 28
gdtr:   .word   47
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        xor     ebp, ebp
        mov     dword ptr [0x8000], 0x6000
        mov     word ptr [0x8004], 0x18
        mov     dword ptr [0x8008], 0x6000
        mov     word ptr [0x800C], 0x20
        mov     ecx, 4
        .irp    S, ds, es, fs, gs
        mov     ax, 0x18
        mov     \S, ax
        push    \S
        pop     ebx
        add     ebp, ebx
        mov     ax, 0x20
        mov     \S, ax
        mov     word ptr [0x8100], \S
        add     bp, [0x8100]
        mov     ax, 0x28
        mov     \S, ax
        mov     ebx, \S
        add     ebp, ebx
        mov     ax, 0x18
        mov     \S, ax
        nop
        pushw   \S
        pop     bx
        add     bp, bx
        push    0x20
        pop     \S
        push    \S
        pop     ebx
        add     ebp, ebx
        push    0x28
        pop     \S
        mov     word ptr [0x8102], \S
        add     bp, [0x8102]
        .endr
        lds     ebx, [0x8000]
        push    ds
        pop     eax
        add     ebp, eax
        les     ebx, [0x8008]
        mov     ax, es
        add     bp, ax
        lfs     ebx, [0x8000]
        mov     [0x8104], fs
        add     bp, [0x8104]
        lgs     ebx, [0x8008]
        push    gs
        pop     eax
        add     ebp, eax
        lss     esp, [0x8000]
        push    ss
        pop     eax
        add     ebp, eax
        lss     esp, [0x8008]
        mov     [0x8106], ss
        add     bp, [0x8106]
        mov     ax, 0x10
        mov     ss, ax
        push    ss
        pop     eax
        add     ebp, eax
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     eax, ebp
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
