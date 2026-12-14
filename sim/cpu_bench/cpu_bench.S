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
        # block: empty loop
        mov     al, 1
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
        .p2align 4
1:
        dec     cx
        jnz     1b
        pop     cx
        # block: add r32,r32
        mov     al, 2
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: mov r32,r32
        mov     al, 3
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: add indep regs
        mov     al, 4
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: mov dep chain
        mov     al, 5
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: lea dep chain
        mov     al, 6
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: add dep, no flag use
        mov     al, 7
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: add+mov mix
        mov     al, 8
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: nop
        mov     al, 9
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: inc r32
        mov     al, 10
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: lea r32,[r+r*2+d]
        mov     al, 11
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: mov [m],r32
        mov     al, 12
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: mov r32,[m]
        mov     al, 13
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: add r32,[m]
        mov     al, 14
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: add [m],r32
        mov     al, 15
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: push/pop r32
        mov     al, 16
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: call/ret near
        mov     al, 17
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: jmp short
        mov     al, 18
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: cmp+jcc not taken
        mov     al, 19
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: shl r32,imm
        mov     al, 20
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: shl r32,cl
        mov     al, 21
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: movzx r32,r8
        mov     al, 22
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: xchg r32,r32
        mov     al, 23
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: imul r32,r32
        mov     al, 24
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: mul r32
        mov     al, 25
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: div r32
        mov     al, 26
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: lodsb
        mov     al, 27
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: rep movsd x64
        mov     al, 28
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
        .p2align 4
1:
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        push    cx
        mov     cx, 64
        mov     si, 0x3000
        mov     di, 0x4000
        rep     movsd
        pop     cx
        dec     cx
        jnz     1b
        pop     cx
        # block: rep stosd x64
        mov     al, 29
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
        .p2align 4
1:
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        push    cx
        mov     cx, 64
        mov     di, 0x4000
        rep     stosd
        pop     cx
        dec     cx
        jnz     1b
        pop     cx
        # block: mov ds,r16
        mov     al, 30
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: pushf/popf
        mov     al, 31
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        # block: in al,imm (0x61)
        mov     al, 32
        out     0x80, al
        xor     ax, ax
        mov     ebx, 7
        push    cx
        mov     cx, 20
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
        dec     cx
        jnz     1b
        pop     cx
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
