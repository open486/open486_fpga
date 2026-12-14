# Core 3 (new) step 1: the memory unit (c3_mem). Line-crossing loads and stores, a set filled past its 4 ways\n(evictions), stores that miss (no allocation) then loads, stores to the VGA window (uncached; its reads differ in the reference), page-crossing accesses.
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
        mov     edi, 0x40000
        mov     ecx, 0
1:      mov     eax, ecx
        imul    eax, eax, 0x01010101
        mov     [edi+ecx*4], eax
        inc     ecx
        cmp     ecx, 64
        jne     1b
        mov     eax, [edi+14]
        mov     ebx, [edi+30]
        mov     dx, [edi+47]
        mov     esi, [edi+0x0f]
        mov     dword ptr [edi+0x1e], 0xa5a5a5a5
        mov     word ptr [edi+0x2f], 0x7777
        mov     ebp, [edi+0x1c]
        mov     ecx, [edi+0x20]
        mov     edx, [edi+0x2c]
        mov     esi, [edi+0x30]
        mov     ebx, 0x50000
        mov     ecx, 6
2:      mov     [ebx], ecx
        add     ebx, 0x1000
        dec     ecx
        jnz     2b
        mov     ebx, 0x50000
        xor     eax, eax
        mov     ecx, 6
3:      add     eax, [ebx]
        add     ebx, 0x1000
        dec     ecx
        jnz     3b
        mov     ebx, 0x50000
        mov     ecx, 6
4:      add     eax, [ebx]
        add     [ebx], eax
        add     ebx, 0x1000
        dec     ecx
        jnz     4b
        mov     ebx, 0x50000
        mov     edx, [ebx]
        mov     esi, [ebx+0x5000]
        mov     edi, 0xb8000
        mov     word ptr [edi], 0x0741
        mov     dword ptr [edi+4], 0x07420743
        mov     edi, 0x60000
        mov     eax, [edi]
        mov     dword ptr [edi+4], 0x11112222
        mov     ebx, [edi+4]
        mov     ecx, [edi+8]
        mov     dword ptr [edi+8], 0x33334444
        mov     edx, [edi+4]
        add     edx, [edi+8]
        mov     esi, [edi+0x0e]
        mov     edi, 0x60ffc
        mov     dword ptr [edi], 0x55667788
        mov     dword ptr [edi+2], 0x99aabbcc
        mov     eax, [edi]
        mov     ebx, [edi+4]
        mov     cx, [edi+3]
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
