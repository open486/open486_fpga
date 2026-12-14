# Core 3 (new) step 2: MUL / IMUL / DIV / IDIV (one operand, 8 / 16 / 32 bits, registers and memory, signs), dependent chains, DAA DAS AAA AAS AAM AAD SALC.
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
        mov     dword ptr [esi], 0x12345678
        mov     dword ptr [esi+4], 0xfffffff3
        mov     dword ptr [esi+8], 7
        mov     ebx, 0x9abcdef1
        mov     ecx, 0xfffffffe
        xor     edx, edx
        mov     eax, 0x87654321
        mul     ebx
        mov     eax, 0x87654321
        imul    ebx
        mov     eax, 0x7fffffff
        imul    ecx
        mov     eax, 5
        imul    ecx
        mov     ax, 0x1234
        mul     bx
        mov     ax, 0x8001
        imul    cx
        mov     al, 0x7f
        mul     bl
        mov     al, 0x80
        imul    cl
        mov     al, 3
        imul    cl
        mov     eax, 0x11111111
        mul     dword ptr [esi]
        mov     eax, 0x11111111
        imul    dword ptr [esi+4]
        mov     ax, 0x3333
        mul     word ptr [esi]
        mov     al, 0x99
        imul    byte ptr [esi+4]
        mov     al, 0x99
        mul     byte ptr [esi]
        # divide
        mov     edx, 0x1234
        mov     eax, 0x56789abc
        mov     ebx, 0x10000
        div     ebx
        mov     edx, 0
        mov     eax, 1000001
        mov     ecx, 7
        div     ecx
        mov     edx, 0xffffffff
        mov     eax, 0xfffff000
        mov     ecx, 7
        idiv    ecx
        mov     edx, 0
        mov     eax, 4096
        mov     ecx, -7
        idiv    ecx
        mov     edx, 0xffffffff
        mov     eax, -4096
        mov     ecx, -9
        idiv    ecx
        mov     dx, 3
        mov     ax, 0x1234
        mov     bx, 0x100
        div     bx
        mov     dx, 0xffff
        mov     ax, 0xff00
        mov     bx, 3
        idiv    bx
        mov     ax, 1001
        mov     bl, 10
        div     bl
        mov     ax, -1001
        mov     bl, 10
        idiv    bl
        mov     ax, 100
        mov     bl, -7
        idiv    bl
        mov     edx, 0
        mov     eax, 0x12345678
        div     dword ptr [esi+8]
        mov     dx, 0
        mov     ax, 0x5678
        div     word ptr [esi+8]
        mov     ax, 0x0321
        div     byte ptr [esi+8]
        mov     edx, -1
        mov     eax, -100
        idiv    dword ptr [esi+8]
        mov     ax, -100
        idiv    byte ptr [esi+8]
        # back-to-back dependence
        mov     eax, 10
        mov     ecx, 3
        mul     ecx
        add     eax, edx
        mul     eax
        mov     ebx, eax
        xor     edx, edx
        div     ecx
        lea     ebx, [eax+edx*2]
        # BCD
        mov     ecx, 40
        mov     eax, 0x0
        mov     ebx, 0x17
1:      add     al, bl
        daa
        mov     dl, al
        sub     al, 0x09
        das
        add     bl, 0x13
        add     ah, al
        aaa
        add     al, 7
        aas
        mov     dh, al
        loop    1b
        mov     ax, 0x0907
        aad
        mov     ax, 0x0409
        aad     16
        mov     al, 87
        aam
        mov     al, 0xff
        aam     7
        mov     ax, 0xfff9
        aaa
        mov     ax, 0x0003
        aas
        salc
        stc
        salc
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
