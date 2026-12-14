# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Cursor, pages, scrolling and character output (text modes; the graphics-mode paths call
# into gfx.S). DS = 40h throughout.

# ---------------------------------------------------------------- 01h cursor shape
fn_cursor_shape:
        call    set_cursor_shape
        ret

# CX = shape (CH start, CL end; CH bits 5-6 = 01b: cursor off). Stored as given in 40:60h;
# with cursor emulation on (40:87h bit 0 = 0) a CGA-style shape (lines 0-7) is scaled to
# the character height.
set_cursor_shape:
        push    ax
        push    bx
        push    cx
        push    dx
        mov     [B_CURTYPE], cx
        test    byte ptr [B_INFO], 0x01
        jnz     2f
        mov     bx, [B_POINTS]
        cmp     bx, 8
        jbe     2f
        cmp     cl, 8
        jae     2f
        cmp     ch, 0x20
        jae     2f
        # end' = (end + 1) * h / 8 - 1
        movzx   ax, cl
        inc     ax
        mul     bl
        shr     ax, 3
        dec     ax
        push    ax                      # new end
        mov     al, ch
        inc     al
        cmp     al, cl
        jne     1f
        # start = end - 1 (a two-line underline cursor): start' = (end + 1) * h / 8 - 2
        movzx   ax, cl
        inc     ax
        mul     bl
        shr     ax, 3
        sub     ax, 2
        jmp     3f
1:      # start' = (start + 1) * h / 8 - 1
        movzx   ax, ch
        inc     ax
        mul     bl
        shr     ax, 3
        dec     ax
3:      mov     ch, al
        pop     ax
        mov     cl, al
2:      mov     al, 0x0A
        mov     ah, ch
        call    crtc_out
        mov     al, 0x0B
        mov     ah, cl
        call    crtc_out
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

# ---------------------------------------------------------------- 02h / 03h cursor position
fn_set_cursor:
        cmp     bh, 7
        ja      9f
        movzx   si, bh
        shl     si, 1
        mov     [B_CURPOS + si], dx
        call    set_hw_cursor
9:      ret

fn_get_cursor:
        cmp     bh, 7
        ja      9f
        movzx   si, bh
        shl     si, 1
        mov     ax, [B_CURPOS + si]
        mov     [bp + F_DX], ax
        mov     ax, [B_CURTYPE]
        mov     [bp + F_CX], ax
9:      ret

# hardware cursor <- the cursor of page BH, if BH is the active page
set_hw_cursor:
        cmp     bh, [B_PAGE]
        jne     9f
        push    ax
        push    bx
        push    dx
        movzx   bx, bh
        shl     bx, 1
        mov     dx, [B_CURPOS + bx]
        movzx   ax, dh
        mul     byte ptr [B_COLS]
        movzx   bx, dl
        add     ax, bx
        mov     bx, [B_PAGESTART]
        shr     bx, 1
        add     bx, ax
        mov     al, 0x0E
        mov     ah, bh
        call    crtc_out
        mov     al, 0x0F
        mov     ah, bl
        call    crtc_out
        pop     dx
        pop     bx
        pop     ax
9:      ret

fn_lightpen:
        mov     byte ptr [bp + F_AH], 0
        ret

# ---------------------------------------------------------------- 05h active page
fn_set_page:
        cmp     al, 7
        ja      9f
        mov     [B_PAGE], al
        movzx   ax, al
        mul     word ptr [B_PAGELEN]
        mov     [B_PAGESTART], ax
        mov     bx, ax
        call    cur_model
        cmp     al, MM_MTEXT
        ja      1f
        shr     bx, 1                   # text: the CRTC counts words
1:      mov     al, 0x0C
        mov     ah, bh
        call    crtc_out
        mov     al, 0x0D
        mov     ah, bl
        call    crtc_out
        mov     bh, [B_PAGE]
        call    set_hw_cursor
9:      ret

# ---------------------------------------------------------------- 06h / 07h scroll
fn_scroll_up:
        xor     si, si
        jmp     scroll
fn_scroll_down:
        mov     si, 1
# AL = lines (0 = clear), BH = fill attribute, CH,CL = top,left, DH,DL = bottom,right,
# SI = 0 up / 1 down. Active page.
scroll:
        cmp     dh, [B_ROWS]
        jbe     1f
        mov     dh, [B_ROWS]
1:      mov     ah, [B_COLS]
        dec     ah
        cmp     dl, ah
        jbe     1f
        mov     dl, ah
1:      cmp     ch, dh
        ja      9f
        cmp     cl, dl
        ja      9f
        mov     ah, dh
        sub     ah, ch
        inc     ah                      # height
        test    al, al
        jz      2f
        cmp     al, ah
        jbe     3f
2:      mov     al, ah
3:      mov     ah, bh
        push    ax
        call    cur_model
        mov     bl, al
        pop     ax
        cmp     bl, MM_MTEXT
        jbe     text_scroll
        jmp     gfx_scroll
9:      ret

# AL = lines (1..height), AH = fill attribute, CX / DX = window (clipped), SI = direction
text_scroll:
        push    bp
        mov     bp, sp
        sub     sp, 16
        mov     [bp - 10], si           # direction
        mov     byte ptr [bp - 8], ' '
        mov     [bp - 7], ah            # fill word
        movzx   bx, al
        mov     [bp - 12], bx           # lines
        movzx   bx, dl
        sub     bl, cl
        inc     bx
        mov     [bp - 2], bx            # width in cells
        mov     bx, [B_COLS]
        shl     bx, 1
        mov     [bp - 4], bx            # stride
        movzx   bx, cl
        shl     bx, 1
        add     bx, [B_PAGESTART]
        mov     [bp - 6], bx            # base: column 'left' of row 0
        movzx   bx, ch
        mov     [bp - 14], bx           # top
        movzx   bx, dh
        mov     [bp - 16], bx           # bottom
        call    cur_vseg
        push    ds
        push    es
        pop     ds
        cmp     word ptr [bp - 10], 0
        jne     5f
        # up
        mov     bx, [bp - 14]
1:      cmp     bx, [bp - 16]
        jg      8f
        mov     di, bx
        imul    di, [bp - 4]
        add     di, [bp - 6]
        mov     ax, bx
        add     ax, [bp - 12]
        cmp     ax, [bp - 16]
        jg      2f
        mov     si, [bp - 12]
        imul    si, [bp - 4]
        add     si, di
        mov     cx, [bp - 2]
        rep movsw
        jmp     3f
2:      mov     cx, [bp - 2]
        mov     ax, [bp - 8]
        rep stosw
3:      inc     bx
        jmp     1b
        # down
5:      mov     bx, [bp - 16]
1:      cmp     bx, [bp - 14]
        jl      8f
        mov     di, bx
        imul    di, [bp - 4]
        add     di, [bp - 6]
        mov     ax, bx
        sub     ax, [bp - 12]
        cmp     ax, [bp - 14]
        jl      2f
        mov     si, [bp - 12]
        imul    si, [bp - 4]
        neg     si
        add     si, di
        mov     cx, [bp - 2]
        rep movsw
        jmp     3f
2:      mov     cx, [bp - 2]
        mov     ax, [bp - 8]
        rep stosw
3:      dec     bx
        jmp     1b
8:      pop     ds
        mov     sp, bp
        pop     bp
        ret

# ---------------------------------------------------------------- 08h / 09h / 0Ah
# DI = offset of the cell at the cursor of page BH, ES = video segment
cell_at_cursor:
        movzx   si, bh
        shl     si, 1
        mov     dx, [B_CURPOS + si]
cell_at:                                # DH,DL = row,column, BH = page
        push    ax
        movzx   ax, dh
        mul     byte ptr [B_COLS]
        movzx   di, dl
        add     di, ax
        shl     di, 1
        movzx   ax, bh
        mul     word ptr [B_PAGELEN]
        add     di, ax
        pop     ax
        jmp     cur_vseg

fn_read_char:
        push    ax
        call    cur_model
        cmp     al, MM_MTEXT
        pop     ax
        ja      gfx_read_char
        call    cell_at_cursor
        mov     ax, es:[di]
        mov     [bp + F_AX], ax
        ret

fn_write_char_attr:
        push    ax
        call    cur_model
        cmp     al, MM_MTEXT
        pop     ax
        ja      gfx_write_chars
        push    cx
        call    cell_at_cursor
        pop     cx
        mov     ah, bl
        rep stosw
        ret

fn_write_char:
        push    ax
        call    cur_model
        cmp     al, MM_MTEXT
        pop     ax
        ja      gfx_write_chars
        push    cx
        call    cell_at_cursor
        pop     cx
        jcxz    9f
1:      mov     es:[di], al
        add     di, 2
        loop    1b
9:      ret

# ---------------------------------------------------------------- 0Eh teletype
fn_teletype:
        call    tty_char
        ret

# AL = character, BL = colour (graphics). Active page, character only in text modes.
tty_char:
        mov     bh, [B_PAGE]
        xor     ch, ch
# AL = character, BL = attribute / colour, BH = page, CH bit 0 = write the attribute too
tty_out:
        movzx   si, bh
        shl     si, 1
        mov     dx, [B_CURPOS + si]
        cmp     al, 7
        je      9f
        cmp     al, 8
        je      tty_bs
        cmp     al, 13
        je      tty_cr
        cmp     al, 10
        je      tty_lf
        push    dx
        push    si
        push    ax
        call    cur_model
        cmp     al, MM_MTEXT
        pop     ax
        ja      2f
        call    cell_at                 # text
        mov     es:[di], al
        test    ch, 1
        jz      3f
        mov     es:[di + 1], bl
        jmp     3f
2:      push    bx
        push    cx
        mov     cx, 1
        call    gfx_char_at             # AL char, BL colour, DX position, BH page
        pop     cx
        pop     bx
3:      pop     si
        pop     dx
        inc     dl
        cmp     dl, [B_COLS]
        jb      tty_set
        xor     dl, dl
tty_lf:
        inc     dh
        cmp     dh, [B_ROWS]
        jbe     tty_set
        # scroll the page up by one line
        mov     dh, [B_ROWS]
        mov     [B_CURPOS + si], dx
        push    si
        push    dx
        push    bx
        call    cur_model
        mov     bh, 0                   # graphics: fill with colour 0
        cmp     al, MM_MTEXT
        ja      4f
        pop     bx
        push    bx
        call    cell_at                 # text: the attribute under the cursor
        mov     bh, es:[di + 1]
4:      mov     al, 1
        xor     cx, cx
        mov     dh, [B_ROWS]
        mov     dl, [B_COLS]
        dec     dl
        xor     si, si
        call    scroll
        pop     bx
        pop     dx
        pop     si
        jmp     tty_set
tty_bs:
        test    dl, dl
        jz      tty_set
        dec     dl
        jmp     tty_set
tty_cr:
        xor     dl, dl
tty_set:
        mov     [B_CURPOS + si], dx
        call    set_hw_cursor
9:      ret

# ---------------------------------------------------------------- 0Fh get mode
fn_get_mode:
        mov     al, [B_INFO]
        and     al, 0x80
        or      al, [B_MODE]
        mov     ah, [B_COLS]
        mov     [bp + F_AX], ax
        mov     al, [B_PAGE]
        mov     [bp + F_BH], al
        ret

# ---------------------------------------------------------------- 13h write string
# AL bit 0: move the cursor, bit 1: string holds { char, attribute } pairs; BH page,
# BL attribute, CX length, DH,DL position, ES:BP (caller's) string
fn_write_string:
        cmp     bh, 7
        ja      9f
        movzx   si, bh
        shl     si, 1
        push    word ptr [B_CURPOS + si]        # old position
        mov     [B_CURPOS + si], dx
        mov     di, [bp + F_BP]
        mov     ah, al
        jcxz    3f
1:      mov     es, [bp + F_ES]
        mov     al, es:[di]
        inc     di
        test    ah, 2
        jz      2f
        mov     bl, es:[di]
        inc     di
2:      push    ax
        push    cx
        push    di
        mov     bh, [bp + F_BH]
        mov     ch, 1
        call    tty_out
        pop     di
        pop     cx
        pop     ax
        loop    1b
3:      pop     dx
        test    ah, 1
        jnz     9f
        movzx   si, byte ptr [bp + F_BH]
        shl     si, 1
        mov     [B_CURPOS + si], dx
        mov     bh, [bp + F_BH]
        call    set_hw_cursor
9:      ret
