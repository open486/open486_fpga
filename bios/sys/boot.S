# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# INT 19h (bootstrap) and INT 18h. The devices are tried in the boot order (Setup: CMOS 43h bits 4-2, boot_orders;
# default the hard disk, the CD-ROM, the floppy), after F11's choice if one was made at POST (E_BOOT1, once):
#   hard disk  its first sector to 0:7C00h (55h AAh at the end)
#   CD-ROM     El Torito (cdboot.S)
#   floppy     drive A:'s first sector (floppy.S; skipped without a drive)
# A device that does not boot says why, and the next one is tried; none: INT 18h.
# The F11 boot menu: bootmenu.S.

int19:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        push    0x40
        pop     ds
        EBDA_SEG fs
        call    el_off                  # (INT 19h again: the last CD boot's drives end)
        mov     byte ptr fs:[E_EL_ACT], 0
        mov     bl, fs:[E_BOOT1]        # F11's choice first, once
        mov     byte ptr fs:[E_BOOT1], 0
        mov     al, bl
        call    boot_dev
        mov     al, fs:[E_SETTINGS + 3] # then the boot order
        call    boot_order
        mov     cx, 3
1:      mov     al, cs:[si]
        inc     si
        cmp     al, bl
        je      2f
        call    boot_dev
2:      loop    1b
        int     0x18

# AL = CMOS 43h: SI = its boot order (3 devices in boot_orders), AL = its number
boot_order:
        shr     al, 2
        and     al, 7
        cmp     al, 6
        jb      1f
        xor     al, al
1:      movzx   si, al
        imul    si, si, 3
        add     si, offset boot_orders
        ret

# device AL (1 the hard disk, 2 the CD-ROM, 3 the floppy, else none): boots from it, or returns. DS = 40h, FS = EBDA.
boot_dev:
        pusha
        cmp     al, 1
        jne     1f
        call    hd_boot
        jmp     2f
1:      cmp     al, 2
        jne     3f
        call    cd_boot
        jmp     2f
3:      cmp     al, 3
        jne     2f
        call    fd_boot
2:      popa
        ret

hd_boot:
        test    byte ptr fs:[E_HD_FLAGS], 1
        jz      7f
        xor     ax, ax
        mov     es, ax
        mov     si, 3                   # attempts
1:      mov     ax, 0x0201
        mov     cx, 0x0001
        mov     dx, 0x0080
        mov     bx, 0x7C00
        int     0x13
        jnc     2f
        xor     ax, ax                  # reset, retry
        mov     dl, 0x80
        int     0x13
        dec     si
        jnz     1b
        jmp     8f
2:      cmp     word ptr es:[0x7DFE], 0xAA55
        jne     8f
        lea     si, msg_boot
        call    puts
        call    logo_defer              # (the logo stays up until the OS first uses INT 10h)
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     dx, 0x0080
        ljmp    0x0000, 0x7C00
8:      lea     si, msg_hd_noboot
        jmp     puts
7:      lea     si, msg_hd_none
        jmp     puts

int18:
        sti
        lea     si, msg_noboot
        call    puts
        xor     ax, ax
        int     0x16
        int     0x19

        .section .rodata
boot_orders:    .byte 1, 2, 3,  2, 1, 3,  3, 1, 2,  3, 2, 1,  1, 3, 2,  2, 3, 1    # (0 and 1: as before the floppy)
msg_boot:       .asciz "Booting from hard disk...\n"
msg_hd_noboot:  .asciz "Not booting from the hard disk: no boot sector\n"
msg_hd_none:    .asciz "Not booting from the hard disk: none\n"
msg_noboot:     .asciz "No bootable device - press a key to retry\n"
        .text
