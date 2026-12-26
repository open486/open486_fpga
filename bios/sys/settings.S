# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Settings block in CMOS 40h-4Fh (docs/SYS_BIOS.md), copied to the EBDA (E_SETTINGS) at POST, written by Setup.
#   40h  signature 'V' (56h)          41h  layout version (1)
#   42h  flags: bit 0 NumLock on at boot, bit 1 quick boot (0.5 s logo instead of 5 s; default 0)
#   43h  hardware: bit 0 hard disk size (0 Auto: from the card, 1 Bitstream: the bitstream's fixed size; disk.S
#        hd_size), bit 1 CD-ROM drive off (cd.S), bits 4-2 the boot order (boot.S boot_orders), bits 5-7 reserved (0)
#   44h-45h  the disk in floppy drive A:, the CRC-16 of its name's first 32 bytes (floppy.S; in the flash a type 4 record)
#   46h  CD-ROM: bit 0 a disc chosen (cd.S; the flash keeps 46h-4Ch in a type 3 record, nv.S)
#   47h-48h  the chosen disc's name, CRC-16 (CCITT, FFFFh, of its 32-byte name in the drive's disc table)
#   49h-4Ch  its size in 2048-byte sectors
#   4Dh  floppy: bit 0 a disk chosen
#   4Eh/4Fh  checksum: 16-bit sum of 40h-4Dh, high byte at 4Eh (as the standard 2Eh/2Fh)
# The CMOS keeps the block (and the clock its time) through resets, not through a power-off or a bitstream load:
# a valid block means "still warm" and wins. Without one (no signature, bad checksum, unknown version) the newest
# record in the settings flash (nv.S) gives the settings and the date and time it was saved with; without a
# record the defaults (all 0) apply and the clock is what the bitstream set.
# A warm POST (a restart, Ctrl+Alt+Del, the reset button: the clock kept running, and DOS / Windows may have set it)
# saves the clock in the settings flash when its minute differs from the newest record's (clock_save), so the next
# power-up or bitstream load comes back with the time the system last ran with, not the last Setup F10's.

init_settings:
        EBDA_SEG ds
        mov     di, E_SETTINGS
        mov     bl, 0x40
        xor     dx, dx                  # sum of 40h-4Dh
1:      mov     al, bl
        call    cmos_read
        mov     ds:[di], al
        inc     di
        cmp     bl, 0x4E
        jae     2f
        movzx   ax, al
        add     dx, ax
2:      inc     bl
        cmp     bl, 0x50
        jb      1b
        cmp     word ptr ds:[E_SETTINGS], 0x0156
        jne     8f
        mov     ah, ds:[E_SETTINGS + 14]
        mov     al, ds:[E_SETTINGS + 15]
        cmp     ax, dx
        jne     8f
        call    clock_save              # warm: keep the running clock
        call    nv_cd_adopt             # ... and the disc the CD-ROM menu chose after the boot
        jmp     9f
8:      push    ds                      # defaults
        pop     es
        mov     di, E_SETTINGS
        xor     ax, ax
        mov     cx, 8
        cld
        rep stosw
        call    nv_load                 # (CF: none)
        jc      7f
        mov     al, ds:[NV_REC + 12]
        mov     ds:[E_SETTINGS + 3], al
        cmp     word ptr ds:[NV_CBEST], 0xFFFF  # the CD-ROM disc (type 3)
        je      6f
        mov     al, ds:[NV_CREC + 3]
        mov     ds:[E_SETTINGS + 6], al
        mov     eax, ds:[NV_CREC + 6]
        mov     ds:[E_SETTINGS + 7], eax
        mov     ax, ds:[NV_CREC + 10]
        mov     ds:[E_SETTINGS + 11], ax
6:      cmp     word ptr ds:[NV_FBEST], 0xFFFF  # the floppy disk (type 4)
        je      61f
        mov     al, ds:[NV_FREC + 3]
        mov     ds:[E_SETTINGS + 13], al
        mov     ax, ds:[NV_FREC + 6]
        mov     ds:[E_SETTINGS + 4], ax
61:
        mov     si, NV_REC + 6
        call    rtc_set
        mov     al, ds:[NV_REC + 3]
        call    settings_store
        lea     si, msg_nv_loaded
        call    puts_con
        jmp     9f
7:      xor     al, al                  # no record: the defaults into CMOS too, so a restart is seen as warm
        call    settings_store
9:      test    byte ptr ds:[E_SETTINGS + 2], 0x01
        jz      1f
        push    0x40
        pop     ds
        or      byte ptr ds:[B_KBF0], 0x20      # NumLock
1:      ret

# warm POST: the clock (year, century, month, day, hour, minute, BCD) into a new settings record when it differs from
# the newest record's, or there is none; nothing without the settings flash or with it locked (a POST without a reset)
# (DS = EBDA)
clock_save:
        call    nv_present
        jc      9f
        call    rtc_wait_uip
        xor     bx, bx
1:      mov     al, cs:[rtc_regs + bx]
        call    cmos_read
        mov     ds:[NV_NEW + 6 + bx], al
        inc     bx
        cmp     bx, 6
        jb      1b
        call    nv_load                 # the newest record -> NV_REC (CF: none)
        jc      2f
        push    ds
        pop     es
        mov     si, NV_NEW + 6
        mov     di, NV_REC + 6
        mov     cx, 6
        cld
        repe cmpsb
        je      9f
2:      call    nv_save                 # (CF: failed - the CMOS still has it)
        jc      9f
        lea     si, msg_nv_clock
        call    puts_con
9:      ret

# warm POST: the CD-ROM disc menu (hw/rtl/port/cd_menu.v) chose a disc after the boot and flash_nv wrote its record (byte
# 12 = 1) - newer than the CMOS's choice, which it then replaces. Uses the scan clock_save made (NV_CBEST / NV_CREC; it
# always scans when the settings flash is there). (DS = EBDA)
nv_cd_adopt:
        call    nv_present
        jc      9f
        cmp     word ptr ds:[NV_FBEST], 0xFFFF  # (the floppy disk: a type 4 record)
        je      1f
        cmp     byte ptr ds:[NV_FREC + 12], 1
        jne     1f
        mov     al, ds:[NV_FREC + 3]
        mov     ds:[E_SETTINGS + 13], al
        mov     ax, ds:[NV_FREC + 6]
        mov     ds:[E_SETTINGS + 4], ax
        mov     al, ds:[E_SETTINGS + 2]
        call    settings_store
1:      cmp     word ptr ds:[NV_CBEST], 0xFFFF
        je      9f
        cmp     byte ptr ds:[NV_CREC + 12], 1
        jne     9f
        mov     al, ds:[NV_CREC + 3]
        mov     ds:[E_SETTINGS + 6], al
        mov     eax, ds:[NV_CREC + 6]
        mov     ds:[E_SETTINGS + 7], eax
        mov     ax, ds:[NV_CREC + 10]
        mov     ds:[E_SETTINGS + 11], ax
        mov     al, ds:[E_SETTINGS + 2]
        call    settings_store
9:      ret

# flags AL -> E_SETTINGS and CMOS 40h-4Fh with the checksum; the other fields as they are (DS = EBDA)
settings_store:
        mov     word ptr ds:[E_SETTINGS], 0x0156
        mov     ds:[E_SETTINGS + 2], al
        xor     dx, dx                  # sum of 40h-4Dh
        mov     si, E_SETTINGS
        mov     bl, 0x40
1:      mov     ah, ds:[si]
        movzx   cx, ah
        add     dx, cx
        mov     al, bl
        call    cmos_write
        inc     si
        inc     bl
        cmp     bl, 0x4E
        jb      1b
        mov     ds:[E_SETTINGS + 14], dh
        mov     ds:[E_SETTINGS + 15], dl
        mov     ah, dh
        mov     al, 0x4E
        call    cmos_write
        mov     ah, dl
        mov     al, 0x4F
        jmp     cmos_write

# the RTC from DS:SI = year, century, month, day, hour, minute (BCD); seconds 0, updates stopped meanwhile
rtc_set:
        mov     al, 0x0B
        call    cmos_read
        push    ax
        mov     ah, al
        or      ah, 0x80
        mov     al, 0x0B
        call    cmos_write
        xor     ax, ax
        call    cmos_write
        mov     cx, 6
        xor     bx, bx
        cld
1:      lodsb
        mov     ah, al
        mov     al, cs:[rtc_regs + bx]
        call    cmos_write
        inc     bx
        loop    1b
        pop     ax
        mov     ah, al
        and     ah, 0x7F
        mov     al, 0x0B
        jmp     cmos_write

# CS:SI to the console only (putc without the screen)
puts_con:
        push    ax
        push    si
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        call    dputc
        jmp     1b
2:      mov     al, 13
        call    dputc
        mov     al, 10
        call    dputc
        pop     si
        pop     ax
        ret

        .section .rodata
rtc_regs: .byte 0x09, 0x32, 0x08, 0x07, 0x04, 0x02
msg_nv_loaded: .asciz "Settings restored from flash"
msg_nv_clock:  .asciz "Clock saved to flash"
        .text
