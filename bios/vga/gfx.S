# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Graphics modes: pixels (0Ch / 0Dh), characters (09h / 0Ah / 0Eh / 13h, 08h) and scrolling,
# for the CGA (4, 5, 6), planar (0Dh-12h, 0Fh) and 256-colour (13h) memory models.
# DS = 40h. Graphics characters: foreground BL (bit 7: XOR), background colour 0.

# ---------------------------------------------------------------- pixel address
# CX = x, DX = y, BL = model -> ES:DI byte, CL = bit shift of the pixel (CGA: from the right;
# planar: AH = bit mask). Clobbers AX, CX, DX, DI.
pix_addr:
        cmp     bl, MM_CGA2
        ja      2f
        # CGA: bank = y & 1, row = y / 2 (80 bytes)
        mov     di, 0xB800
        mov     es, di
        mov     ax, dx
        shr     ax, 1
        imul    di, ax, 80
        test    dl, 1
        jz      1f
        add     di, 0x2000
1:      mov     ax, cx
        cmp     bl, MM_CGA4
        jne     1f
        shr     ax, 2
        add     di, ax
        and     cl, 3
        xor     cl, 3
        shl     cl, 1                   # shift = (3 - x % 4) * 2
        ret
1:      shr     ax, 3
        add     di, ax
        and     cl, 7
        xor     cl, 7                   # shift = 7 - x % 8
        ret
2:      mov     di, 0xA000
        mov     es, di
        cmp     bl, MM_LINEAR
        jne     3f
        imul    di, dx, 320
        add     di, cx
        ret
3:      mov     ax, dx                  # planar: y * bytes per line + x / 8 + page start
        mul     word ptr [B_COLS]
        mov     di, ax
        mov     ax, cx
        shr     ax, 3
        add     di, ax
        add     di, [B_PAGESTART]
        and     cl, 7
        mov     ah, 0x80
        shr     ah, cl
        ret

# ---------------------------------------------------------------- 0Ch / 0Dh
fn_put_pixel:                           # AL = colour (bit 7: XOR), BH = page, CX = x, DX = y
        mov     si, ax
        call    cur_model
        mov     bl, al
        cmp     bl, MM_MTEXT
        jbe     9f
        call    pix_addr
        mov     dl, [bp + F_AL]         # colour
        cmp     bl, MM_CGA2
        ja      3f
        mov     al, 1
        cmp     bl, MM_CGA4
        jne     1f
        mov     al, 3
1:      and     dl, al
        shl     al, cl                  # mask
        shl     dl, cl
        test    byte ptr [bp + F_AL], 0x80
        jz      2f
        xor     es:[di], dl
        ret
2:      not     al
        and     es:[di], al
        or      es:[di], dl
        ret
3:      mov     al, dl
        cmp     bl, MM_LINEAR
        jne     4f
        mov     es:[di], al             # 256 colours: bit 7 is colour, not XOR
        ret
4:      mov     dl, al
        mov     al, 8                   # bit mask
        call    gc_out
        mov     ax, 0x0205              # write mode 2
        call    gc_out
        mov     ax, 0x0003
        test    dl, 0x80
        jz      1f
        mov     ah, 0x18                # XOR
1:      call    gc_out
        mov     al, es:[di]             # latch
        mov     es:[di], dl
        mov     ax, 0x0003
        call    gc_out
        mov     ax, 0xFF08
        call    gc_out
        mov     ax, 0x0005
        call    gc_out
9:      ret

fn_get_pixel:                           # -> AL = colour
        call    cur_model
        mov     bl, al
        cmp     bl, MM_MTEXT
        jbe     9f
        call    pix_addr
        mov     al, es:[di]
        cmp     bl, MM_CGA2
        ja      3f
        shr     al, cl
        and     al, 1
        cmp     bl, MM_CGA4
        jne     8f
        mov     al, es:[di]
        shr     al, cl
        and     al, 3
        jmp     8f
3:      cmp     bl, MM_LINEAR
        je      8f
        mov     bh, ah                  # planar: one bit from each plane
        xor     dl, dl
        mov     cx, 3
1:      mov     al, 4
        mov     ah, cl
        call    gc_out
        shl     dl, 1
        test    es:[di], bh
        jz      2f
        or      dl, 1
2:      dec     cx
        jns     1b
        mov     ax, 0x0004
        call    gc_out
        mov     al, dl
8:      mov     [bp + F_AL], al
9:      ret

# ---------------------------------------------------------------- characters
# FS:SI -> glyph of AL, CX = height (the 'points' of the mode); CGA modes take 80h-FFh from
# INT 1Fh. Clobbers AX.
glyph_ptr:
        push    es
        push    bx
        push    dx
        xor     bx, bx
        mov     es, bx
        mov     cx, [B_POINTS]
        movzx   si, al
        push    ax
        call    cur_model
        mov     bl, al
        pop     ax
        cmp     bl, MM_CGA2
        ja      1f
        test    al, 0x80
        jz      1f
        lfs     si, es:[0x1F * 4]
        and     ax, 0x7F
        shl     ax, 3
        add     si, ax
        jmp     2f
1:      lfs     bx, es:[0x43 * 4]
        movzx   ax, al
        mul     cx
        add     ax, bx
        mov     si, ax
2:      pop     dx
        pop     bx
        pop     es
        ret

gfx_write_chars:                        # 09h / 0Ah: AL char, BL colour, BH page, CX count
        movzx   si, bh
        shl     si, 1
        mov     dx, [B_CURPOS + si]
# AL = character, BL = colour, DH,DL = row,column, BH = page, CX = count
gfx_char_at:
        pusha
        push    es
        push    fs
        jcxz    9f
        push    cx
        call    glyph_ptr               # FS:SI glyph, CX height
        mov     bp, cx                  # BP = height
        pop     cx
        call    cur_model
        mov     bh, al                  # BH = model
1:      push    cx
        push    dx
        push    si
        call    gfx_cell
        pop     si
        pop     dx
        pop     cx
        inc     dl
        loop    1b
9:      pop     fs
        pop     es
        popa
        ret

# one cell: FS:SI glyph, BP height, BL colour, BH model, DH,DL row,column
gfx_cell:
        push    dx
        movzx   ax, dh
        mul     bp                      # first pixel row
        mov     di, ax
        pop     dx
        cmp     bh, MM_LINEAR
        je      cell_linear
        cmp     bh, MM_CGA2
        jbe     cell_cga
        # planar: byte = y * bytes per line + column
        push    dx
        mov     ax, di
        mul     word ptr [B_COLS]
        pop     dx
        movzx   di, dl
        add     di, ax
        add     di, [B_PAGESTART]
        mov     ax, 0xA000
        mov     es, ax
        mov     dl, bl                  # colour
        mov     ax, 0x0F01              # set/reset on all planes
        call    gc_out
        test    dl, 0x80
        jz      2f
        mov     ax, 0x1803              # XOR
        call    gc_out
2:      mov     cx, bp
3:      mov     dh, fs:[si]
        inc     si
        test    dl, 0x80
        jnz     4f
        mov     ax, 0x0000              # background: clear the 8 pixels
        call    gc_out
        mov     ax, 0xFF08
        call    gc_out
        mov     es:[di], al
        mov     al, es:[di]             # latch the cleared byte
4:      mov     al, 0
        mov     ah, dl
        and     ah, 0x0F
        call    gc_out
        mov     al, 8
        mov     ah, dh
        call    gc_out
        test    dl, 0x80
        jz      5f
        mov     al, es:[di]             # XOR: latch the old byte
5:      mov     es:[di], al
        add     di, [B_COLS]
        loop    3b
        mov     ax, 0x0000
        call    gc_out
        mov     ax, 0x0001
        call    gc_out
        mov     ax, 0x0003
        call    gc_out
        mov     ax, 0xFF08
        call    gc_out
        ret

cell_cga:                               # DI = first pixel row
        mov     ax, 0xB800
        mov     es, ax
        mov     cx, bp
1:      push    cx
        push    di
        mov     ax, di                  # y -> bank and row
        shr     ax, 1
        imul    ax, ax, 80
        test    di, 1
        jz      2f
        add     ax, 0x2000
2:      mov     di, ax
        mov     dh, fs:[si]
        inc     si
        cmp     bh, MM_CGA4
        je      3f
        movzx   ax, dl                  # mode 6: one byte per cell
        add     di, ax
        mov     al, dh
        test    bl, 1
        jnz     6f
        xor     al, al
6:      test    bl, 0x80
        jz      7f
        xor     es:[di], al
        jmp     8f
7:      mov     es:[di], al
        jmp     8f
3:      movzx   ax, dl                  # modes 4 / 5: two bytes per cell
        shl     ax, 1
        add     di, ax
        mov     cx, 8                   # expand 8 bits to 8 x 2 bits of colour
        xor     ax, ax
4:      shl     ax, 2
        shl     dh, 1
        jnc     5f
        mov     ch, bl
        and     ch, 3
        or      al, ch
        xor     ch, ch
5:      dec     cl
        jnz     4b
        xchg    al, ah                  # first byte = left pixels
        test    bl, 0x80
        jz      7f
        xor     es:[di], ax
        jmp     8f
7:      mov     es:[di], ax
8:      pop     di
        pop     cx
        inc     di
        loop    1b
        ret

cell_linear:                            # DI = first pixel row; 8 bytes per cell row
        imul    di, di, 320
        movzx   ax, dl
        shl     ax, 3
        add     di, ax
        mov     ax, 0xA000
        mov     es, ax
        mov     cx, bp
1:      mov     dh, fs:[si]
        inc     si
        push    cx
        mov     cx, 8
2:      xor     al, al              # 256 colours: BL is the colour (no XOR)
        shl     dh, 1
        jnc     3f
        mov     al, bl
3:      mov     es:[di], al
        inc     di
        loop    2b
        pop     cx
        add     di, 320 - 8
        loop    1b
        ret

# 08h in graphics modes: match the cell at the cursor of page BH against the font
gfx_read_char:
        movzx   si, bh
        shl     si, 1
        mov     dx, [B_CURPOS + si]
        push    fs
        sub     sp, 16
        mov     di, sp                  # SS:DI = the cell's pattern (one byte per row)
        call    cur_model
        mov     bh, al
        mov     cx, [B_POINTS]
        cmp     cx, 16
        jbe     1f
        mov     cx, 16
1:      push    cx
        push    di
        call    cell_pattern
        pop     di
        pop     cx
        # compare with the 256 glyphs (CGA: 128 + INT 1Fh)
        xor     bx, bx
2:      mov     al, bl
        push    cx
        call    glyph_ptr               # FS:SI, CX = height
        pop     cx
        push    cx
        push    di
3:      mov     al, fs:[si]
        cmp     al, ss:[di]
        jne     4f
        inc     si
        inc     di
        loop    3b
        pop     di                      # all rows equal
        pop     cx
        jmp     5f
4:      pop     di
        pop     cx
        inc     bx
        cmp     bx, 256
        jb      2b
        xor     bx, bx
5:      mov     [bp + F_AL], bl
        mov     byte ptr [bp + F_AH], 0
        add     sp, 16
        pop     fs
        ret

# SS:DI <- CX rows of the cell at DH,DL (1 = pixel not 0), BH = model
cell_pattern:
        push    bp
        push    dx
        movzx   ax, dh
        mul     cx
        mov     bp, ax                  # y
        pop     dx
1:      push    cx
        push    dx
        cmp     bh, MM_LINEAR
        jne     2f
        mov     ax, 0xA000              # 13h: 8 bytes
        mov     es, ax
        imul    si, bp, 320
        movzx   ax, dl
        shl     ax, 3
        add     si, ax
        mov     cx, 8
        xor     ah, ah
3:      shl     ah, 1
        cmp     byte ptr es:[si], 0
        je      4f
        or      ah, 1
4:      inc     si
        loop    3b
        jmp     8f
2:      cmp     bh, MM_CGA2
        ja      5f
        mov     ax, 0xB800              # CGA
        mov     es, ax
        mov     ax, bp
        shr     ax, 1
        imul    si, ax, 80
        test    bp, 1
        jz      6f
        add     si, 0x2000
6:      movzx   ax, dl
        cmp     bh, MM_CGA4
        jne     7f
        shl     ax, 1
        add     si, ax
        mov     cx, es:[si]
        xchg    cl, ch                  # CX = 8 pixels x 2 bits, left first
        mov     dh, 8
        xor     ah, ah
9:      shl     ah, 1
        test    cx, 0xC000
        jz      10f
        or      ah, 1
10:     shl     cx, 2
        dec     dh
        jnz     9b
        jmp     8f
7:      add     si, ax
        mov     ah, es:[si]
        jmp     8f
5:      movzx   si, dl                  # planar: read mode 1, colour don't care 0 -> all match
        mov     ax, bp
        mul     word ptr [B_COLS]
        add     si, ax
        add     si, [B_PAGESTART]
        mov     ax, 0xA000
        mov     es, ax
        mov     ax, 0x0002              # colour compare 0
        call    gc_out
        mov     ax, 0x0F07              # colour don't care: all planes
        call    gc_out
        mov     ax, 0x0805              # read mode 1
        call    gc_out
        mov     ah, es:[si]
        not     ah                      # 1 = pixel not 0
        push    ax
        mov     ax, 0x0005
        call    gc_out
        mov     ax, 0x0F07
        call    gc_out
        pop     ax
8:      mov     ss:[di], ah
        inc     di
        inc     bp
        pop     dx
        pop     cx
        dec     cx
        jnz     1b
        pop     bp
        ret

# ---------------------------------------------------------------- scrolling
# AL = lines, AH = fill colour, CX / DX = window (clipped), SI = 0 up / 1 down; BL = model
gfx_scroll:
        push    bp
        mov     bp, sp
        sub     sp, 20
        mov     [bp - 2], si            # direction
        mov     [bp - 4], bl            # model
        movzx   si, al
        mov     [bp - 6], si            # lines
        mov     al, ah                  # fill byte per model
        cmp     bl, MM_LINEAR
        je      1f
        cmp     bl, MM_CGA4
        jne     2f
        and     ax, 3
        imul    ax, ax, 0x55
        jmp     1f
2:      cmp     bl, MM_CGA2
        jne     3f
        and     al, 1
        neg     al
        jmp     1f
3:
1:      mov     [bp - 8], al            # fill
        mov     ax, 1                   # bytes per cell
        cmp     bl, MM_CGA4
        jne     1f
        mov     ax, 2
1:      cmp     bl, MM_LINEAR
        jne     1f
        mov     ax, 8
1:      mov     [bp - 10], ax           # bytes per cell
        movzx   si, dl
        movzx   di, cl
        sub     si, di
        inc     si
        imul    si, ax
        mov     [bp - 12], si           # bytes per pixel row of the window
        imul    di, ax
        mov     [bp - 14], di           # x offset of the window
        movzx   ax, ch
        mov     [bp - 16], ax           # top
        movzx   ax, dh
        mov     [bp - 18], ax           # bottom
        mov     ax, [B_POINTS]
        mov     [bp - 20], ax           # pixel rows per character row
        # planar: write mode 1 for the copies (latches), set/reset for the fill
        cmp     byte ptr [bp - 4], MM_PLANAR
        jb      1f
        cmp     byte ptr [bp - 4], MM_MONOG
        ja      1f
        mov     al, 0
        mov     ah, [bp - 8]
        call    gc_out
        mov     ax, 0x0F01
        call    gc_out
1:      cmp     word ptr [bp - 2], 0
        jne     5f
        mov     bx, [bp - 16]           # up
2:      cmp     bx, [bp - 18]
        jg      8f
        mov     ax, bx
        add     ax, [bp - 6]
        cmp     ax, [bp - 18]
        jg      3f
        call    scroll_copy_row         # AX = source character row, BX = destination
        jmp     4f
3:      call    scroll_fill_row
4:      inc     bx
        jmp     2b
5:      mov     bx, [bp - 18]           # down
6:      cmp     bx, [bp - 16]
        jl      8f
        mov     ax, bx
        sub     ax, [bp - 6]
        cmp     ax, [bp - 16]
        jl      7f
        call    scroll_copy_row
        jmp     9f
7:      call    scroll_fill_row
9:      dec     bx
        jmp     6b
8:      mov     ax, 0x0000
        call    gc_out
        mov     ax, 0x0001
        call    gc_out
        call    gc5_restore
        mov     sp, bp
        pop     bp
        ret

# GC 5 (write / read mode, shift mode) back to the current mode's table value
gc5_restore:
        pusha
        call    cur_tables
        mov     al, 5
        mov     ah, cs:[di + 55 + 5]
        call    gc_out
        popa
        ret

# offset of pixel row AX (window x offset included) -> DI; ES = video segment
scroll_row_off:
        push    dx
        push    ax
        mov     dl, [bp - 4]
        cmp     dl, MM_LINEAR
        jne     1f
        imul    di, ax, 320
        mov     ax, 0xA000
        jmp     3f
1:      cmp     dl, MM_CGA2
        ja      2f
        mov     di, ax
        shr     di, 1
        imul    di, di, 80
        test    al, 1
        jz      4f
        add     di, 0x2000
4:      mov     ax, 0xB800
        jmp     3f
2:      mul     word ptr [B_COLS]
        mov     di, ax
        add     di, [B_PAGESTART]
        mov     ax, 0xA000
3:      mov     es, ax
        add     di, [bp - 14]
        pop     ax
        pop     dx
        ret

# copy character row AX to character row BX
scroll_copy_row:
        pusha
        push    ds
        mul     word ptr [bp - 20]
        mov     si, ax                  # source pixel row
        mov     ax, bx
        mul     word ptr [bp - 20]
        mov     bx, ax                  # destination pixel row
        mov     cx, [bp - 20]
        cmp     byte ptr [bp - 4], MM_PLANAR
        jb      1f
        cmp     byte ptr [bp - 4], MM_MONOG
        ja      1f
        mov     ax, 0x0105              # planar: write mode 1 (latch copy)
        call    gc_out
1:      push    cx
        mov     ax, si
        call    scroll_row_off
        mov     dx, di
        mov     ax, bx
        call    scroll_row_off
        push    si
        mov     si, dx
        mov     cx, [bp - 12]
        push    es
        pop     ds
        rep movsb
        mov     ax, 0x40
        mov     ds, ax
        pop     si
        inc     si
        inc     bx
        pop     cx
        loop    1b
        call    gc5_restore
        pop     ds
        popa
        ret

# fill character row BX
scroll_fill_row:
        pusha
        mov     ax, bx
        mul     word ptr [bp - 20]
        mov     bx, ax
        mov     cx, [bp - 20]
1:      push    cx
        mov     ax, bx
        call    scroll_row_off
        mov     cx, [bp - 12]
        mov     al, [bp - 8]
        rep stosb
        inc     bx
        pop     cx
        loop    1b
        popa
        ret
