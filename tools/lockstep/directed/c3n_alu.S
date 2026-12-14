# Core 3 (new) step 1: register / immediate ALU ops (ADD OR ADC SBB AND SUB XOR CMP TEST INC DEC NEG NOT), 8 / 16 / 32 bits, high-byte registers, flags, back-to-back dependencies (the early ALU and E's bypass).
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
        mov     eax, 0x12345678
        mov     ebx, 0x9abcdef0
        mov     ecx, 7
        mov     edx, 0xffff0001
        mov     esi, 0x00010002
        mov     edi, 0x80000000
        mov     ebp, 0x7fffffff
        add     eax, ebx
        adc     ecx, edx
        sub     ebx, esi
        sbb     dx, si
        and     ax, 0x0ff0
        or      bl, ah
        xor     cl, dh
        cmp     edi, ebp
        add     ebp, 1
        inc     ax
        dec     ecx
        inc     bh
        dec     dh
        test    eax, ebx
        test    al, 0x80
        test    ecx, 0x80000000
        add     esi, -5
        sub     di, 0x1234
        and     edx, 0xfff0
        cmp     bx, 0x55
        cmp     al, 0x7f
        adc     eax, 0x11111111
        sbb     ebx, 3
        sbb     ch, 1
        adc     dl, bh
        neg     eax
        neg     cx
        neg     bh
        not     edx
        not     si
        not     ah
        xor     eax, eax
        sub     ecx, ecx
        or      eax, ecx
        add     al, 0x80
        add     al, 0x80
        adc     ah, 0
        mov     edi, 0x7fffffff
        add     edi, edi
        sub     edi, 0x80000000
        mov     esi, 1
        mov     ebp, 2
        sub     esi, ebp
        sbb     esi, esi
        add     esi, 0x42
        xor     si, 0x0f0f
        or      esi, 0x80
        and     esi, 0xffffff7f
        stc
        adc     ebx, ebx
        clc
        sbb     ebx, ebx
        cmc
        sbb     ebx, ebx
        inc     edi
        dec     ebp
        add     ecx, ebp
        add     ecx, edi
        add     edi, ecx
        sub     edx, edi
        xor     ebp, edx
        and     ebp, ebx
        or      ebp, eax
        cmp     ebp, edx
        test    ebp, ebp
        inc     esi
        dec     esi
        add     si, 0x7fff
        add     si, 1
        dec     di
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
