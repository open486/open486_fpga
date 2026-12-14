# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# AH=00h set mode, and the helpers that find the current mode's tables.

# CS:SI = mode info entry of the current mode (40:49), CS:DI = its parameter table entry.
# CF set if the mode is not one of ours (then SI / DI point at mode 03h's).
cur_tables:
        mov     al, [B_MODE]
mode_tables:                            # AL = mode
        push    bx
        and     al, 0x7F
        cmp     al, 0x13
        ja      2f
        movzx   bx, al
        shl     bx, 3
        lea     si, [modeinfo + bx]
        cmp     byte ptr cs:[si], 0xFF
        je      2f
        movzx   bx, byte ptr cs:[si]
        shl     bx, 6
        lea     di, [param_table + bx]
        clc
        pop     bx
        ret
2:      lea     si, [modeinfo + 3 * 8]
        lea     di, [param_table + 0x18 * 64]
        stc
        pop     bx
        ret

# AL = memory model of the current mode
cur_model:
        push    si
        push    di
        call    cur_tables
        mov     al, cs:[si + 1]
        pop     di
        pop     si
        ret

# ES = video segment of the current mode
cur_vseg:
        push    ax
        push    si
        push    di
        call    cur_tables
        mov     ah, cs:[si + 2]
        xor     al, al
        mov     es, ax
        pop     di
        pop     si
        pop     ax
        ret

fn_set_mode:
        call    set_mode
        jc      9f
        mov     al, [B_MODE]            # AL on return: 30h (text / CGA), 3Fh (mode 6), 20h (others)
        mov     ah, 0x20
        cmp     al, 0x07
        ja      1f
        mov     ah, 0x30
        cmp     al, 0x06
        jne     1f
        mov     ah, 0x3F
1:      mov     [bp + F_AL], ah
9:      ret

# set mode AL (bit 7: keep video memory). DS = 40h. Clobbers AX BX CX DX SI DI ES.
set_mode:
        push    bp
        mov     bp, ax                  # BP low = requested mode with its bit 7
        call    mode_tables
        jc      9f
        and     al, 0x7F
        mov     [B_MODE], al
        mov     byte ptr [B_VBEFLAG], 0         # a standard mode (4F02h sets it again for its own)
        and     byte ptr [B_INFO], 0x7F
        test    bp, 0x80
        jz      1f
        or      byte ptr [B_INFO], 0x80
1:      call    asvga_off
        # (the equipment word is left alone, as both reference BIOSes do - also for mode 7)
        call    load_regs               # CS:DI -> the hardware (video left off)

        # ---- BDA
        movzx   ax, byte ptr cs:[di]
        mov     [B_COLS], ax
        mov     ax, cs:[di + 3]
        mov     [B_PAGELEN], ax
        xor     ax, ax
        mov     [B_PAGESTART], ax
        mov     [B_PAGE], al
        push    di
        push    ds
        pop     es
        mov     di, B_CURPOS
        mov     cx, 8
        rep stosw
        pop     di
        mov     al, cs:[di + 1]
        mov     [B_ROWS], al
        movzx   ax, byte ptr cs:[di + 2]
        mov     [B_POINTS], ax
        mov     ax, 0x3D4
        test    byte ptr cs:[di + 9], 1
        jnz     1f
        mov     ax, 0x3B4
1:      mov     [B_CRTC], ax
        mov     al, cs:[si + 4]
        mov     [B_MODESET], al
        mov     al, cs:[si + 5]
        mov     [B_CGAPAL], al

        # ---- DAC
        test    byte ptr [B_FLAGS], 0x08
        jnz     4f
        mov     dx, P_PELMASK
        mov     al, 0xFF
        out     dx, al
        push    cs
        pop     es
        movzx   bx, byte ptr cs:[si + 3]
        shl     bx, 2
        mov     cx, cs:[dac_tables + bx + 2]    # entries
        push    si
        mov     si, cs:[dac_tables + bx]
        xor     al, al
        call    dac_write
        pop     si
        mov     al, cs:[dac_tables + bx + 2]    # the rest of the 256 entries: 0
        movzx   cx, al
        neg     cx
        add     cx, 256
        jz      4f
        mov     dx, P_DAC_WI
        out     dx, al
        inc     dx
        xor     al, al
3:      out     dx, al
        out     dx, al
        out     dx, al
        loop    3b

        # ---- clear video memory
4:      test    bp, 0x80
        jnz     6f
        mov     ah, cs:[si + 2]
        xor     al, al
        mov     es, ax
        push    di
        xor     di, di
        mov     bl, cs:[si + 1]
        mov     cx, 0x4000              # text / CGA: 32 KB
        mov     ax, 0x0720
        cmp     bl, MM_MTEXT
        jbe     5f
        xor     ax, ax
        cmp     bl, MM_CGA2
        jbe     5f
        mov     cx, 0x8000              # A0000h: 64 KB (all planes enabled)
5:      rep stosw
        pop     di

        # ---- text modes: font and cursor
6:      mov     bl, cs:[si + 1]
        cmp     bl, MM_MTEXT
        ja      7f
        push    si
        push    di
        mov     bh, cs:[di + 2]         # character height
        xor     bl, bl
        call    load_rom_font
        mov     cx, 0x0607
        call    set_cursor_shape
        pop     di
        pop     si

        # ---- INT 43h: the graphics font of this mode
7:      xor     ax, ax
        mov     es, ax
        mov     al, cs:[si + 6]
        lea     bx, font8
        cmp     al, 8
        je      8f
        lea     bx, font14
        cmp     al, 14
        je      8f
        lea     bx, font16
8:      mov     es:[0x43 * 4], bx
        mov     es:[0x43 * 4 + 2], cs

        # ---- video on
        mov     ah, cs:[di + 5]         # sequencer 1 from the table (screen on)
        mov     al, 1
        call    seq_out
        call    attr_reset
        mov     dx, P_ATTR
        mov     al, 0x20
        out     dx, al
        clc
9:      pop     bp
        ret

# program sequencer, misc, CRTC, attribute and GC from the parameter entry at CS:DI.
# Video is left off (attribute index without bit 5, sequencer screen-off bit set).
load_regs:
        push    si
        push    bx
        mov     bx, di
        mov     ax, 0x0100              # sequencer synchronous reset
        call    seq_out
        mov     ah, cs:[di + 5]
        or      ah, 0x20                # screen off while programming
        mov     al, 1
        call    seq_out
        mov     si, 2
1:      mov     ax, si
        mov     ah, cs:[bx + 4 + si]
        call    seq_out
        inc     si
        cmp     si, 5
        jb      1b
        mov     dx, P_MISC_W
        mov     al, cs:[di + 9]
        out     dx, al
        mov     ax, 0x0300              # sequencer running
        call    seq_out
        # CRTC: port from misc bit 0
        mov     dx, 0x3D4
        test    byte ptr cs:[di + 9], 1
        jnz     2f
        mov     dx, 0x3B4
2:      mov     [B_CRTC], dx
        mov     al, 0x11                # unlock CRTC 0-7
        call    crtc_in
        mov     ah, al
        and     ah, 0x7F
        mov     al, 0x11
        call    crtc_out
        xor     si, si
3:      mov     ax, si
        mov     ah, cs:[bx + 10 + si]
        call    crtc_out
        inc     si
        cmp     si, 0x19
        jb      3b
        # attribute 0-13h, 14h = 0 (index written without bit 5: video stays off)
        call    attr_reset
        mov     dx, P_ATTR
        xor     si, si
4:      mov     ax, si
        out     dx, al
        mov     al, cs:[bx + 35 + si]
        out     dx, al
        inc     si
        cmp     si, 0x14
        jb      4b
        mov     al, 0x14
        out     dx, al
        xor     al, al
        out     dx, al
        # GC 0-8
        xor     si, si
5:      mov     ax, si
        mov     ah, cs:[bx + 55 + si]
        call    gc_out
        inc     si
        cmp     si, 9
        jb      5b
        pop     bx
        pop     si
        ret
