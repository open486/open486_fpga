# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# AH=0Bh (CGA palette) and AH=10h (attribute palette, DAC). DS = 40h.

# ---------------------------------------------------------------- 0Bh
fn_cga_palette:
        cmp     bh, 1
        ja      9f
        je      2f
        # BH = 0: background / border colour BL
        mov     al, [B_CGAPAL]
        and     al, 0xE0
        mov     ah, bl
        and     ah, 0x1F
        or      al, ah
        mov     [B_CGAPAL], al
        call    cur_model
        cmp     al, MM_MTEXT
        ja      1f
        mov     al, 0x11                # text: border
        mov     ah, bl
        and     ah, 0x1F
        jmp     attr_out
1:      mov     al, 0x00                # graphics: background
        mov     ah, bl
        and     ah, 0x1F
        call    attr_out
        jmp     cga_fg
2:      # BH = 1: palette select BL
        mov     al, [B_CGAPAL]
        and     al, 0xDF
        test    bl, 1
        jz      3f
        or      al, 0x20
3:      mov     [B_CGAPAL], al
# attribute 1-3 of the 4-colour CGA modes: 2/4/6 or 3/5/7, + intensity (40:66h bit 4)
cga_fg:
        call    cur_model
        cmp     al, MM_CGA4
        jne     9f
        mov     ah, 2
        test    byte ptr [B_CGAPAL], 0x20
        jz      1f
        mov     ah, 3
1:      test    byte ptr [B_CGAPAL], 0x10
        jz      2f
        or      ah, 0x10
2:      mov     al, 1
3:      call    attr_out
        add     ah, 2
        inc     al
        cmp     al, 3
        jbe     3b
9:      ret

# ---------------------------------------------------------------- 10h
fn_palette:
        movzx   si, al
        cmp     si, 0x1B
        ja      9f
        shl     si, 1
        jmp     word ptr cs:[pal_table + si]
9:      ret

pal_set_reg:                            # 00h: attribute register BL := BH
        cmp     bl, 0x14
        ja      9f
        mov     al, bl
        mov     ah, bh
        jmp     attr_out
9:      ret

pal_set_border:                         # 01h: overscan := BH
        mov     al, 0x11
        mov     ah, bh
        jmp     attr_out

pal_set_all:                            # 02h: ES:DX -> attribute 00h-0Fh and 11h
        mov     si, dx
        xor     al, al
1:      mov     ah, es:[si]
        inc     si
        call    attr_out
        inc     al
        cmp     al, 0x10
        jb      1b
        mov     ah, es:[si]
        mov     al, 0x11
        jmp     attr_out

pal_blink:                              # 03h: BL = 0 intensity, 1 blink
        mov     al, 0x10
        call    attr_in
        and     al, 0xF7
        and     byte ptr [B_MODESET], 0xDF
        test    bl, 1
        jz      1f
        or      al, 0x08
        or      byte ptr [B_MODESET], 0x20
1:      mov     ah, al
        mov     al, 0x10
        jmp     attr_out

pal_get_reg:                            # 07h: BH := attribute register BL
        mov     al, bl
        call    attr_in
        mov     [bp + F_BH], al
        ret

pal_get_border:                         # 08h: BH := overscan
        mov     al, 0x11
        call    attr_in
        mov     [bp + F_BH], al
        ret

pal_get_all:                            # 09h: ES:DX <- attribute 00h-0Fh and 11h
        mov     di, dx
        xor     bl, bl
1:      mov     al, bl
        call    attr_in
        stosb
        inc     bl
        cmp     bl, 0x10
        jb      1b
        mov     al, 0x11
        call    attr_in
        stosb
        ret

pal_set_dac:                            # 10h: DAC[BX] := DH, CH, CL
        push    ss
        pop     es
        sub     sp, 4
        mov     si, sp
        mov     ss:[si], dh
        mov     ss:[si + 1], ch
        mov     ss:[si + 2], cl
        mov     al, bl
        mov     cx, 1
        call    dac_write
        add     sp, 4
        ret

pal_set_block:                          # 12h: DAC[BX..] := CX entries at ES:DX
        mov     si, dx
        mov     al, bl
        jmp     dac_write

pal_paging:                             # 13h: BL = 0: page mode BH; BL = 1: page BH
        mov     al, 0x10
        call    attr_in
        test    bl, bl
        jnz     1f
        and     al, 0x7F
        test    bh, 1
        jz      2f
        or      al, 0x80
2:      mov     ah, al
        mov     al, 0x10
        jmp     attr_out
1:      cmp     bl, 1
        jne     9f
        mov     ah, bh
        test    al, 0x80
        jnz     3f
        and     ah, 3                   # 4 pages of 64 entries
        shl     ah, 2
3:      and     ah, 0x0F
        mov     al, 0x14
        jmp     attr_out
9:      ret

pal_get_dac:                            # 15h: DH, CH, CL := DAC[BX]
        mov     dx, P_DAC_RI
        mov     al, bl
        out     dx, al
        add     dx, 2
        in      al, dx
        mov     [bp + F_DH], al
        in      al, dx
        mov     [bp + F_CH], al
        in      al, dx
        mov     [bp + F_CL], al
        ret

pal_get_block:                          # 17h: ES:DX <- CX entries from BX
        mov     di, dx
        mov     dx, P_DAC_RI
        mov     al, bl
        out     dx, al
        add     dx, 2
        jcxz    9f
1:      in      al, dx
        stosb
        in      al, dx
        stosb
        in      al, dx
        stosb
        loop    1b
9:      ret

pal_set_mask:                           # 18h
        mov     dx, P_PELMASK
        mov     al, bl
        out     dx, al
        ret

pal_get_mask:                           # 19h
        mov     dx, P_PELMASK
        in      al, dx
        mov     [bp + F_BL], al
        ret

pal_get_page:                           # 1Ah: BL = page mode, BH = current page
        mov     al, 0x10
        call    attr_in
        shr     al, 7
        mov     [bp + F_BL], al
        mov     bl, al
        mov     al, 0x14
        call    attr_in
        and     al, 0x0F
        test    bl, bl
        jnz     1f
        shr     al, 2
1:      mov     [bp + F_BH], al
        ret

pal_grey:                               # 1Bh: sum CX entries from BX to grey
        jcxz    9f
        push    ss
        pop     es
        sub     sp, 4
        mov     si, sp
1:      mov     dx, P_DAC_RI
        mov     al, bl
        out     dx, al
        add     dx, 2
        in      al, dx
        mov     ss:[si], al
        in      al, dx
        mov     ss:[si + 1], al
        in      al, dx
        mov     ss:[si + 2], al
        call    grey_of
        mov     dx, P_DAC_WI
        push    ax
        mov     al, bl
        out     dx, al
        pop     ax
        inc     dx
        out     dx, al
        out     dx, al
        out     dx, al
        inc     bx
        loop    1b
        add     sp, 4
9:      ret

        .section .rodata
pal_table:
        .word   pal_set_reg, pal_set_border, pal_set_all, pal_blink         # 00h-03h
        .word   fn_none, fn_none, fn_none                                   # 04h-06h
        .word   pal_get_reg, pal_get_border, pal_get_all                    # 07h-09h
        .word   fn_none, fn_none, fn_none, fn_none, fn_none, fn_none        # 0Ah-0Fh
        .word   pal_set_dac, fn_none, pal_set_block, pal_paging             # 10h-13h
        .word   fn_none, pal_get_dac, fn_none, pal_get_block                # 14h-17h
        .word   pal_set_mask, pal_get_mask, pal_get_page, pal_grey          # 18h-1Bh
        .text
