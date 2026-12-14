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
        # block: add r32,r32
        mov     al, 2
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        add     eax, ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mov r32,r32
        mov     al, 3
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        mov     eax, ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: add indep regs
        mov     al, 4
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        add     eax, ebx
        add     edx, ebx
        add     esi, ebx
        add     edi, ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mov dep chain
        mov     al, 5
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        mov     eax, ebx
        mov     ebx, eax
        dec     ecx
        jnz     1b
        pop     ecx
        # block: lea dep chain
        mov     al, 6
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        lea     eax, [eax+1]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: add dep, no flag use
        mov     al, 7
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        add     eax, 1
        dec     ecx
        jnz     1b
        pop     ecx
        # block: add+mov mix
        mov     al, 8
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        add     eax, ebx
        mov     edx, esi
        dec     ecx
        jnz     1b
        pop     ecx
        # block: nop
        mov     al, 9
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        dec     ecx
        jnz     1b
        pop     ecx
        # block: inc r32
        mov     al, 10
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        inc     esi
        dec     ecx
        jnz     1b
        pop     ecx
        # block: lea r32,[r+r*2+d]
        mov     al, 11
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        lea     eax, [ebx+esi*2+8]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mov [m],r32
        mov     al, 12
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        mov     dword ptr [0x2010], eax
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mov r32,[m]
        mov     al, 13
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        mov     eax, dword ptr [0x2000]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: add r32,[m]
        mov     al, 14
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        add     eax, dword ptr [0x2000]
        dec     ecx
        jnz     1b
        pop     ecx
        # block: add [m],r32
        mov     al, 15
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        add     dword ptr [0x2010], eax
        dec     ecx
        jnz     1b
        pop     ecx
        # block: push/pop r32
        mov     al, 16
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        push    eax
        pop     edx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: call/ret near
        mov     al, 17
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jmp short
        mov     al, 18
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        jmp     7f
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: cmp+jcc not taken
        mov     al, 19
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        cmp     eax, eax
        jne     7f
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: cmp+jcc taken fwd
        mov     al, 20
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        cmp     eax, eax
        je      7f
        nop
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jcc taken back x4
        mov     al, 21
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        mov     edx, 4
        7:      dec     edx
        jnz     7b
        dec     ecx
        jnz     1b
        pop     ecx
        # block: ret only (call+ret-call)
        mov     al, 22
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        call    7f
        jmp     8f
        7:      ret
        8:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: shl r32,imm
        mov     al, 23
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        shl     eax, 3
        dec     ecx
        jnz     1b
        pop     ecx
        # block: shl r32,cl
        mov     al, 24
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        shl     eax, cl
        dec     ecx
        jnz     1b
        pop     ecx
        # block: movzx r32,r8
        mov     al, 25
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        movzx   eax, bl
        dec     ecx
        jnz     1b
        pop     ecx
        # block: xchg r32,r32
        mov     al, 26
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        xchg    eax, edx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: imul r32,r32
        mov     al, 27
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        imul    eax, ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mul r32
        mov     al, 28
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        mul     ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: div r32
        mov     al, 29
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        xor     edx, edx
        mov     eax, 1000000
        div     ebx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: lodsb
        mov     al, 30
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        lodsb
        dec     ecx
        jnz     1b
        pop     ecx
        # block: rep movsd x64
        mov     al, 31
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsd
        pop     ecx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: rep stosd x64
        mov     al, 32
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        push    ecx
        mov     ecx, 64
        mov     edi, 0x4000
        rep     stosd
        pop     ecx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: rep movsb x256
        mov     al, 33
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        push    ecx
        mov     ecx, 256
        mov     esi, 0x3000
        mov     edi, 0x4000
        rep     movsb
        pop     ecx
        dec     ecx
        jnz     1b
        pop     ecx
        # block: mov ds,r16
        mov     al, 34
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        mov     ds, ax
        dec     ecx
        jnz     1b
        pop     ecx
        # block: pushf/popf
        mov     al, 35
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        pushf
        popf
        dec     ecx
        jnz     1b
        pop     ecx
        # block: in al,imm (0x61)
        mov     al, 36
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        in      al, 0x61
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jmp r32 (+mov)
        mov     al, 37
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        mov     edx, offset 7f + 0xF0000
        jmp     edx
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jmp [m] (+mov [m])
        mov     al, 38
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        mov     dword ptr [0x2020], offset 7f + 0xF0000
        jmp     dword ptr [0x2020]
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jmp short, 1 per 8 bytes
        mov     al, 39
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        jmp     7f
        .byte   0x90, 0x90, 0x90, 0x90, 0x90, 0x90
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: jmp short +2 (skips 2 nops)
        mov     al, 40
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        jmp     7f
        nop
        nop
        7:
        dec     ecx
        jnz     1b
        pop     ecx
        # block: call r32/ret (+mov,jmp)
        mov     al, 41
        out     0x80, al
        mov     ax, 0x10
        mov     esi, 0x3000
        mov     edi, 0x4000
        mov     ebx, 7
        push    ecx
        mov     ecx, 20
        .p2align 4
1:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
        mov     edx, offset 7f + 0xF0000
        call    edx
        jmp     8f
        7:      ret
        8:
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
