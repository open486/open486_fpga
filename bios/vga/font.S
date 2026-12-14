# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Character generator: loading fonts into plane 2, AH=11h. DS = 40h.

# BH = height (8 / 14 / 16; anything else: 8), BL = block: all 256 ROM glyphs
load_rom_font:
        push    es
        push    bp
        push    cx
        push    dx
        push    cs
        pop     es
        lea     bp, font16
        cmp     bh, 16
        je      1f
        lea     bp, font14
        cmp     bh, 14
        je      1f
        lea     bp, font8
        mov     bh, 8
1:      mov     cx, 256
        xor     dx, dx
        call    load_font
        pop     dx
        pop     cx
        pop     bp
        pop     es
        ret

# ES:BP = glyphs, CX = count, DX = first character, BL = block, BH = bytes per glyph
load_font:
        pusha
        push    ds
        push    es
        call    font_access_on
        movzx   si, bl
        and     si, 7
        shl     si, 1
        mov     di, cs:[font_blocks + si]
        shl     dx, 5
        add     di, dx
        movzx   ax, bh
        mov     si, bp
        push    es
        pop     ds
        mov     dx, 0xA000
        mov     es, dx
        mov     dx, 32
        sub     dx, ax
1:      jcxz    2f
        push    cx
        mov     cx, ax
        rep movsb
        add     di, dx                  # (the rest of the 32-byte slot is left as it is)
        pop     cx
        dec     cx
        jmp     1b
2:      pop     es
        pop     ds
        call    font_access_off
        popa
        ret

# plane 2 at A0000h, linear
font_access_on:
        push    ax
        mov     ax, 0x0100
        call    seq_out
        mov     ax, 0x0402
        call    seq_out
        mov     ax, 0x0704
        call    seq_out
        mov     ax, 0x0300
        call    seq_out
        mov     ax, 0x0204
        call    gc_out
        mov     ax, 0x0005
        call    gc_out
        mov     ax, 0x0406
        call    gc_out
        pop     ax
        ret

# back to the current mode's sequencer 2 / 4 and GC 4-6
font_access_off:
        pusha
        call    cur_tables
        mov     ax, 0x0100
        call    seq_out
        mov     al, 2
        mov     ah, cs:[di + 6]
        call    seq_out
        mov     al, 4
        mov     ah, cs:[di + 8]
        call    seq_out
        mov     ax, 0x0300
        call    seq_out
        mov     ax, 0x0004
        call    gc_out
        mov     al, 5
        mov     ah, cs:[di + 55 + 5]
        call    gc_out
        mov     al, 6
        mov     ah, cs:[di + 55 + 6]
        call    gc_out
        popa
        ret

# text mode geometry for a character height of BH: CRTC 09h, rows, page length, cursor.
# (CRTC 12h - the vertical display end - is left as it is, as both reference BIOSes do.)
recalc_text:
        pusha
        movzx   ax, bh
        mov     [B_POINTS], ax
        mov     al, 0x09
        call    crtc_in
        and     al, 0xE0
        mov     ah, bh
        dec     ah
        or      ah, al
        mov     al, 0x09
        call    crtc_out
        # scan lines shown: vertical display end + 1 (CRTC 12h, 07h bits 1 / 6)
        mov     al, 0x07
        call    crtc_in
        mov     cl, al
        mov     al, 0x12
        call    crtc_in
        movzx   ax, al
        test    cl, 0x02
        jz      1f
        or      ah, 1
1:      test    cl, 0x40
        jz      1f
        or      ah, 2
1:      inc     ax                      # lines
        div     bh                      # AL = rows
        mov     dl, al
        dec     al
        mov     [B_ROWS], al
        movzx   ax, dl
        mul     byte ptr [B_COLS]
        shl     ax, 1
        mov     [B_PAGELEN], ax
        mov     cx, 0x0607
        cmp     bh, 8
        jbe     1f
        mov     ch, bh
        sub     ch, 4
        mov     cl, bh
        sub     cl, 3
1:      call    set_cursor_shape
        popa
        ret

# ---------------------------------------------------------------- AH=11h
fn_font:
        cmp     al, 0x00
        je      font_user
        cmp     al, 0x10
        je      font_user
        cmp     al, 0x03
        je      font_block
        cmp     al, 0x20
        je      font_set1f
        cmp     al, 0x21
        je      font_set43_user
        cmp     al, 0x22
        jb      1f
        cmp     al, 0x24
        jbe     font_set43_rom
1:      cmp     al, 0x30
        je      font_info
        mov     ah, al
        and     ah, 0xEF
        cmp     ah, 0x01
        je      font_rom
        cmp     ah, 0x02
        je      font_rom
        cmp     ah, 0x04
        je      font_rom
        ret

font_user:                              # ES:BP glyphs, CX count, DX first, BL block, BH bytes
        push    bp
        mov     bp, [bp + F_BP]
        call    load_font
        pop     bp
        cmp     byte ptr [bp + F_AL], 0x10
        jne     9f
        mov     bh, [bp + F_BH]
        call    recalc_text
9:      ret

font_rom:                               # AL = 01h/11h 8x14, 02h/12h 8x8, 04h/14h 8x16; BL block
        mov     bh, 14
        cmp     ah, 0x01
        je      1f
        mov     bh, 8
        cmp     ah, 0x02
        je      1f
        mov     bh, 16
1:      call    load_rom_font
        test    al, 0x10
        jz      9f
        call    recalc_text
9:      ret

font_block:
        mov     al, 0x03
        mov     ah, bl
        call    seq_out
        ret

font_set1f:
        xor     ax, ax
        mov     es, ax
        mov     ax, [bp + F_BP]
        mov     es:[0x1F * 4], ax
        mov     ax, [bp + F_ES]
        mov     es:[0x1F * 4 + 2], ax
        ret

font_set43_user:                        # ES:BP font, CX height, BL rows code (DL rows)
        xor     ax, ax
        mov     es, ax
        mov     ax, [bp + F_BP]
        mov     es:[0x43 * 4], ax
        mov     ax, [bp + F_ES]
        mov     es:[0x43 * 4 + 2], ax
        mov     [B_POINTS], cx
        jmp     font_rows

font_set43_rom:                         # 22h 8x14, 23h 8x8, 24h 8x16; BL rows code
        xor     cx, cx
        mov     es, cx
        lea     si, font14
        mov     cl, 14
        cmp     al, 0x22
        je      1f
        lea     si, font8
        mov     cl, 8
        cmp     al, 0x23
        je      1f
        lea     si, font16
        mov     cl, 16
1:      mov     es:[0x43 * 4], si
        mov     es:[0x43 * 4 + 2], cs
        mov     [B_POINTS], cx
font_rows:
        mov     al, dl
        cmp     bl, 0
        je      1f
        mov     al, 14
        cmp     bl, 1
        je      1f
        mov     al, 25
        cmp     bl, 2
        je      1f
        mov     al, 43
1:      dec     al
        mov     [B_ROWS], al
        ret

font_info:                              # BH = which pointer -> ES:BP, CX height, DL rows - 1
        xor     ax, ax
        mov     es, ax
        movzx   si, bh
        cmp     si, 7
        ja      9f
        shl     si, 1
        jmp     word ptr cs:[font_info_tab + si]
fi_1f:  mov     ax, es:[0x1F * 4]
        mov     dx, es:[0x1F * 4 + 2]
        jmp     8f
fi_43:  mov     ax, es:[0x43 * 4]
        mov     dx, es:[0x43 * 4 + 2]
        jmp     8f
fi_14:  lea     ax, font14
        jmp     7f
fi_8:   lea     ax, font8
        jmp     7f
fi_8hi: lea     ax, font8 + 0x400
        jmp     7f
fi_16:  lea     ax, font16
        jmp     7f
fi_alt: lea     ax, alt_none
7:      mov     dx, cs
8:      mov     [bp + F_BP], ax
        mov     [bp + F_ES], dx
        mov     ax, [B_POINTS]
        mov     [bp + F_CX], ax
        mov     al, [B_ROWS]
        mov     [bp + F_DL], al
9:      ret

        .section .rodata
font_info_tab:
        .word   fi_1f, fi_43, fi_14, fi_8, fi_8hi, fi_alt, fi_16, fi_alt
        .text
