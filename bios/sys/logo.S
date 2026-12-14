# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# POST logo: the POST screen is shown in mode 12h (640x480x16): the "V" symbol and the "VAYNER /
# SYSTEMS" wordmark as a bitmap in the top left corner (logo_data.S from tools/mklogo.py --mode12h:
# 16-colour palette, four PackBits-compressed bit planes), the banner beside the symbol, the POST
# messages below (INT 10h teletype works in mode 12h). The screen stays until the OS first calls
# INT 10h; mode 03h comes back then (or at Setup), so DOS / Windows get the normal text mode.
# Without a VGA BIOS only the banner goes to the console; if mode 12h cannot be set, the banner
# goes to a plain mode 03h screen.

        .section .rodata                # (first: the LOGO_* constants are used below)
        .include "logo_data.S"
logo_attr:                              # attribute registers 0-15 -> DAC 0-15, overscan 0
        .byte   0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 0
        .text

logo_show:
        EBDA_SEG es
        cmp     byte ptr es:[E_VIDEO], 1
        jne     banner
        mov     ax, 0x0012              # 640x480x16 (a clean screen)
        int     0x10
        mov     ah, 0x0F
        int     0x10
        and     al, 0x7F
        cmp     al, 0x12
        je      1f
        mov     ax, 0x0003              # no mode 12h: the banner on a text screen
        int     0x10
        jmp     banner
1:      mov     byte ptr es:[E_LOGO], 1
        call    logo_draw
        mov     dx, LOGO_BANNER         # the banner beside the symbol, under the wordmark
        call    logo_cursor
        call    banner
        mov     dx, LOGO_TEXT_ROW << 8  # the messages below
        call    logo_cursor
        ret

logo_cursor:
        mov     ah, 0x02
        xor     bh, bh
        int     0x10
        ret

# the bitmap: palette (INT 10h AX=1002h / 1012h), then each bit plane through the sequencer's map
# mask (write mode 0, no set/reset, all bits: the state after the mode set, made sure of here)
logo_draw:
        pusha
        push    ds
        push    es
        push    cs
        pop     es
        mov     ax, 0x1002
        lea     dx, logo_attr
        int     0x10
        mov     ax, 0x1012
        xor     bx, bx
        mov     cx, 16
        lea     dx, logo_dac
        int     0x10
        push    cs
        pop     ds
        push    0xA000
        pop     es
        cld
        mov     dx, 0x3CE               # graphics controller
        mov     ax, 0x0001              # set/reset enable off
        out     dx, ax
        mov     ax, 0x0003              # no rotate, replace
        out     dx, ax
        mov     ax, 0x0005              # write mode 0
        out     dx, ax
        mov     ax, 0xFF08              # bit mask: all
        out     dx, ax
        lea     si, logo_planes
        mov     ah, 0x01                # map mask: plane 0
1:      push    ax
        mov     dx, 0x3C4
        mov     al, 0x02
        out     dx, ax
        mov     di, LOGO_Y * 80 + LOGO_X
        mov     bx, LOGO_WB             # bytes left in this row
        mov     dx, LOGO_WB * LOGO_H    # bytes left in this plane
2:      lodsb                           # PackBits: 00h-7Fh n+1 literals, 81h-FFh 257-n repeats, 80h nothing
        movzx   cx, al
        test    al, al
        js      4f
        inc     cx
3:      lodsb
        call    logo_put
        loop    3b
        jmp     6f
4:      cmp     al, 0x80
        je      6f
        neg     al
        movzx   cx, al
        inc     cx
        lodsb
5:      call    logo_put
        loop    5b
6:      test    dx, dx
        jnz     2b
        pop     ax
        shl     ah, 1
        cmp     ah, 0x10
        jb      1b
        mov     dx, 0x3C4
        mov     ax, 0x0F02              # all planes again
        out     dx, ax
        pop     es
        pop     ds
        popa
        ret
logo_put:                               # AL -> ES:DI, on to the next row at the bitmap's right edge
        stosb
        dec     dx
        dec     bx
        jnz     1f
        add     di, 80 - LOGO_WB
        mov     bx, LOGO_WB
1:      ret

# Hold the POST screen for 5 s (91 ticks of the 18.2 Hz timer; 0.5 s with quick boot, CMOS 42h bit 1)
# with "DEL: Setup   F11: boot menu": DEL opens Setup (setup.S), F11 the boot menu (boot.S), any other key boots at
# once. (The extended INT 16h functions: the plain ones drop F11.)
logo_hold:
        EBDA_SEG es
        cmp     byte ptr es:[E_VIDEO], 1    # (no screen: no hold, no Setup)
        jne     6f
        mov     cx, 91
        test    byte ptr es:[E_SETTINGS + 2], 0x02
        jz      1f
        mov     cx, 9
1:      lea     si, msg_setup
        call    puts
        push    ds
        push    0x40
        pop     ds
        mov     ebx, ds:[B_TICKS]
        sti
2:      mov     ah, 0x11
        int     0x16
        jnz     4f
        call    cd_poll_save            # (the CD-ROM menu: a disc changed meanwhile is remembered)
        mov     eax, ds:[B_TICKS]
        sub     eax, ebx
        cmp     ax, cx
        jae     5f
        hlt
        jmp     2b
4:      mov     ah, 0x10                # a key: DEL -> Setup, F11 -> the boot menu, anything else boots
        int     0x16
        cmp     ah, 0x85
        je      7f
        cmp     ah, 0x53
        jne     5f
        pop     ds
        call    setup                   # (returns when left without saving)
        ret
7:      pop     ds
        jmp     boot_menu
5:      pop     ds
6:      ret

# At boot (boot.S, after its message): leave the logo screen up and hook INT 10h once - the first video
# call from the OS (DOS's "Starting...", a mode set) takes the hook out again and, unless it sets a mode
# itself, sets mode 03h first, so the OS's call finds the text mode (80x25, standard font and palette,
# a clean screen, cursor top left) it would find after a plain text-mode POST.
logo_defer:
        push    ax
        push    ds
        push    es
        EBDA_SEG es
        cmp     byte ptr es:[E_LOGO], 1
        jne     9f
        cmp     byte ptr es:[E_VIDEO], 1
        jne     9f
        xor     ax, ax
        mov     ds, ax
        cli
        mov     eax, ds:[0x40]
        mov     es:[E_OLD10], eax
        mov     word ptr ds:[0x40], offset int10_logo
        mov     word ptr ds:[0x42], cs
        sti
9:      pop     es
        pop     ds
        pop     ax
        ret
int10_logo:
        sub     sp, 4                   # room for the original handler's address (a far return into it)
        push    bp
        mov     bp, sp
        push    ds
        push    eax
        EBDA_SEG ds
        mov     byte ptr ds:[E_LOGO], 0
        mov     eax, ds:[E_OLD10]
        mov     ss:[bp + 2], eax
        push    0
        pop     ds
        mov     ds:[0x40], eax          # unhooked
        pop     eax
        pop     ds
        pop     bp
        test    ah, ah                  # a mode set: nothing to clean up
        jz      1f
        call    logo_done               # (its INT 10h calls go to the original handler now)
1:      retf                            # on into the original handler, the caller's frame below

# before the OS's first video call: back to mode 03h (through the original handler: unhooked by now)
logo_done:
        pushad
        push    ds
        push    es
        EBDA_SEG es
        cmp     byte ptr es:[E_VIDEO], 1
        jne     9f
        mov     ax, 0x0003
        int     0x10
9:      pop     es
        pop     ds
        popad
        ret

        .section .rodata
msg_setup:   .asciz "\nDEL: Setup   F11: boot menu\n"
        .text
