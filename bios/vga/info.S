# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# AH=12h (alternate select), 1Ah (display combination), 1Bh (state information),
# 1Ch (save / restore state). DS = 40h.

# ---------------------------------------------------------------- 12h
fn_alt_select:
        cmp     bl, 0x10
        je      alt_info
        cmp     bl, 0x20
        je      alt_ok
        cmp     bl, 0x30
        jb      9f
        cmp     bl, 0x36
        ja      9f
        movzx   si, bl
        sub     si, 0x30
        shl     si, 1
        jmp     word ptr cs:[alt_table + si]
9:      ret

alt_info:                               # BH = 0 colour, BL = 3 (256 KB), CH = features, CL = switches
        mov     word ptr [bp + F_BX], 0x0003
        mov     al, [B_SWITCHES]
        and     al, 0x0F
        mov     [bp + F_CL], al
        mov     byte ptr [bp + F_CH], 0
        ret

alt_lines:                              # 30h: text scan lines for the next mode set: AL = 0 200, 1 350, 2 400
        cmp     al, 2
        ja      9f
        mov     ah, [B_FLAGS]
        and     ah, 0x6F
        cmp     al, 1
        je      1f
        or      ah, 0x10                # 400
        test    al, al
        jnz     1f
        xor     ah, 0x90                # 200: bit 7 set, bit 4 clear
1:      mov     [B_FLAGS], ah
        jmp     alt_ok
9:      ret

alt_palload:                            # 31h: AL = 0 enable / 1 disable default palette loading
        and     byte ptr [B_FLAGS], 0xF7
        test    al, 1
        jz      alt_ok
        or      byte ptr [B_FLAGS], 0x08
        jmp     alt_ok

alt_video:                              # 32h: AL = 0 enable / 1 disable video addressing
        mov     dx, P_MISC_R
        in      al, dx
        and     al, 0xFD
        test    byte ptr [bp + F_AL], 1
        jnz     1f
        or      al, 0x02
1:      mov     dx, P_MISC_W
        out     dx, al
        jmp     alt_ok

alt_grey:                               # 33h: AL = 0 enable / 1 disable grey summing
        and     byte ptr [B_FLAGS], 0xFD
        test    al, 1
        jnz     alt_ok
        or      byte ptr [B_FLAGS], 0x02
        jmp     alt_ok

alt_cursor:                             # 34h: AL = 0 enable / 1 disable cursor emulation
        and     byte ptr [B_INFO], 0xFE
        test    al, 1
        jz      alt_ok
        or      byte ptr [B_INFO], 0x01
        jmp     alt_ok

alt_switch:                             # 35h: display switching - not supported
        mov     byte ptr [bp + F_AL], 0
        ret

alt_screen:                             # 36h: AL = 0 screen on / 1 off
        mov     al, 1
        call    seq_in
        and     al, 0xDF
        test    byte ptr [bp + F_AL], 1
        jz      1f
        or      al, 0x20
1:      mov     ah, al
        mov     al, 1
        call    seq_out
alt_ok:
        mov     byte ptr [bp + F_AL], 0x12
        ret

        .section .rodata
alt_table:
        .word   alt_lines, alt_palload, alt_video, alt_grey, alt_cursor, alt_switch, alt_screen
        .text

# ---------------------------------------------------------------- 1Ah
fn_dcc:
        cmp     al, 1
        ja      9f
        je      2f
        movzx   si, byte ptr [B_DCC]
        shl     si, 1
        mov     ax, cs:[dcc_table + 4 + si]
        mov     [bp + F_BX], ax
        jmp     8f
2:      xor     si, si                  # set: find BX in the table
1:      cmp     cs:[dcc_table + 4 + si], bx
        je      3f
        add     si, 2
        cmp     si, 0x20
        jb      1b
        jmp     8f
3:      shr     si, 1
        mov     ax, si
        mov     [B_DCC], al
8:      mov     byte ptr [bp + F_AL], 0x1A
9:      ret

# ---------------------------------------------------------------- 1Bh
fn_state_info:
        test    bx, bx
        jnz     9f
        mov     word ptr es:[di], offset static_func
        mov     es:[di + 2], cs
        mov     al, [B_MODE]
        mov     es:[di + 4], al
        push    di
        lea     si, [B_COLS]            # 40:4A-40:66 -> +05h-+21h
        add     di, 5
        mov     cx, 0x1D
        rep movsb
        pop     di
        mov     al, [B_ROWS]            # rows - 1, as the reference BIOSes return it
        mov     es:[di + 0x22], al
        mov     ax, [B_POINTS]
        mov     es:[di + 0x23], ax
        movzx   si, byte ptr [B_DCC]
        shl     si, 1
        mov     ax, cs:[dcc_table + 4 + si]
        mov     es:[di + 0x25], ax      # active / alternate display
        push    di
        call    cur_tables
        mov     bl, cs:[si + 7]         # colours
        pop     di
        mov     ax, 16
        cmp     bl, 1
        je      1f
        mov     ax, 0
        test    bl, bl
        jz      1f
        mov     ax, 4
        cmp     bl, 2
        je      1f
        mov     ax, 256
1:      cmp     byte ptr [B_MODE], 0x11
        jne     1f
        mov     ax, 2
1:      cmp     byte ptr [B_MODE], 0x06
        jne     1f
        mov     ax, 2
1:      mov     es:[di + 0x27], ax
        mov     al, 8                   # pages
        cmp     byte ptr [B_MODE], 0x03
        jbe     1f
        mov     al, 1
1:      mov     es:[di + 0x29], al
        mov     al, 2                   # scan lines: 0 200, 1 350, 2 400, 3 480
        mov     bl, [B_MODE]
        cmp     bl, 0x07
        jbe     2f
        mov     al, 0
        cmp     bl, 0x0F
        jb      2f
        cmp     bl, 0x13
        je      2f
        mov     al, 1
        cmp     bl, 0x11
        jb      2f
        mov     al, 3
2:      mov     es:[di + 0x2A], al
        push    di
        mov     al, 0x03                # character map select -> primary / secondary block
        call    seq_in
        pop     di
        mov     ah, al
        and     al, 0x03
        test    ah, 0x10
        jz      3f
        or      al, 0x04
3:      mov     es:[di + 0x2B], al
        mov     al, ah
        shr     al, 2
        and     al, 0x03
        test    ah, 0x20
        jz      3f
        or      al, 0x04
3:      mov     es:[di + 0x2C], al
        mov     al, [B_FLAGS]           # misc state
        mov     ah, al
        and     al, 0x0F                # grey sum (1), default palette (3) as in 40:89h
        and     al, 0x0A
        test    ah, 0x01
        jz      4f
        or      al, 0x01
4:      test    byte ptr [B_INFO], 0x01
        jnz     4f
        or      al, 0x10                # cursor emulation
4:      push    ax
        push    di
        mov     al, 0x10
        call    attr_in
        pop     di
        test    al, 0x08
        pop     ax
        jz      4f
        or      al, 0x20                # blink
4:      mov     es:[di + 0x2D], al
        mov     byte ptr es:[di + 0x31], 3      # 256 KB
        mov     byte ptr es:[di + 0x32], 0
        mov     byte ptr [bp + F_AL], 0x1B
9:      ret

# ---------------------------------------------------------------- 1Ch
# buffer: +0 offset of the hardware block, +2 BDA block, +4 DAC block, +6 SVGA block (0: not saved);
# the blocks follow from +20h.
        .set SV_HW, 0x48                # bytes: indices 4, misc, seq 5, CRTC 25, attr 21, GC 9, CRTC port 2
        .set SV_BDA, 0x31               # 40:49-40:66, 40:84-40:8A, 40:A8, INT 1Fh, INT 43h
        .set SV_DAC, 0x302              # pel mask, write index, 256 x 3
        .set SV_SVGA, 0x15              # (CX bit 3, VBE 4F04h) ASVGA registers 1-9, 40:B9h-40:BBh
fn_save_state:
        cmp     al, 2
        ja      9f
        test    al, al
        jnz     1f
        # size in 64-byte blocks
        mov     ax, 0x20
        test    cl, 1
        jz      2f
        add     ax, SV_HW
2:      test    cl, 2
        jz      2f
        add     ax, SV_BDA
2:      test    cl, 4
        jz      2f
        add     ax, SV_DAC
2:      test    cl, 8
        jz      2f
        add     ax, SV_SVGA
2:      add     ax, 63
        shr     ax, 6
        mov     [bp + F_BX], ax
        jmp     8f
1:      cmp     al, 1
        jne     restore_state
        mov     di, bx
        mov     word ptr es:[di], 0
        mov     word ptr es:[di + 2], 0
        mov     word ptr es:[di + 4], 0
        mov     word ptr es:[di + 6], 0
        lea     dx, [bx + 0x20]         # DX = next free offset
        test    cl, 1
        jz      3f
        mov     es:[bx], dx
        mov     di, dx
        pusha
        call    save_hw
        popa
        add     dx, SV_HW
3:      test    cl, 2
        jz      3f
        mov     es:[bx + 2], dx
        mov     di, dx
        pusha
        call    save_bda
        popa
        add     dx, SV_BDA
3:      test    cl, 4
        jz      3f
        mov     es:[bx + 4], dx
        mov     di, dx
        pusha
        call    save_dac
        popa
        add     dx, SV_DAC
3:      test    cl, 8
        jz      8f
        mov     es:[bx + 6], dx
        mov     di, dx
        pusha
        call    save_svga               # (vbe.S)
        popa
8:      mov     byte ptr [bp + F_AL], 0x1C
9:      ret

restore_state:
        # the saved offsets are used, whatever CX says
        mov     di, [bp + F_BX]
        mov     si, es:[di]
        test    si, si
        jz      3f
        call    restore_hw
3:      mov     di, [bp + F_BX]
        mov     si, es:[di + 2]
        test    si, si
        jz      3f
        call    restore_bda
3:      mov     di, [bp + F_BX]
        mov     si, es:[di + 4]
        test    si, si
        jz      3f
        call    restore_dac
3:      mov     di, [bp + F_BX]
        mov     si, es:[di + 6]
        test    si, si
        jz      3f
        call    restore_svga            # (vbe.S)
3:      mov     byte ptr [bp + F_AL], 0x1C
        ret

save_hw:                                # ES:DI
        push    di
        mov     dx, P_SEQ
        in      al, dx
        stosb
        mov     dx, [B_CRTC]
        in      al, dx
        stosb
        mov     dx, P_GC
        in      al, dx
        stosb
        xor     al, al                  # (attribute index: not readable here)
        stosb
        mov     dx, P_MISC_R
        in      al, dx
        stosb
        xor     ah, ah
1:      mov     al, ah
        call    seq_in
        stosb
        inc     ah
        cmp     ah, 5
        jb      1b
        xor     ah, ah
1:      mov     al, ah
        call    crtc_in
        stosb
        inc     ah
        cmp     ah, 0x19
        jb      1b
        xor     ah, ah
1:      mov     al, ah
        call    attr_in
        stosb
        inc     ah
        cmp     ah, 0x15
        jb      1b
        xor     ah, ah
1:      mov     al, ah
        call    gc_in
        stosb
        inc     ah
        cmp     ah, 9
        jb      1b
        mov     ax, [B_CRTC]
        stosw
        pop     di                      # restore the index registers we moved
        mov     dx, P_SEQ
        mov     al, es:[di + 0]
        out     dx, al
        mov     dx, [B_CRTC]
        mov     al, es:[di + 1]
        out     dx, al
        mov     dx, P_GC
        mov     al, es:[di + 2]
        out     dx, al
        ret

restore_hw:                             # ES:SI
        push    ds
        mov     dx, P_MISC_W
        mov     al, es:[si + 4]
        out     dx, al
        mov     ax, es:[si + 65]
        mov     [B_CRTC], ax
        mov     ax, 0x0100
        call    seq_out
        mov     bx, 1
1:      mov     al, bl
        mov     ah, es:[si + 5 + bx]
        call    seq_out
        inc     bx
        cmp     bx, 5
        jb      1b
        mov     ax, 0x0300
        call    seq_out
        mov     al, 0x11
        mov     ah, es:[si + 10 + 0x11]
        and     ah, 0x7F
        call    crtc_out
        xor     bx, bx
1:      mov     al, bl
        mov     ah, es:[si + 10 + bx]
        call    crtc_out
        inc     bx
        cmp     bx, 0x19
        jb      1b
        xor     bx, bx
1:      mov     al, bl
        mov     ah, es:[si + 35 + bx]
        call    attr_out
        inc     bx
        cmp     bx, 0x15
        jb      1b
        xor     bx, bx
1:      mov     al, bl
        mov     ah, es:[si + 56 + bx]
        call    gc_out
        inc     bx
        cmp     bx, 9
        jb      1b
        mov     dx, P_SEQ
        mov     al, es:[si + 0]
        out     dx, al
        mov     dx, [B_CRTC]
        mov     al, es:[si + 1]
        out     dx, al
        mov     dx, P_GC
        mov     al, es:[si + 2]
        out     dx, al
        pop     ds
        ret

save_bda:                               # ES:DI
        mov     si, B_MODE
        mov     cx, 0x1E
        rep movsb
        mov     si, B_ROWS
        mov     cx, 7
        rep movsb
        mov     si, B_SAVEPTR
        movsw
        movsw
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     si, 0x1F * 4
        movsw
        movsw
        mov     si, 0x43 * 4
        movsw
        movsw
        pop     ds
        ret

restore_bda:                            # ES:SI
        push    es
        push    ds
        push    es
        push    ds
        pop     es
        pop     ds                      # DS:SI = buffer, ES = 40h
        mov     di, B_MODE
        mov     cx, 0x1E
        rep movsb
        mov     di, B_ROWS
        mov     cx, 7
        rep movsb
        mov     di, B_SAVEPTR
        movsw
        movsw
        xor     ax, ax
        mov     es, ax
        mov     di, 0x1F * 4
        movsw
        movsw
        mov     di, 0x43 * 4
        movsw
        movsw
        pop     ds
        pop     es
        ret

save_dac:                               # ES:DI
        mov     dx, P_PELMASK
        in      al, dx
        stosb
        mov     dx, P_DAC_WI
        in      al, dx
        stosb
        mov     dx, P_DAC_RI
        xor     al, al
        out     dx, al
        add     dx, 2
        mov     cx, 768
1:      in      al, dx
        stosb
        loop    1b
        ret

restore_dac:                            # ES:SI
        mov     dx, P_PELMASK
        mov     al, es:[si]
        out     dx, al
        mov     dx, P_DAC_WI
        xor     al, al
        out     dx, al
        inc     dx
        add     si, 2
        mov     cx, 768
1:      mov     al, es:[si]
        out     dx, al
        inc     si
        loop    1b
        mov     dx, P_DAC_WI
        mov     al, es:[si - 768 - 1]
        out     dx, al
        ret
