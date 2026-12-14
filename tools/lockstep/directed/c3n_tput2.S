# Core 3 (new) step 2: throughput of microcoded instructions (post codes 20-28 stamp the cycles): 20 x REP MOVSD of 256 dwords, 20 x REP STOSD 256, 20 x REP MOVSB 256, 100 x 32 LODSD, 100 x 32 XCHG r, r, 100 x 32 MUL r32, 100 x 16 PUSH [m] / POP [m], 20 x REPNE SCASD 256.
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
        mov     ebx, 0x30000
        xor     eax, eax
        mov     al, 0x20
        out     0x80, al
        mov     ebp, 20
1:      mov     esi, 0x30000
        mov     edi, 0x31000
        mov     ecx, 256
        rep movsd
        dec     ebp
        jnz     1b
        mov     al, 0x21
        out     0x80, al
        mov     ebp, 20
2:      mov     edi, 0x31000
        mov     ecx, 256
        rep stosd
        dec     ebp
        jnz     2b
        mov     al, 0x22
        out     0x80, al
        mov     ebp, 20
3:      mov     esi, 0x30000
        mov     edi, 0x32000
        mov     ecx, 256
        rep movsb
        dec     ebp
        jnz     3b
        mov     al, 0x23
        out     0x80, al
        mov     ebp, 100
        .p2align 4
4:      mov     esi, 0x30000
        .rept 32
        lodsd
        .endr
        dec     ebp
        jnz     4b
        mov     al, 0x24
        out     0x80, al
        mov     ebp, 100
        .p2align 4
5:
        .rept 32
        xchg    eax, edx
        .endr
        dec     ebp
        jnz     5b
        mov     al, 0x25
        out     0x80, al
        mov     ebp, 100
        mov     ecx, 3
        .p2align 4
6:
        .rept 32
        mul     ecx
        .endr
        dec     ebp
        jnz     6b
        mov     al, 0x26
        out     0x80, al
        mov     ebp, 100
        .p2align 4
7:
        .rept 16
        push    dword ptr [ebx]
        pop     dword ptr [ebx+4]
        .endr
        dec     ebp
        jnz     7b
        mov     al, 0x27
        out     0x80, al
        mov     ebp, 20
        mov     eax, 0x12345678
8:      mov     edi, 0x31000
        mov     ecx, 256
        repne scasd
        dec     ebp
        jnz     8b
        mov     al, 0x28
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
