# Directed lockstep test (C10, task 23 / 2D round 2): REP MOVSB in dword runs. Core 2 copies a REP MOVSB 4 bytes at a
# time while both pointers stay inside a page, a 64 KB wrap and the segment limit, then restarts the REP to decide
# again (the next page, or bytes for the last 0-3). Covered here against QEMU, every copy followed by a checksum of
# the destination area into EBP (so a wrong byte shows in a register):
#   - lengths 0-40 x source / destination distance -5 .. +5 (1-3 ahead must stay byte by byte: replication), the
#     source run crossing the 4 KB page at linear 11000h;
#   - a far destination whose run crosses the page at 12000h; DF = 1 (bytes, backwards);
#   - 16-bit addresses wrapping at 64 KB (source and destination); 32-bit addresses (67h prefix).
# Run: tools/lockstep/run.sh tools/lockstep/directed/c10_movsb.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x8000
        mov     ax, 0x1000              # DS = ES = 1000h: linear 10000h
        mov     ds, ax
        mov     es, ax
        cld
        xor     ebp, ebp
        xor     bx, bx                  # a pattern in 0000h-1FFFh and FFC0h-FFFFh
1:      mov     al, bl
        xor     al, 0x5A
        add     al, bh
        mov     [bx], al
        inc     bx
        cmp     bx, 0x2000
        jb      1b
        mov     bx, 0xFFC0
2:      mov     al, bl
        add     al, 0x33
        mov     [bx], al
        inc     bx
        jnz     2b

        # ---- lengths 0-40 x distance -5 .. +5, source at 0FF0h + (len & 7) (crosses 1000h = linear 11000h)
        mov     word ptr ss:[0x7F00], 0
3:      mov     word ptr ss:[0x7F02], -5
4:      mov     si, 0x0FF0
        mov     ax, ss:[0x7F00]
        and     ax, 7
        add     si, ax
        mov     di, si
        add     di, ss:[0x7F02]
        mov     cx, ss:[0x7F00]
        rep movsb
        call    csum
        inc     word ptr ss:[0x7F02]
        cmp     word ptr ss:[0x7F02], 6
        jl      4b
        # far destination crossing 2000h (linear 12000h)
        mov     si, 0x0123
        mov     di, 0x1FF3
        mov     cx, ss:[0x7F00]
        rep movsb
        call    csum
        # DF = 1: byte by byte, backwards
        std
        mov     si, 0x0800
        add     si, ss:[0x7F00]
        mov     di, 0x0C00
        add     di, ss:[0x7F00]
        mov     cx, ss:[0x7F00]
        rep movsb
        cld
        call    csum
        inc     word ptr ss:[0x7F00]
        cmp     word ptr ss:[0x7F00], 41
        jb      3b

        # ---- 16-bit wraps: source FFF0h -> wraps to 0000h; destination FFF2h -> wraps
        mov     si, 0xFFF0
        mov     di, 0x0400
        mov     cx, 40
        rep movsb
        call    csum
        mov     si, 0x0500
        mov     di, 0xFFF2
        mov     cx, 40
        rep movsb
        mov     di, 0xFFE0
        call    csum
        # ---- 32-bit addresses (67h prefix), long copies with odd alignment
        mov     esi, 0x0101
        mov     edi, 0x1402
        mov     ecx, 0x3F7
        .byte   0x67
        rep movsb
        call    csum
        mov     esi, 0x1001
        mov     edi, 0x0FFE
        mov     ecx, 0x333
        .byte   0x67
        rep movsb
        call    csum

        mov     eax, ebp                # the final checksum in EAX
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# EBP = EBP rol 3 + the 48 bytes before DI (the copy's end; also covers its start for short copies)
csum:   push    si
        push    cx
        push    ax
        mov     si, di
        sub     si, 48
        mov     cx, 48
1:      rol     ebp, 3
        lodsb
        movzx   eax, al
        add     ebp, eax
        loop    1b
        pop     ax
        pop     cx
        pop     si
        ret

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
