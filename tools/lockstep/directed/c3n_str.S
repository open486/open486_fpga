# Core 3 (new) step 2: string instructions - REP MOVS / STOS / LODS, REPE / REPNE CMPS / SCAS, both directions, counts 0 / 1 / n, segment override, 16-bit addresses (67), INS / OUTS.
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
        mov     ax, 0x10
        mov     fs, ax
        mov     esi, 0x30000
        mov     ecx, 64
        mov     eax, 0x01020304
1:      mov     [esi+ecx*4-4], eax
        add     eax, 0x04040404
        loop    1b
        # rep movsd forward, rep movsb, rep movsw
        mov     esi, 0x30000
        mov     edi, 0x31000
        mov     ecx, 16
        rep movsd
        mov     ecx, 7
        rep movsb
        mov     ecx, 3
        rep movsw
        mov     ecx, 0
        rep movsd
        movsd
        movsb
        mov     eax, [0x31000]
        mov     ebx, [0x3103c]
        mov     edx, [0x31040]
        mov     ebp, [0x31044]
        # backwards
        std
        mov     esi, 0x3003c
        mov     edi, 0x3203c
        mov     ecx, 10
        rep movsd
        mov     ecx, 5
        rep movsb
        cld
        mov     eax, [0x32030]
        mov     ebx, [0x32014]
        # stos
        mov     edi, 0x33000
        mov     eax, 0xdeadbeef
        mov     ecx, 9
        rep stosd
        mov     ecx, 5
        rep stosb
        mov     ecx, 2
        rep stosw
        stosd
        mov     ebx, [0x33020]
        mov     edx, [0x33024]
        mov     ebp, [0x33028]
        # lods
        mov     esi, 0x30000
        lodsd
        lodsw
        lodsb
        mov     ecx, 3
        rep lodsd
        # scas / cmps
        mov     edi, 0x30000
        mov     al, 0x15
        mov     ecx, 100
        repne scasb
        mov     ebx, edi
        mov     edx, ecx
        mov     edi, 0x30000
        mov     eax, 0x01020304
        mov     ecx, 10
        repe scasd
        mov     esi, 0x30000
        mov     edi, 0x31000
        mov     ecx, 100
        repe cmpsb
        mov     ebx, esi
        mov     edx, ecx
        mov     byte ptr [0x31005], 0
        mov     esi, 0x30000
        mov     edi, 0x31000
        mov     ecx, 100
        repe cmpsb
        mov     ebx, esi
        mov     esi, 0x30000
        mov     edi, 0x31000
        mov     ecx, 10
        repne cmpsw
        mov     edx, ecx
        cmpsd
        scasw
        # segment override and 16-bit addressing
        mov     esi, 0x30010
        mov     edi, 0x34000
        mov     ecx, 4
        rep movs dword ptr es:[edi], dword ptr fs:[esi]
        mov     eax, [0x34004]
        mov     esi, 0xfff0
        mov     edi, 0x0010
        mov     ecx, 0x10005
        .byte   0x67
        rep stosb
        mov     ebx, ecx
        mov     edx, edi
        # flags-carrying loop with string ops between
        mov     ecx, 5
2:      mov     esi, 0x30000
        mov     edi, 0x35000
        push    ecx
        rep movsb
        pop     ecx
        loop    2b
        mov     eax, [0x35000]
        mov     ebx, [0x35004]
        # ins / outs
        mov     dx, 0x100
        mov     edi, 0x36000
        mov     ecx, 3
        rep insb
        insw
        mov     eax, [0x36000]
        mov     esi, 0x30000
        mov     dx, 0x80
        mov     ecx, 2
        rep outsb
        outsb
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
