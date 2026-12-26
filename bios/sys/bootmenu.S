# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# The F11 boot menu (from logo.S's POST hold), drawn with Setup's routines and constants (setup.S: included before
# this file - the assembler takes a constant it has not seen yet for a memory operand).

# The boot devices in the boot order on a text screen like Setup's; the CD-ROM and the floppy with their disc's name ("no
# disc" greyed: it cannot be chosen, nor a missing hard disk; the floppy only where the bitstream has it). Up / Down, Enter boots the one selected once (E_BOOT1: INT 19h tries
# it first; the order is not changed), Esc boots in the order. Working copy in E_TMP.
        .set BM_SEL,  E_TMP + 0x20      # the line selected
        .set BM_DEV,  E_TMP + 0x21      # the devices, in order (3 bytes)
        .set BM_N,    E_TMP + 0x24      # how many
        .set BM_ROW,  SU_R0 + 2         # the first device's row
        .set SU_GREY, 0x18              # dark grey on blue: a device that cannot boot
boot_menu:
        pushad
        push    ds
        push    es
        push    fs
        EBDA_SEG ds
        push    ds
        pop     fs
        mov     byte ptr ds:[E_LOGO], 0         # (the logo is gone)
        mov     byte ptr ds:[BM_SEL], 0
        mov     al, ds:[E_SETTINGS + 3]
        call    boot_order
        xor     bx, bx
        mov     cx, 3
1:      mov     al, cs:[si]
        inc     si
        cmp     al, 3
        jne     11f
        cmp     byte ptr ds:[E_FD_STAT], 0
        je      12f
11:     mov     ds:[BM_DEV + bx], al
        inc     bx
12:     loop    1b
        mov     ds:[BM_N], bl
        mov     cl, bl                          # the first one that can boot
2:      dec     cl
        js      21f
        call    bm_ok
        jc      2b
        mov     ds:[BM_SEL], cl
        jmp     2b
21:     call    su_frame0
        mov     dx, SU_LEFT
        mov     bl, SU_TITLE
        lea     si, msg_bm_title
        call    su_str
        mov     dx, 0x1800 + SU_LEFT
        mov     bl, SU_BAR
        lea     si, msg_bm_keys
        call    su_str
        mov     dh, SU_R0
        mov     ch, SU_R0 + 7
        lea     si, msg_bm_box
        call    su_box
        mov     dx, ((SU_R0 + 6) << 8) + SU_LCOL
        mov     bl, SU_ATTR
        lea     si, msg_bm_note
        call    su_str
3:      xor     cl, cl                          # the lines
4:      call    bm_item
        inc     cl
        cmp     cl, ds:[BM_N]
        jb      4b
31:     mov     ah, 0x11                        # a key, or a disc the CD-ROM menu changed (the lines again)
        int     0x16
        jnz     32f
        call    cd_poll_save
        jc      3b
        hlt
        jmp     31b
32:     mov     ah, 0x10
        int     0x16
        cmp     al, 27                          # Esc: the boot order
        je      6f
        cmp     al, 13                          # Enter: this one
        je      5f
        mov     ch, -1                          # Up / Down: the next one that can boot, if any
        cmp     ah, 0x48
        je      41f
        mov     ch, 1
        cmp     ah, 0x50
        jne     3b
41:     mov     cl, ds:[BM_SEL]
42:     add     cl, ch
        cmp     cl, ds:[BM_N]
        jae     3b
        call    bm_ok
        jc      42b
        mov     ds:[BM_SEL], cl
        jmp     3b
5:      mov     cl, ds:[BM_SEL]
        call    bm_ok
        jc      3b
        mov     ds:[E_BOOT1], al
6:      mov     ax, 0x0003                      # a clean screen for the boot
        int     0x10
        pop     fs
        pop     es
        pop     ds
        popad
        ret

# line CL: AL = its device; CF: it cannot boot (DS = EBDA)
bm_ok:  push    bx
        movzx   bx, cl
        mov     al, ds:[BM_DEV + bx]
        pop     bx
        cmp     al, 1
        jne     1f
        test    byte ptr ds:[E_HD_FLAGS], 1
        jz      8f
        clc
        ret
1:      cmp     al, 3
        jne     2f
        cmp     byte ptr ds:[E_FD_STAT], 2
        jne     8f
        cmp     byte ptr ds:[E_FD_CUR], 0xFF
        je      8f
        clc
        ret
2:      cmp     byte ptr ds:[E_CD_STAT], 3
        jne     8f
        cmp     byte ptr ds:[E_CD_CUR], 0xFF
        je      8f
        clc
        ret
8:      stc
        ret

# line CL: the marker, the device (highlighted when selected, grey when it cannot boot)
bm_item:
        push    cx
        mov     dh, cl
        add     dh, BM_ROW
        mov     dl, SU_LCOL - 2
        call    bm_ok
        mov     ch, SU_GREY                     # CH = the attribute
        jc      1f
        mov     ch, SU_VAL
1:      mov     ah, ' '
        cmp     cl, ds:[BM_SEL]
        jne     2f
        mov     ch, SU_HI
        mov     ah, 0x10
2:      push    ax
        mov     al, ah
        mov     bl, SU_VAL
        call    su_chat
        pop     ax
        mov     bl, ch
        add     dl, 2
        call    su_at
        lea     si, msg_bm_hd
        cmp     al, 1
        jne     3f
        test    byte ptr ds:[E_HD_FLAGS], 1
        jnz     7f
        lea     si, msg_bm_hdnone
        jmp     7f
3:      cmp     al, 3
        jne     31f
        lea     si, msg_bm_fd
        call    su_puts
        lea     si, msg_bm_fdnone               # (no images / no disk)
        cmp     byte ptr ds:[E_FD_STAT], 2
        jne     7f
        lea     si, msg_bm_nodisk
        mov     al, ds:[E_FD_CUR]
        cmp     al, 0xFF
        je      7f
        add     al, FD_SLOT
        jmp     4f
31:     lea     si, msg_bm_cd
        call    su_puts
        lea     si, msg_bm_cdnone               # (not in this bitstream / off / no disc)
        mov     al, ds:[E_CD_STAT]
        cmp     al, 0
        je      7f
        lea     si, msg_bm_cdoff
        cmp     al, 1
        je      7f
        lea     si, msg_bm_nodisc
        mov     al, ds:[E_CD_CUR]
        cmp     al, 0xFF
        je      7f
        cmp     byte ptr ds:[E_CD_STAT], 3
        jne     7f
4:      call    cd_ident                        # the disc's name: what fits before the box's edge, "..." when cut
        mov     cx, SU_LEFT + SU_WIDTH - 3 - (SU_LCOL + 9)
        call    cd_fit
        pushf
        mov     si, CD_NAMEB
        jcxz    6f
5:      mov     al, ds:[si]
        call    su_chr
        inc     si
        loop    5b
6:      popf
        jnc     61f
        lea     si, msg_su_dots
        call    su_puts
61:     lea     si, msg_bm_end
7:      call    su_puts
        mov     bl, SU_VAL                      # the rest of the line blank (a shorter name than before)
        mov     al, ' '
71:     push    dx
        push    bx
        mov     ah, 0x03
        xor     bh, bh
        int     0x10
        cmp     dl, SU_LEFT + SU_WIDTH - 2
        pop     bx
        pop     dx
        jae     72f
        call    su_chr
        jmp     71b
72:     pop     cx
        ret

        .section .rodata
msg_bm_title:   .asciz "Vayner Systems BIOS - Boot menu"
msg_bm_keys:    .byte 0x18, 0x19
                .asciz " Select   Enter Start from it   Esc Start in the boot order"
msg_bm_box:     .asciz " Start from "
msg_bm_note:    .asciz "Once: the boot order in Setup stays as it is."
msg_bm_hd:      .asciz " Hard disk "
msg_bm_hdnone:  .asciz " Hard disk: none "
msg_bm_cd:      .asciz " CD-ROM: "
msg_bm_fd:      .asciz " Floppy: "
msg_bm_fdnone:  .asciz "no disk images on the card "
msg_bm_nodisk:  .asciz "no disk "
msg_bm_cdnone:  .asciz "not in this bitstream "
msg_bm_cdoff:   .asciz "off "
msg_bm_nodisc:  .asciz "no disc "
msg_bm_end:     .asciz " "
        .text
