# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Picture position (docs/SYS_BIOS.md "Display position"): for VGA-to-HDMI / capture adapters that sample the picture
# off-centre. One offset per group of video modes, in the DISPI registers 20h-24h (hw/rtl/port/dispi.v):
#   0 720x400 text   1 640x400 / 320x200 graphics   2 640x480 (VGA and Windows)   3 800x600   4 1024x768
# H = pixels right, V = lines down (signed; 0 = the standard VGA / VESA position). The line and frame lengths stay
# the same: only where the picture sits against the syncs changes - a monitor shows it off-centre by as much.
# Kept in E_POS (EBDA, 10 bytes: H, V per group), CMOS 50h-5Bh (50h 'P', 51h-5Ah the values, 5Bh the 8-bit sum of
# 50h-5Ah: through resets) and a settings flash record of type 2 (nv.S: through power-off). Setup changes them
# live: each mode is shown with a test pattern while the arrow keys move it.

        .set POS_N,    5
        .set PO_GDT,   E_TMP + 0x100            # INT 15h AH=87h descriptors (48 bytes)
        .set PO_BUF,   0x2000                   # row buffers for the DISPI modes: 2000:0000 edge row, 2000:0800 other rows

# ---------------------------------------------------------------- POST
# E_POS from CMOS, else from the newest flash record (then into CMOS too), else 0; into the hardware
pos_init:
        push    ds
        EBDA_SEG ds
        call    pos_from_cmos
        jnc     2f
        call    nv_present
        jc      2f
        call    nv_scan
        jc      2f
        cmp     word ptr ds:[NV_PBEST], 0xFFFF
        je      2f
        call    pos_unpack                      # NV_PREC -> E_POS
        call    pos_cmos_store
2:      call    pos_apply
        pop     ds
        ret

# E_POS <- CMOS 50h-5Ah (DS = EBDA); CF = no valid block: E_POS = 0
pos_from_cmos:
        push    bx
        push    dx
        push    si
        mov     bl, 0x50
        xor     dl, dl                          # sum
        mov     si, E_POS
1:      mov     al, bl
        call    cmos_read
        cmp     bl, 0x50
        je      2f
        cmp     bl, 0x5B
        je      3f
        mov     ds:[si], al
        inc     si
2:      add     dl, al
        inc     bl
        jmp     1b
3:      cmp     al, dl                          # checksum
        jne     8f
        mov     al, 0x50
        call    cmos_read
        cmp     al, 'P'
        jne     8f
        call    pos_clamp_all
        clc
        jmp     9f
8:      call    pos_zero
        stc
9:      pop     si
        pop     dx
        pop     bx
        ret

pos_zero:
        push    di
        push    cx
        mov     di, E_POS
        mov     cx, POS_N * 2
1:      mov     byte ptr ds:[di], 0
        inc     di
        loop    1b
        pop     cx
        pop     di
        ret

# E_POS -> CMOS 50h-5Bh (DS = EBDA)
pos_cmos_store:
        push    bx
        push    dx
        push    si
        mov     al, 0x50
        mov     ah, 'P'
        call    cmos_write
        mov     dl, 'P'
        mov     bl, 0x51
        mov     si, E_POS
1:      mov     ah, ds:[si]
        add     dl, ah
        mov     al, bl
        call    cmos_write
        inc     si
        inc     bl
        cmp     bl, 0x5B
        jb      1b
        mov     ah, dl
        mov     al, 0x5B
        call    cmos_write
        pop     si
        pop     dx
        pop     bx
        ret

# E_POS -> DISPI 20h-24h (DS = EBDA)
pos_apply:
        push    ax
        push    bx
        push    dx
        xor     bx, bx
1:      mov     dx, 0x1CE
        lea     ax, [bx + 0x20]
        out     dx, ax
        inc     dx
        shl     bx, 1
        mov     ax, ds:[E_POS + bx]             # { V, H }
        shr     bx, 1
        out     dx, ax
        inc     bx
        cmp     bx, POS_N
        jb      1b
        pop     dx
        pop     bx
        pop     ax
        ret

# every value within its group's limits
pos_clamp_all:
        push    bx
        xor     bx, bx
1:      call    pos_clamp
        inc     bx
        cmp     bx, POS_N
        jb      1b
        pop     bx
        ret
# group BX's H / V within the limits the timing allows (the picture must not run into the syncs)
pos_clamp:
        push    ax
        push    si
        mov     si, bx
        shl     si, 1
        mov     al, ds:[E_POS + si]
        cmp     al, -15
        jge     1f
        mov     al, -15
1:      cmp     al, 15
        jle     2f
        mov     al, 15
2:      mov     ds:[E_POS + si], al
        mov     al, ds:[E_POS + si + 1]
        cmp     al, -15
        jge     3f
        mov     al, -15
3:      cmp     al, cs:[pos_vmax + bx]
        jle     4f
        mov     al, cs:[pos_vmax + bx]
4:      mov     ds:[E_POS + si + 1], al
        pop     si
        pop     ax
        ret

# flash record (nv.S, type 2): the ten values + 16 (5 bits each, group 0's H lowest) in bytes 6-12
pos_pack:
        push    ebx
        push    cx
        push    si
        mov     byte ptr ds:[NV_NEW + 2], 2
        mov     byte ptr ds:[NV_NEW + 3], 0
        xor     eax, eax
        xor     edx, edx
        mov     si, E_POS + POS_N * 2 - 1
        mov     cx, POS_N * 2
1:      shld    edx, eax, 5
        shl     eax, 5
        mov     bl, ds:[si]
        add     bl, 16
        movzx   ebx, bl
        and     bl, 0x1F
        or      eax, ebx
        dec     si
        loop    1b
        mov     ds:[NV_NEW + 6], eax
        mov     ds:[NV_NEW + 10], edx           # (bits 32-49: byte 13 stays 0)
        pop     si
        pop     cx
        pop     ebx
        ret
pos_unpack:
        push    cx
        push    di
        mov     eax, ds:[NV_PREC + 6]
        mov     edx, ds:[NV_PREC + 10]
        mov     di, E_POS
        mov     cx, POS_N * 2
1:      mov     bl, al
        and     bl, 0x1F
        sub     bl, 16
        mov     ds:[di], bl
        inc     di
        shrd    eax, edx, 5
        shr     edx, 5
        loop    1b
        call    pos_clamp_all
        pop     di
        pop     cx
        ret

# ---------------------------------------------------------------- Setup: the list of mode groups
        .set SP_SEL,   E_TMP + 19       # the selected group (Setup's working area, cleared on entry)
        .set SP_ROW0,  6                # the list: rows 6-10

su_pos:
        call    sp_frame
1:      call    sp_items
        xor     ah, ah
        int     0x16
        cmp     ah, 0x48                        # Up
        jne     2f
        dec     byte ptr ds:[SP_SEL]
        jns     1b
        mov     byte ptr ds:[SP_SEL], POS_N - 1
        jmp     1b
2:      cmp     ah, 0x50                        # Down
        jne     3f
        inc     byte ptr ds:[SP_SEL]
        cmp     byte ptr ds:[SP_SEL], POS_N
        jb      1b
        mov     byte ptr ds:[SP_SEL], 0
        jmp     1b
3:      cmp     al, '0'                         # 0: this group back to the standard position
        jne     4f
        movzx   bx, byte ptr ds:[SP_SEL]
        shl     bx, 1
        mov     word ptr ds:[E_POS + bx], 0
        call    pos_apply
        mov     byte ptr ds:[SU_PCHG], 1
        jmp     1b
4:      cmp     al, 13                          # Enter: show the mode, adjust
        jne     5f
        call    sp_adjust
        call    sp_frame
        jmp     1b
5:      cmp     al, 27                          # Esc: back to Setup
        jne     1b
        ret

sp_frame:
        mov     ax, 0x0003
        int     0x10
        mov     ah, 0x01                        # no cursor
        mov     cx, 0x2000
        int     0x10
        mov     ax, 0x0600
        mov     bh, SU_ATTR
        xor     cx, cx
        mov     dx, 0x184F
        int     0x10
        mov     ax, 0x0600
        mov     bh, SU_TITLE
        xor     cx, cx
        mov     dx, 0x004F
        int     0x10
        mov     ax, 0x0600
        mov     bh, SU_BAR
        mov     cx, 0x1800
        mov     dx, 0x184F
        int     0x10
        mov     dx, SU_LEFT
        mov     bl, SU_TITLE
        lea     si, msg_sp_title
        call    su_str
        mov     dx, 0x1800 + SU_LEFT
        mov     bl, SU_BAR
        lea     si, msg_sp_keys
        call    su_str
        mov     dh, 2
        mov     ch, 13
        lea     si, msg_sp_box
        call    su_box
        mov     dx, 0x0300 + SU_LCOL
        mov     bl, SU_ATTR
        lea     si, msg_sp_l1
        call    su_str
        mov     dx, 0x0400 + SU_LCOL
        lea     si, msg_sp_l2
        call    su_str
        mov     dx, 0x0C00 + SU_LCOL
        lea     si, msg_sp_l3
        call    su_str
        mov     dh, 15
        mov     ch, 21
        lea     si, msg_su_help
        call    su_box
        lea     di, msg_sp_help
        mov     dh, 16
1:      mov     si, cs:[di]
        test    si, si
        jz      2f
        mov     dl, SU_LCOL
        mov     bl, SU_ATTR
        call    su_str
        inc     dh
        add     di, 2
        jmp     1b
2:      ret

sp_items:
        xor     cx, cx
1:      mov     dh, cl
        add     dh, SP_ROW0
        mov     al, 0x20                        # the marker, the name's attribute
        mov     ah, SU_VAL
        mov     bl, SU_ATTR
        cmp     cl, ds:[SP_SEL]
        jne     2f
        mov     al, 0x10
        mov     ah, SU_HI
        mov     bl, SU_VAL
2:      mov     dl, SU_LCOL - 2
        call    su_chat
        mov     bl, ah
        mov     di, cx
        shl     di, 1
        mov     si, cs:[sp_names + di]
        mov     dl, SU_LCOL
        call    su_str
        mov     dl, SU_VCOL + 16
        mov     bl, SU_VAL
        mov     di, cx
        call    sp_values
        inc     cx
        cmp     cx, POS_N
        jb      1b
        ret
# group DI's values at DH:DL in attribute BL: "H +12   V -03   (standard)"
sp_values:
        push    di
        shl     di, 1
        lea     si, msg_sp_h
        call    su_str                          # (su_str / su_puts take AX)
        mov     ax, ds:[E_POS + di]
        call    sp_snum
        lea     si, msg_sp_v
        call    su_puts
        mov     ax, ds:[E_POS + di]
        mov     al, ah
        call    sp_snum
        lea     si, msg_sp_std
        cmp     word ptr ds:[E_POS + di], 0
        je      1f
        lea     si, msg_sp_blank
1:      call    su_puts
        pop     di
        ret
# AL (signed) as a sign and two digits, attribute BL
sp_snum:
        push    ax
        push    cx
        mov     ah, '+'
        test    al, al
        jns     1f
        neg     al
        mov     ah, '-'
1:      push    ax
        mov     al, ah
        call    su_chr
        pop     ax
        movzx   ax, al
        mov     cx, 2
        call    su_num
        pop     cx
        pop     ax
        ret

# ---------------------------------------------------------------- Setup: one group shown, moved live
sp_adjust:
        movzx   bx, byte ptr ds:[SP_SEL]
        call    sp_show
1:      xor     ah, ah
        int     0x16
        movzx   bx, byte ptr ds:[SP_SEL]
        mov     si, bx
        shl     si, 1
        cmp     al, 13
        je      9f
        cmp     al, 27
        je      9f
        cmp     al, '0'
        jne     2f
        mov     word ptr ds:[E_POS + si], 0
        jmp     8f
2:      cmp     ah, 0x4B                        # Left / Right: H; Up / Down: V
        jne     3f
        dec     byte ptr ds:[E_POS + si]
        jmp     8f
3:      cmp     ah, 0x4D
        jne     4f
        inc     byte ptr ds:[E_POS + si]
        jmp     8f
4:      cmp     ah, 0x48
        jne     5f
        dec     byte ptr ds:[E_POS + si + 1]
        jmp     8f
5:      cmp     ah, 0x50
        jne     1b
        inc     byte ptr ds:[E_POS + si + 1]
8:      call    pos_clamp
        call    pos_apply                       # the picture moves now
        mov     byte ptr ds:[SU_PCHG], 1
        call    sp_label
        jmp     1b
9:      cmp     bl, 3                           # leave a DISPI mode
        jb      1f
        mov     bx, 4
        xor     ax, ax
        call    dispi_w
1:      ret

# the test pattern of group BX: the mode, a frame at its outermost pixels, a centre cross, the values
sp_show:
        cmp     bx, 1
        jb      sp_show_text
        je      sp_show_13
        cmp     bx, 2
        je      sp_show_12
        jmp     sp_show_dispi

# 720x400 text: frame in the outermost cells
sp_show_text:
        mov     ax, 0x0003
        int     0x10
        mov     ah, 0x01
        mov     cx, 0x2000
        int     0x10
        push    es
        push    0xB800
        pop     es
        xor     di, di
        mov     cx, 80 * 25
        mov     ax, 0x1120                      # blue
        cld
        rep stosw
        mov     ax, 0x1FDB                      # white blocks: rows 0 / 24, columns 0 / 79
        xor     di, di
        mov     cx, 80
        rep stosw
        mov     di, 24 * 160
        mov     cx, 80
        rep stosw
        mov     di, 12 * 160                    # the cross (yellow)
        mov     cx, 80
        mov     ax, 0x1EC4
        rep stosw
        xor     di, di
        mov     cx, 25
1:      mov     word ptr es:[di], 0x1FDB
        mov     word ptr es:[di + 158], 0x1FDB
        mov     word ptr es:[di + 80], 0x1EB3
        add     di, 160
        loop    1b
        mov     word ptr es:[12 * 160 + 80], 0x1EC5
        pop     es
        jmp     sp_label

# 320x200x256 (mode 13h): frame and cross, direct
sp_show_13:
        mov     ax, 0x0013
        int     0x10
        push    es
        push    0xA000
        pop     es
        xor     di, di
        mov     cx, 320 * 200
        mov     al, 1
        cld
        rep stosb
        mov     al, 15
        xor     di, di
        mov     cx, 320
        rep stosb
        mov     di, 199 * 320
        mov     cx, 320
        rep stosb
        mov     di, 100 * 320
        mov     cx, 320
        mov     al, 14
        rep stosb
        xor     di, di
        mov     cx, 200
1:      mov     byte ptr es:[di], 15
        mov     byte ptr es:[di + 319], 15
        mov     byte ptr es:[di + 160], 14
        add     di, 320
        loop    1b
        pop     es
        jmp     sp_label

# 640x480x16 (mode 12h): planar, through the graphics controller's set / reset
sp_show_12:
        mov     ax, 0x0012
        int     0x10
        push    es
        push    0xA000
        pop     es
        mov     dx, 0x3CE
        mov     ax, 0x0F01                      # enable set / reset: all planes
        out     dx, ax
        mov     ax, 0xFF08                      # bit mask: all
        out     dx, ax
        mov     ax, 0x0100                      # set / reset: colour 1
        out     dx, ax
        xor     di, di
        mov     cx, 80 * 480
        cld
        rep stosb                               # (the value is ignored: set / reset)
        mov     ax, 0x0F00                      # white rows 0 / 479
        out     dx, ax
        xor     di, di
        mov     cx, 80
        rep stosb
        mov     di, 479 * 80
        mov     cx, 80
        rep stosb
        mov     ax, 0x0E00                      # yellow centre row
        out     dx, ax
        mov     di, 240 * 80
        mov     cx, 80
        rep stosb
        mov     bx, 0x0F80                      # columns: { colour, bit } at bytes 0, 79, 40
        xor     si, si
        call    sp_col12
        mov     bx, 0x0F01
        mov     si, 79
        call    sp_col12
        mov     bx, 0x0E80
        mov     si, 40
        call    sp_col12
        mov     ax, 0x0001                      # set / reset off, bit mask all: back to normal writes
        out     dx, ax
        mov     ax, 0xFF08
        out     dx, ax
        pop     es
        jmp     sp_label
# column: colour BH, bit mask BL, byte SI of each row (the latches are loaded first: a read)
sp_col12:
        mov     al, 0x00
        mov     ah, bh
        out     dx, ax
        mov     al, 0x08
        mov     ah, bl
        out     dx, ax
        mov     cx, 480
1:      mov     al, es:[si]
        mov     es:[si], al
        add     si, 80
        loop    1b
        ret

# the group's name, the values and the keys in the middle (not in the DISPI modes: no text there)
sp_label:
        movzx   di, byte ptr ds:[SP_SEL]
        cmp     di, 3
        jae     9f
        mov     dx, 0x0A14                      # text: row 10, column 20, white on blue
        mov     bl, 0x1F
        cmp     di, 1
        jne     1f
        mov     dx, 0x0A02                      # mode 13h (40 columns): colour 15
        mov     bl, 15
1:      cmp     di, 2
        jne     2f
        mov     dx, 0x0C14                      # mode 12h (30 rows)
        mov     bl, 15
2:      push    di
        shl     di, 1
        mov     si, cs:[sp_names + di]
        pop     di
        push    dx
        call    su_str
        pop     dx
        add     dh, 2
        push    dx
        call    sp_values
        pop     dx
        add     dh, 2
        lea     si, msg_sp_adj1
        push    dx
        call    su_str
        pop     dx
        inc     dh
        lea     si, msg_sp_adj2
        call    su_str
9:      ret

# 800x600 / 1024x768 at 8 bits per pixel (DISPI, the linear frame buffer at E0000000h): rows copied with INT 15h
# AH=87h from two buffers - an edge row (white) and the other rows (blue, white edges, yellow centre column)
sp_show_dispi:
        mov     si, 800                         # SI = width, BP = height
        mov     bp, 600
        cmp     bx, 3
        je      1f
        mov     si, 1024
        mov     bp, 768
1:      mov     bx, 4                           # off, the mode, on with the linear frame buffer
        xor     ax, ax
        call    dispi_w
        mov     bx, 1
        mov     ax, si
        call    dispi_w
        mov     bx, 2
        mov     ax, bp
        call    dispi_w
        mov     bx, 3
        mov     ax, 8
        call    dispi_w
        mov     bx, 6
        mov     ax, si
        call    dispi_w
        mov     bx, 7
        mov     ax, bp
        call    dispi_w
        mov     bx, 8
        xor     ax, ax
        call    dispi_w
        mov     bx, 9
        call    dispi_w
        mov     bx, 4
        mov     ax, 0x41
        call    dispi_w
        mov     dx, 0x3C8                       # palette: 1 blue, 14 yellow, 15 white (6-bit)
        mov     al, 1
        out     dx, al
        inc     dx
        xor     al, al
        out     dx, al
        out     dx, al
        mov     al, 42
        out     dx, al
        dec     dx
        mov     al, 14
        out     dx, al
        inc     dx
        mov     al, 63
        out     dx, al
        out     dx, al
        xor     al, al
        out     dx, al
        mov     al, 63
        out     dx, al
        out     dx, al
        out     dx, al
        push    es                              # the two row buffers
        push    PO_BUF
        pop     es
        xor     di, di
        mov     cx, si
        mov     al, 15
        cld
        rep stosb
        mov     di, 0x800
        mov     cx, si
        mov     al, 1
        rep stosb
        mov     byte ptr es:[0x800], 15
        mov     byte ptr es:[0x800 + si - 1], 15
        mov     bx, si
        shr     bx, 1
        mov     byte ptr es:[0x800 + bx], 14
        pop     es
        call    sp_gdt
        xor     dx, dx                          # DX = row
2:      mov     eax, (PO_BUF << 4) + 0x800      # the source: an edge row (0, last, centre) or the other one
        test    dx, dx
        jz      3f
        lea     cx, [bp - 1]
        cmp     dx, cx
        je      3f
        mov     cx, bp
        shr     cx, 1
        cmp     dx, cx
        jne     4f
3:      mov     eax, PO_BUF << 4
4:      mov     ds:[PO_GDT + 0x12], ax          # source base 0-15, 16-23 (31-24: 0)
        shr     eax, 16
        mov     ds:[PO_GDT + 0x14], al
        movzx   eax, dx                         # destination: E0000000h + row x width
        movzx   ecx, si
        imul    eax, ecx
        add     eax, 0xE0000000
        mov     ds:[PO_GDT + 0x1A], ax
        shr     eax, 16
        mov     ds:[PO_GDT + 0x1C], al
        mov     ds:[PO_GDT + 0x1F], ah
        push    si
        push    dx
        push    es
        mov     cx, si
        shr     cx, 1                           # words
        push    ds
        pop     es
        mov     si, PO_GDT
        mov     ah, 0x87
        int     0x15
        pop     es
        pop     dx
        pop     si
        inc     dx
        cmp     dx, bp
        jb      2b
        ret
# the descriptors (0, GDT, source, destination, BIOS CS, BIOS SS): source / destination 64 KB data, the bases
# filled per row
sp_gdt: push    es
        push    ds
        pop     es
        mov     di, PO_GDT
        mov     cx, 24
        xor     ax, ax
        cld
        rep stosw
        mov     word ptr ds:[PO_GDT + 0x10], 0xFFFF
        mov     byte ptr ds:[PO_GDT + 0x15], 0x93
        mov     word ptr ds:[PO_GDT + 0x18], 0xFFFF
        mov     byte ptr ds:[PO_GDT + 0x1D], 0x93
        pop     es
        ret
# DISPI register BX <- AX
dispi_w:
        push    ax
        push    dx
        push    ax
        mov     dx, 0x1CE
        mov     ax, bx
        out     dx, ax
        pop     ax
        inc     dx
        out     dx, ax
        pop     dx
        pop     ax
        ret

        .section .rodata
pos_vmax: .byte  12, 12, 10, 1, 3               # the most each group's picture can move down (the front porches)
sp_names: .word  sp_n0, sp_n1, sp_n2, sp_n3, sp_n4
sp_n0:    .asciz "720 x 400 text (DOS)"
sp_n1:    .asciz "640 x 400, 320 x 200 graphics"
sp_n2:    .asciz "640 x 480 (DOS, Windows)"
sp_n3:    .asciz "800 x 600 (Windows)"
sp_n4:    .asciz "1024 x 768 (Windows)"
msg_sp_title: .asciz "Vayner Systems BIOS Setup - Display position"
msg_sp_box:   .asciz " Display position "
msg_sp_l1:    .asciz "Moves the picture for adapters that capture it off-centre."
msg_sp_l2:    .asciz "A monitor shows the standard position (0) centred."
msg_sp_l3:    .asciz "H: pixels right   V: lines down   0: the standard"
msg_sp_h:     .asciz "H "
msg_sp_v:     .asciz "   V "
msg_sp_std:   .asciz "   (standard)"
msg_sp_blank: .asciz "             "
msg_sp_adj1:  .ascii "Arrows: move  0: centre"
              .byte 0
msg_sp_adj2:  .asciz "Enter / Esc: done"
msg_sp_keys:  .byte 0x18, 0x19
              .asciz " Mode   Enter Show and move it   0 Standard   Esc Back to Setup"
sp_help1: .asciz "Enter: the mode with a frame at its edges. The arrow keys move"
sp_help2: .asciz "the picture at once. F10 in Setup keeps the changes;"
sp_help3: .asciz "leaving Setup with Esc undoes them."
sp_help4: .asciz "Down at most 12, 12, 10, 1, 3 lines (no room in the timing)."
msg_sp_help: .word sp_help1, sp_help2, sp_help3, sp_help4, 0
        .text
