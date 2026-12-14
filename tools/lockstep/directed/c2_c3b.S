# Core 2, chunk C3 part 2 (real mode): string instructions, with and without REP / REPE / REPNE,
# both directions, 8/16/32-bit, segment override on the source, 32-bit addressing.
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
        mov     ax, 0x1000
        mov     ds, ax
        mov     ax, 0x2000
        mov     es, ax
        mov     ax, 0x3000
        mov     fs, ax
        # fill DS:0..63 with a pattern
        xor     si, si
        mov     cx, 32
1:      mov     ax, si
        imul    ax, ax, 0x1357
        mov     [si], ax
        add     si, 2
        loop    1b
        # single MOVS / LODS / STOS / CMPS / SCAS
        xor     si, si
        mov     di, 0x100
        movsb
        movsw
        movsd
        lodsb
        lodsw
        lodsd
        stosb
        stosw
        stosd
        mov     si, 4
        mov     di, 0x104
        cmpsb
        cmpsw
        mov     ax, 0x1234
        scasw
        # REP MOVS / STOS
        xor     si, si
        mov     di, 0x200
        mov     cx, 16
        rep movsw
        mov     eax, 0xdeadbeef
        mov     cx, 5
        rep stosd
        mov     cx, 0
        rep movsb
        mov     al, 0x77
        mov     cx, 3
        rep stosb
        # backwards
        std
        mov     si, 30
        mov     di, 0x300
        mov     cx, 8
        rep movsw
        mov     cx, 4
        mov     di, 0x310
        rep stosb
        lodsw
        cld
        # REPE / REPNE CMPS / SCAS
        xor     si, si
        mov     di, 0x200
        mov     cx, 40
        repe cmpsw
        mov     si, 2
        mov     di, 0x208
        mov     cx, 10
        repne cmpsb
        mov     di, 0x200
        mov     al, [0x0c]
        mov     cx, 64
        repne scasb
        mov     di, 0x220
        mov     eax, 0xdeadbeef
        mov     cx, 8
        repe scasd
        # segment override, 32-bit addressing
        mov     esi, 0x10
        mov     edi, 0x400
        mov     ecx, 4
        rep movs dword ptr es:[edi], dword ptr fs:[esi]
        mov     esi, 0x40
        lods    word ptr fs:[esi]
        mov     ecx, 0
        rep stosw
        mov     ebx, es:[0x200]
        mov     edx, es:[0x30c]
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
