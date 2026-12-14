# Directed lockstep test (core 2, C2z2 hung at "Booting from hard disk" on the board, 21 Nov 2026): real-mode
# 16-bit REP MOVSW / MOVSB / MOVSD like an MBR relocating itself (copy code from 7C00h to 0600h, far jump into the
# copy), REP STOSW, REP INSW-like store loops, store -> load pairs with 16-bit addressing, SI / DI wrap.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_mbr_movs.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        cld
        # put a "boot sector" at 0:7C00 (copy of the code at mbr..mbr_end from the ROM)
        push    cs
        pop     ds
        mov     si, OFFSET mbr
        mov     di, 0x7C00
        mov     cx, mbr_len
        rep movsb
        xor     ax, ax
        mov     ds, ax
        ljmp    0x0000, 0x7C00
        # the "MBR": relocate to 0600h, jump there, then copy data around and return to the ROM
mbr:    xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7C00
        mov     es, ax
        mov     ds, ax
        mov     si, 0x7C00
        mov     di, 0x0600
        mov     cx, 0x100
        rep movsw
        .byte   0xEA
        .word   0x0600 + relo - mbr, 0
relo:   mov     bx, 0x1234
        mov     si, 0x0600
        mov     di, 0x2000
        mov     cx, 0x80
        rep movsd
        mov     si, 0x2001
        mov     di, 0x3003
        mov     cx, 0x101
        rep movsb
        mov     ax, 0x5A5A
        mov     di, 0x4000
        mov     cx, 0x40
        rep stosw
        # store -> load pairs
        mov     word ptr [0x5000], 0x1111
        mov     dx, [0x5000]
        mov     word ptr [0x5010], 0x2222
        mov     cx, [0x6010]
        mov     word ptr [0x500F], 0x3333
        mov     bp, [0x5010]
        push    bx
        pop     di
        mov     si, 0xFFFE
        mov     di, 0x7000
        movsw
        movsw
        # checksum
        mov     si, 0x2000
        xor     eax, eax
        mov     cx, 0x400
1:      add     al, [si]
        rol     eax, 1
        inc     si
        loop    1b
        mov     si, 0x4000
        mov     cx, 0x80
2:      add     ax, [si]
        rol     eax, 1
        add     si, 2
        loop    2b
        ljmp    0xF000, OFFSET back
mbr_end:
        .set mbr_len, mbr_end - mbr
back:   xor     cx, cx
        mov     ds, cx
        mov     es, cx
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
