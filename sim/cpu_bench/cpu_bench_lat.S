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
        mov     ds, ax
        mov     es, ax
        mov     ebx, 7
        mov     cl, 3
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
        mov     ebx, 7
        mov     cl, 3
        # block: warm 32 KB into L2
        mov al, 1
        out 0x80, al
        mov esi, 0x20000
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        add esi, 16
        dec ecx
        jnz 1b
        # block: L1 hit, dependent
        mov al, 2
        out 0x80, al
        mov esi, 0x20000
        mov dword ptr [esi], 0
        mov ecx, 512
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        add esi, eax
        dec ecx
        jnz 1b
        # block: L2 hit, word 0 of the line, dependent
        mov al, 3
        out 0x80, al
        mov esi, 0x20000
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+16]
        dec ecx
        jnz 1b
        # block: L2 hit, word 1 of the line, dependent
        mov al, 4
        out 0x80, al
        mov esi, 0x20004
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+16]
        dec ecx
        jnz 1b
        # block: L2 hit, word 2 of the line, dependent
        mov al, 5
        out 0x80, al
        mov esi, 0x20008
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+16]
        dec ecx
        jnz 1b
        # block: L2 hit, word 3 of the line, dependent
        mov al, 6
        out 0x80, al
        mov esi, 0x2000c
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+16]
        dec ecx
        jnz 1b
        # block: L2 hit, all 4 words in order
        mov al, 7
        out 0x80, al
        mov esi, 0x20000
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        mov edx, [esi+4]
        mov ebx, [esi+8]
        mov ebp, [esi+12]
        add esi, 16
        dec ecx
        jnz 1b
        # block: rep movsd 32 KB, both in L2
        mov al, 8
        out 0x80, al
        mov esi, 0x20000
        mov edi, 0x28000
        mov ecx, 1
        .p2align 4
1:
        push ecx
        mov ecx, 8192
        rep movsd
        pop ecx
        dec ecx
        jnz 1b
        # block: rep movsd again
        mov al, 9
        out 0x80, al
        mov esi, 0x20000
        mov edi, 0x28000
        mov ecx, 1
        .p2align 4
1:
        push ecx
        mov ecx, 8192
        rep movsd
        pop ecx
        dec ecx
        jnz 1b
        # block: rep movsd 1 KB, L1 hits (4x)
        mov al, 10
        out 0x80, al
        mov ebx, 0
        mov ecx, 4
        .p2align 4
1:
        mov esi, 0x20000
        mov edi, 0x28000
        push ecx
        mov ecx, 256
        rep movsd
        pop ecx
        dec ecx
        jnz 1b
        # block: DDR miss, new 4 KB rows
        mov al, 11
        out 0x80, al
        mov esi, 0x100000
        mov ecx, 256
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+0x1010]
        dec ecx
        jnz 1b
        # block: DDR miss, sequential lines
        mov al, 12
        out 0x80, al
        mov esi, 0x300000
        mov ecx, 2048
        .p2align 4
1:
        mov eax, [esi]
        and eax, 0
        lea esi, [esi+eax+16]
        dec ecx
        jnz 1b
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
