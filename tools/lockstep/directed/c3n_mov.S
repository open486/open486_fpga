# Core 3 (new) step 1: MOV in all register / memory / immediate forms (8 / 16 / 32 bits, high bytes), MOVZX / MOVSX, moffs, SIB addressing, LEA, CBW / CWDE / CDQ, MOV r/m, Sreg, MOV r32, CR0.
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
        mov     eax, 0x11223344
        mov     ebx, 0x55667788
        mov     ecx, eax
        mov     dx, bx
        mov     dh, al
        mov     ah, bl
        mov     bl, 0x99
        mov     si, 0x1234
        mov     edi, 0x20000
        mov     dword ptr [edi], 0xa1b2c3d4
        mov     word ptr [edi+4], 0x5566
        mov     byte ptr [edi+6], 0x77
        mov     [edi+8], eax
        mov     [edi+12], bx
        mov     [edi+14], ah
        mov     ecx, [edi]
        mov     dx, [edi+4]
        mov     dl, [edi+6]
        mov     ebp, [edi+8]
        mov     si, [edi+12]
        mov     bh, [edi+14]
        movzx   eax, byte ptr [edi+3]
        movzx   ecx, word ptr [edi+2]
        movsx   edx, byte ptr [edi]
        movsx   ebx, word ptr [edi+2]
        movzx   esi, bh
        movsx   ebp, ah
        movzx   ax, bl
        movsx   cx, dl
        movsx   edi, cx
        movzx   edx, dx
        mov     edi, 0x20000
        mov     esi, 2
        mov     eax, [edi+esi*4]
        mov     [edi+esi*8+16], eax
        mov     ebx, [edi+esi*8+16]
        lea     ecx, [edi+esi*4+0x100]
        lea     edx, [esi*2+eax]
        lea     ebp, [ecx]
        lea     ax, [ebx+esi+3]
        lea     ebx, [0x1234]
        mov     eax, 0x20020
        mov     [eax], ebp
        mov     ecx, [eax]
        mov     al, ds:[0x20000]
        mov     eax, ds:[0x20004]
        mov     ds:[0x20030], eax
        mov     ds:[0x20034], al
        mov     ebx, ds:[0x20030]
        mov     eax, 0x8000
        cbw
        cwde
        mov     eax, 0x80000000
        cdq
        mov     eax, 0x7fffffff
        cdq
        mov     ax, ds
        mov     ebx, ss
        mov     cx, cs
        mov     word ptr [edi+0x40], es
        mov     dx, [edi+0x40]
        mov     eax, cr0
        mov     esi, 0x20000
        mov     ebp, 0x10
        mov     eax, [esi+ebp]
        mov     ebx, [ebp+esi*2]
        mov     ecx, [esi+0x7ffc]
        mov     edx, 0x20100
        mov     [edx-4], ecx
        mov     ebx, [edx-4]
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
