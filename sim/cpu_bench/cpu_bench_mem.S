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
        # block: empty loop
        mov     al, 1
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: LFB store (uncached)
        mov     al, 2
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     edi, 0xE0000000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        mov     dword ptr [edi], eax
        add     edi, 4
        dec     ecx
        jnz     1b
        pop     ecx
        # block: LFB rep stosd x64
        mov     al, 3
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     edi, 0xE0010000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     stosd
        pop     ecx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: LFB load (uncached)
        mov     al, 4
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     esi, 0xE0020000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        mov     eax, dword ptr [esi]
        add     esi, 4
        dec     ecx
        jnz     1b
        pop     ecx
        # block: RAM load, new line
        mov     al, 5
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     esi, 0x00100000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        mov     eax, dword ptr [esi]
        add     esi, 32
        dec     ecx
        jnz     1b
        pop     ecx
        # block: RAM store, new line
        mov     al, 6
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     edi, 0x00180000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        mov     dword ptr [edi], eax
        add     edi, 32
        dec     ecx
        jnz     1b
        pop     ecx
        # block: RAM rep movsd x64 new
        mov     al, 7
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     esi, 0x00200000
        mov     edi, 0x00280000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        rep     movsd
        pop     ecx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: RAM load, same line
        mov     al, 8
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     esi, 0x00300000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        mov     eax, dword ptr [esi]
        dec     ecx
        jnz     1b
        pop     ecx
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
