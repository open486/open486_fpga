# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# POST entry (C000:0003): BDA defaults, vectors, mode 03h, banner.

vga_post:
        push    ds
        push    es
        pusha
        cld
        mov     ax, 0x40
        mov     ds, ax
        call    asvga_off
        mov     byte ptr [B_INFO], 0x60
        mov     byte ptr [B_SWITCHES], 0xF9
        mov     byte ptr [B_FLAGS], 0x51
        mov     byte ptr [B_DCC], 0x08
        mov     word ptr [B_SAVEPTR], offset save_ptr
        mov     word ptr [B_SAVEPTR + 2], cs
        and     byte ptr [B_EQUIP], 0xCF
        or      byte ptr [B_EQUIP], 0x20        # 80x25 colour
        xor     ax, ax
        mov     es, ax
        mov     word ptr es:[0x10 * 4], offset int10_entry
        mov     word ptr es:[0x10 * 4 + 2], cs
        mov     word ptr es:[0x6D * 4], offset int10_entry
        mov     word ptr es:[0x6D * 4 + 2], cs
        mov     word ptr es:[0x1F * 4], offset font8 + 0x400
        mov     word ptr es:[0x1F * 4 + 2], cs
        mov     al, 0x03
        call    set_mode
        lea     si, banner
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        push    si
        mov     bl, 0x07
        call    tty_char
        pop     si
        jmp     1b
2:      popa
        pop     es
        pop     ds
        retf
