# Core 3 (new) step 1: PUSH / POP (registers, immediates, ESP, 16-bit), CALL / RET (direct, through a register, RET imm16), ESP-relative loads.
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
        mov     eax, 0x11111111
        mov     ebx, 0x22222222
        mov     ecx, 0x33333333
        push    eax
        push    ebx
        push    ecx
        pop     edx
        pop     esi
        pop     edi
        push    0x12345678
        push    -5
        pop     eax
        pop     ebx
        push    esp
        pop     ecx
        mov     edx, esp
        push    edx
        pop     esp
        push    eax
        push    ebx
        mov     ebp, esp
        mov     eax, [ebp]
        mov     ebx, [ebp+4]
        add     esp, 8
        push    ax
        push    bx
        pop     cx
        pop     dx
        call    f1
        mov     esi, eax
        call    f2
        mov     edi, eax
        mov     eax, offset f1 + 0xF0000
        call    eax
        push    0x3
        push    0x4
        call    f3
        mov     ebp, eax
        mov     ecx, 6
2:      push    ecx
        dec     ecx
        jnz     2b
        pop     eax
        pop     ebx
        pop     ecx
        pop     edx
        pop     esi
        pop     edi
        jmp     3f
f1:     mov     eax, 0xf1f1f1f1
        ret
f2:     push    ebx
        mov     ebx, 0x0f2
        mov     eax, ebx
        pop     ebx
        ret
f3:     mov     eax, [esp+4]
        add     eax, [esp+8]
        ret     8
3:      mov     esp, 0x6ff0
        push    eax
        pop     ebx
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
