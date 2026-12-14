# Core 3 cycle work (after step 4): sections stamped by post codes 40-4b (20 iterations each): dense CALL / JMP / RET
# (three jumps in 8 bytes), JMP over two NOPs, store then load, ADD [m], r chains, PUSH / POP, XCHG r32 (and 16 / 8-bit
# ones), MUL r32, partial store / load overlaps, LEA chains, alternating Jcc, loops of short REP MOVSD / STOSD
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
        mov     esi, 0x30000
        mov     edi, 0x31000
        xor     eax, eax
        xor     ebx, ebx
        xor     edx, edx
        xor     ebp, ebp
        mov     al, 0x40
        out     0x80, al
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
        mov     al, 0x41
        out     0x80, al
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
        mov     al, 0x42
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        mov     [edi+0], eax
        mov     ebx, [edi+0]
        add     eax, ebx
        mov     [edi+4], eax
        mov     ebx, [edi+4]
        add     eax, ebx
        mov     [edi+8], eax
        mov     ebx, [edi+8]
        add     eax, ebx
        mov     [edi+12], eax
        mov     ebx, [edi+12]
        add     eax, ebx
        mov     [edi+16], eax
        mov     ebx, [edi+16]
        add     eax, ebx
        mov     [edi+20], eax
        mov     ebx, [edi+20]
        add     eax, ebx
        mov     [edi+24], eax
        mov     ebx, [edi+24]
        add     eax, ebx
        mov     [edi+28], eax
        mov     ebx, [edi+28]
        add     eax, ebx
        mov     [edi+32], eax
        mov     ebx, [edi+32]
        add     eax, ebx
        mov     [edi+36], eax
        mov     ebx, [edi+36]
        add     eax, ebx
        mov     [edi+40], eax
        mov     ebx, [edi+40]
        add     eax, ebx
        mov     [edi+44], eax
        mov     ebx, [edi+44]
        add     eax, ebx
        dec     ecx
        jnz     1b
        mov     al, 0x43
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     [edi+64], eax
        add     eax, [edi+64]
        sub     [edi+68], eax
        mov     edx, [edi+68]
        dec     ecx
        jnz     1b
        mov     al, 0x44
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        push    eax
        pop     edx
        push    edx
        pop     ebx
        add     eax, ebx
        dec     ecx
        jnz     1b
        mov     al, 0x45
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        xchg    eax, edx
        add     eax, 3
        xchg    ecx, ebx
        xchg    ebx, ecx
        xchg    esi, eax
        xchg    eax, esi
        xchg    edx, eax
        mov     ebp, [edi+8]
        xchg    ebp, ebx
        lea     esi, [ebx+esi]
        xchg    ebx, ebx
        xchg    ax, dx
        xchg    al, dh
        xchg    dx, ax
        xchg    dh, al
        mov     [edi+12], ebx
        mov     edx, [edi+12]
        xchg    edx, [edi+16]
        xchg    edi, eax
        xchg    edi, eax
        mov     esi, 0x30000
        dec     ecx
        jnz     1b
        mov     al, 0x46
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        mul     ebx
        add     eax, edx
        imul    edx
        mul     ecx
        or      ebx, 3
        mul     ebx
        add     eax, edx
        imul    edx
        mul     ecx
        or      ebx, 3
        mul     ebx
        add     eax, edx
        imul    edx
        mul     ecx
        or      ebx, 3
        mul     ebx
        add     eax, edx
        imul    edx
        mul     ecx
        or      ebx, 3
        dec     ecx
        jnz     1b
        mov     al, 0x47
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        mov     dword ptr [edi+32], 0x11223344
        mov     al, [edi+33]
        mov     byte ptr [edi+34], 0x55
        mov     edx, [edi+32]
        mov     [edi+36], dx
        mov     ebx, [edi+36]
        mov     [edi+40], eax
        movzx   ebx, word ptr [edi+42]
        add     [edi+40], bl
        mov     edx, [edi+40]
        push    eax
        mov     ax, [esp]
        pop     ebx
        mov     [edi+44], edx
        add     eax, 1
        mov     ebx, [edi+44]
        mov     [edi+48], ecx
        nop
        nop
        mov     edx, [edi+48]
        dec     ecx
        jnz     1b
        mov     al, 0x48
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        lea     eax, [eax+1]
        lea     ebx, [eax+ebx*2+4]
        mov     edx, [esi+8]
        dec     ecx
        jnz     1b
        mov     al, 0x49
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        test    ecx, 1
        jz      7f
        add     eax, 1
7:      test    ecx, 2
        jnz     7f
        add     ebx, 1
7:      cmp     ecx, 10
        jb      7f
        sub     edx, 1
7:      add     ebp, 1
        dec     ecx
        jnz     1b
        mov     al, 0x4a
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        push    ecx
        push    esi
        push    edi
        mov     ecx, 8
        rep     movsd
        mov     ecx, 8
        sub     edi, 32
        rep     stosd
        pop     edi
        pop     esi
        pop     ecx
        dec     ecx
        jnz     1b
        mov     al, 0x4b
        out     0x80, al
        mov     ecx, 20
        .p2align 4
1:
        mov     edx, 4
7:      call    9f
        dec     edx
        jnz     7b
        jmp     8f
9:      add     eax, edx
        ret
8:
        dec     ecx
        jnz     1b
        mov     al, 0x4f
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
