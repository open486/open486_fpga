# Core 3 (new) step 1: dependencies E's one-level operand mux cannot give (a high-byte operand or a shift count written by the micro-op just ahead: E holds a cycle), ESP right after a push / pop, IMUL after loads.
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
        mov     ah, 5
        add     ah, 3
        add     bl, ah
        add     ah, bl
        mov     bh, ah
        xor     bh, al
        mov     cl, 3
        shl     eax, cl
        mov     ecx, 1
        rol     ebx, cl
        mov     ecx, 0x105
        shr     ebx, cl
        add     ecx, 2
        rcl     eax, cl
        push    eax
        mov     ebp, esp
        push    ebx
        mov     edx, esp
        add     edx, esp
        pop     esi
        lea     edi, [esp+4]
        sub     edi, esp
        pop     eax
        mov     edi, 0x24000
        mov     [edi], ah
        mov     ch, [edi]
        add     ch, ch
        mov     dh, ch
        movzx   esi, dh
        movsx   ebp, ch
        imul    esi, ebp
        imul    esi, esi, 3
        mov     ax, si
        imul    ax, ax
        mov     cl, al
        sar     edx, cl
        mov     eax, 1
        add     eax, eax
        add     eax, eax
        shl     eax, cl
        add     esp, 0
        push    esp
        pop     eax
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
