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
        # block: random jump, no stores
        mov     al, 1
        out     0x80, al
        mov     edi, 0x4000
        mov     esi, 0x3000
        mov     ebp, 0x1234567
        fninit
        fld1
        fld1
        mov     ecx, 400
        .p2align 4
1:
        mov eax, ebp
        shl ebp, 1
        jnc 3f
        xor ebp, 0x04C11DB7
3:      test ebp, 0x100
        jnz 2f
        inc ebx
        inc edx
2:      inc ebx
        dec     ecx
        jnz     1b
        # block: random jump after 4 int stores
        mov     al, 2
        out     0x80, al
        mov     edi, 0x4000
        mov     esi, 0x3000
        mov     ebp, 0x1234567
        fninit
        fld1
        fld1
        mov     ecx, 400
        .p2align 4
1:
        mov [edi], ebx
        mov [edi+4], ebx
        mov [edi+8], ebx
        mov [edi+12], ebx
        mov eax, ebp
        shl ebp, 1
        jnc 3f
        xor ebp, 0x04C11DB7
3:      test ebp, 0x100
        jnz 2f
        inc ebx
        inc edx
2:      inc ebx
        dec     ecx
        jnz     1b
        # block: random jump after 4 fmul+fstp
        mov     al, 3
        out     0x80, al
        mov     edi, 0x4000
        mov     esi, 0x3000
        mov     ebp, 0x1234567
        fninit
        fld1
        fld1
        mov     ecx, 400
        .p2align 4
1:
        fld st(0)
        fmul st, st(1)
        fstp dword ptr [edi+0]
        fld st(0)
        fmul st, st(1)
        fstp dword ptr [edi+4]
        fld st(0)
        fmul st, st(1)
        fstp dword ptr [edi+8]
        fld st(0)
        fmul st, st(1)
        fstp dword ptr [edi+12]
        mov eax, ebp
        shl ebp, 1
        jnc 3f
        xor ebp, 0x04C11DB7
3:      test ebp, 0x100
        jnz 2f
        inc ebx
        inc edx
2:      inc ebx
        dec     ecx
        jnz     1b
        # block: 2 stores + 4 ALU, no bad jump
        mov     al, 4
        out     0x80, al
        mov     edi, 0x4000
        mov     esi, 0x3000
        mov     ebp, 0x1234567
        fninit
        fld1
        fld1
        mov     ecx, 400
        .p2align 4
1:
        mov [edi], ebx
        mov [edi+4], ebx
        inc ebx
        inc edx
        add eax, ebx
        add edx, ebx
        dec     ecx
        jnz     1b
        # block: call with 2 arguments
        mov     al, 5
        out     0x80, al
        mov     edi, 0x4000
        mov     esi, 0x3000
        mov     ebp, 0x1234567
        fninit
        fld1
        fld1
        mov     ecx, 400
        .p2align 4
1:
        push ebx
        push edx
        call 4f
        add esp, 8
        jmp 5f
        .p2align 4
4:      push ebp
        mov ebp, esp
        mov eax, [ebp+8]
        pop ebp
        ret
5:
        dec     ecx
        jnz     1b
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
