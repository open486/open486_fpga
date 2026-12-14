# Core 3 (new) step 1: SHL SHR SAR ROL ROR RCL RCR by 1, an immediate and CL (0, 1, 17, 33), 8 / 16 / 32 bits, registers and memory.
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
        mov     eax, 0x81234567
        mov     ebx, 0x0000f00f
        mov     edx, 0x80000001
        mov     ecx, 4
        shl     eax, 1
        shr     ebx, 1
        sar     edx, 1
        rol     eax, 1
        ror     ebx, 1
        rcl     edx, 1
        rcr     eax, 1
        shl     eax, 5
        shr     ebx, 3
        sar     edx, 31
        rol     ax, 9
        ror     bl, 3
        rcl     dx, 7
        rcr     bh, 2
        shl     eax, cl
        shr     bx, cl
        sar     dl, cl
        rol     eax, cl
        ror     edx, cl
        mov     ecx, 33
        shl     ebx, cl
        rcl     eax, cl
        mov     cl, 0
        shl     edx, cl
        rol     ebx, cl
        mov     cl, 17
        rcr     ax, cl
        rcl     bl, cl
        shl     ah, 4
        sar     bh, 1
        shr     dh, 7
        mov     edi, 0x23000
        mov     dword ptr [edi], 0xdeadbeef
        shl     dword ptr [edi], 1
        sar     word ptr [edi], 3
        rol     byte ptr [edi+1], 4
        mov     cl, 5
        shr     dword ptr [edi], cl
        rcl     word ptr [edi+2], 1
        mov     esi, [edi]
        mov     eax, 0x40000000
        shl     eax, 1
        shl     eax, 1
        mov     eax, 1
        shr     eax, 1
        shl     eax, 2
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
