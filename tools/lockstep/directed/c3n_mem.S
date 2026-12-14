# Core 3 (new) step 1: loads, stores, load-ops, read-modify-write ALU ops; a load right after an overlapping store (forwarded from W / the store queue, or waiting in M), partial overlaps, line- and page-crossing accesses.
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
        mov     edi, 0x21000
        mov     eax, 0x01020304
        mov     ebx, 0x10203040
        mov     [edi], eax
        mov     [edi+4], ebx
        add     eax, [edi+4]
        add     [edi], ebx
        mov     ecx, [edi]
        sub     [edi+4], eax
        mov     edx, [edi+4]
        and     dword ptr [edi], 0xff00ff00
        or      word ptr [edi+2], 0x8001
        xor     byte ptr [edi+1], 0x55
        mov     esi, [edi]
        cmp     [edi], esi
        cmp     dword ptr [edi], 5
        test    [edi+4], eax
        inc     dword ptr [edi]
        dec     word ptr [edi+4]
        inc     byte ptr [edi+7]
        neg     dword ptr [edi]
        not     word ptr [edi+2]
        mov     eax, [edi]
        mov     ebx, [edi+4]
        adc     [edi+8], eax
        sbb     ebx, [edi+8]
        mov     byte ptr [edi+16], 0x11
        mov     eax, [edi+16]
        mov     dword ptr [edi+20], 0x89abcdef
        mov     al, [edi+21]
        mov     bx, [edi+22]
        mov     cx, [edi+21]
        mov     word ptr [edi+23], 0x4242
        mov     edx, [edi+20]
        mov     esi, [edi+24]
        mov     [edi+30], edx
        mov     ebp, [edi+28]
        mov     eax, [edi+32]
        add     dword ptr [edi+40], 7
        add     dword ptr [edi+40], 9
        add     dword ptr [edi+40], 11
        mov     ecx, [edi+40]
        mov     [edi+44], ecx
        add     ecx, [edi+44]
        mov     [edi+48], ecx
        mov     [edi+52], ecx
        mov     edx, [edi+48]
        mov     ebx, [edi+50]
        mov     dword ptr [edi+60], 0
        mov     byte ptr [edi+61], 0xff
        mov     byte ptr [edi+62], 0xee
        mov     eax, [edi+60]
        mov     [edi+0x0ffe], eax
        mov     ebx, [edi+0x0ffe]
        mov     cx, [edi+0x1000]
        mov     esi, 0x21100
        mov     ecx, 5
1:      add     [esi], ecx
        add     eax, [esi]
        mov     [esi+4], eax
        dec     ecx
        jnz     1b
        mov     ebx, [esi+4]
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
