# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# BIOS Setup (DEL during the POST hold, logo.S): an 80x25 text screen with the settings (the date and time
# in one row, NumLock at boot, quick boot, the display position screen - pos.S, the hard disk's size, the CD-ROM disc -
# cd.S, the floppy disk - floppy.S, the boot order), a read-only panel about the computer and a help box for the selected row (up to 3 lines;
# the ways out are the key line's F10 / Esc).
#   Up / Down     row                  Left / Right  field of the date and time (a switch: change it)
#   + / - PgUp / PgDn  change the value       0-9    type a date / time field
#   Enter         next field / change / run the row       F10 save and restart       Esc leave without saving
# The clock runs on the screen until one of its fields is changed; only a changed clock is written to the RTC.
# F10 writes the settings block in CMOS 40h-4Fh and, where the bitstream has the settings flash, a record there
# (settings.S, nv.S); changed display positions likewise (CMOS 50h-5Bh, a type 2 record). Esc undoes them. Working copy: the EBDA scratch area (E_TMP; DS = the EBDA all the way through).

        .set SU_YEAR,  E_TMP + 0        # word
        .set SU_MON,   E_TMP + 2        # month, day, hour, minute (bytes)
        .set SU_DAY,   E_TMP + 3
        .set SU_HOUR,  E_TMP + 4
        .set SU_MIN,   E_TMP + 5
        .set SU_SEC,   E_TMP + 6        # seconds as the RTC has them (BCD)
        .set SU_FLAGS, E_TMP + 7        # the settings flags (CMOS 42h)
        .set SU_SEL,   E_TMP + 8        # row: 0 date and time, 1 NumLock, 2 quick boot, 3 display position, 4 hard disk
                                        # size, 5 CD-ROM, 6 floppy, 7 boot order
        .set SU_FLD,   E_TMP + 9        # field of the date and time: 0 year .. 4 minute
        .set SU_EDIT,  E_TMP + 10       # 1: the clock was changed
        .set SU_TN,    E_TMP + 11       # digits typed into the field so far
        .set SU_TV,    E_TMP + 12       # their value (word)
        .set SU_MSG,   E_TMP + 14       # the help line: 0 = the row's help, else the message's offset (word)
        .set SU_TATTR, E_TMP + 16       # (su_item: the attributes of the row being drawn)
        .set SU_PCHG,  E_TMP + 18       # 1: a display position was changed (pos.S)
        .set SU_DISK,  E_TMP + 20       # CMOS 43h (bit 0: the hard disk's size from the bitstream, bit 1: the CD-ROM
                                        # drive off, bits 4-2: the boot order); (+19: pos.S)
        .set SU_CDSEL, E_TMP + 21       # the CD-ROM row: 0 off, 1 no disc, 2.. disc 0..
        .set SU_CD0,   E_TMP + 22       # ... as it was

        .set SU_FDSEL, E_TMP + 23       # the floppy row: 0 no disk, 1.. image 0..
        .set SU_FD0,   E_TMP + 24       # ... as it was

        .set SU_ROWS,  8
        .set SU_ATTR,  0x17             # light grey on blue: labels
        .set SU_VAL,   0x1F             # white on blue: values
        .set SU_LINE,  0x13             # cyan on blue: the boxes
        .set SU_BOXT,  0x1E             # yellow on blue: the boxes' titles
        .set SU_HI,    0x70             # black on grey: the selected field
        .set SU_WARN,  0x1C             # light red on blue: an error in the help line
        .set SU_TITLE, 0x4F             # white on red
        .set SU_BAR,   0x30             # black on cyan: the key line
        .set SU_LEFT,  4                # the boxes: columns 4-75
        .set SU_WIDTH, 72
        .set SU_LCOL,  SU_LEFT + 4      # labels, values
        .set SU_VCOL,  SU_LEFT + 24
        .set SU_R0,    1                # the settings box: rows 1-10
        .set SU_R1,    11               # the computer: rows 11-18
        .set SU_R2,    19               # help: rows 19-23 (3 lines of text)
        .set SU_HLINES, 3
        .set SU_HEND,  SU_LEFT + SU_WIDTH - 2   # help text: columns SU_LCOL .. SU_HEND - 1

setup:
        pushad
        push    ds
        push    es
        EBDA_SEG ds
        mov     byte ptr ds:[E_LOGO], 0         # (the logo is gone: nothing to clean up at boot)
        mov     di, SU_YEAR                     # the working copy
        mov     cx, 11
        xor     ax, ax
        push    ds
        pop     es
        cld
        rep stosw
        call    su_rtc
        mov     al, ds:[E_SETTINGS + 2]
        mov     ds:[SU_FLAGS], al
        mov     al, ds:[E_SETTINGS + 3]
        mov     ds:[SU_DISK], al
        xor     al, al                          # the CD-ROM row: as POST left the drive
        cmp     byte ptr ds:[E_CD_STAT], 1
        jbe     1f
        mov     al, ds:[E_CD_CUR]
        add     al, 2                           # (none: FFh + 2 = 1, no disc)
1:      mov     ds:[SU_CDSEL], al
        mov     ds:[SU_CD0], al
        mov     al, ds:[E_FD_CUR]               # the floppy row (none: FFh + 1 = 0)
        inc     al
        mov     ds:[SU_FDSEL], al
        mov     ds:[SU_FD0], al
        call    su_frame
su_loop:
        call    su_items
su_wait:
        mov     ah, 0x01                        # wait for a key; the clock runs meanwhile
        int     0x16
        jnz     2f
        cmp     byte ptr ds:[SU_EDIT], 0
        jne     1f
        cmp     byte ptr ds:[SU_TN], 0
        jne     1f
        xor     al, al
        call    cmos_read
        cmp     al, ds:[SU_SEC]
        je      1f
        call    su_rtc
        call    su_date
1:      sti
        hlt
        jmp     su_wait
2:      xor     ah, ah
        int     0x16
        mov     word ptr ds:[SU_MSG], 0
        cmp     al, '0'                         # digits first (the keypad's have the arrows' scan codes)
        jb      3f
        cmp     al, '9'
        ja      3f
        call    su_digit
        jmp     su_loop
3:      cmp     ah, 0x0E                        # Backspace: forget the typed digits
        jne     4f
        mov     byte ptr ds:[SU_TN], 0
        jmp     su_loop
4:      cmp     al, 27                          # Esc: leave
        je      su_quit
        cmp     byte ptr ds:[SU_TN], 0          # any other key first takes the digits typed so far
        je      5f
        push    ax
        call    su_commit
        pop     ax
        jc      su_loop
5:      cmp     ah, 0x44                        # F10: save
        je      su_save
        cmp     ah, 0x48                        # Up
        jne     6f
        dec     byte ptr ds:[SU_SEL]
        jns     su_loop
        mov     byte ptr ds:[SU_SEL], SU_ROWS - 1
        jmp     su_loop
6:      cmp     ah, 0x50                        # Down
        jne     7f
        call    su_down
        jmp     su_loop
7:      mov     cl, 1
        cmp     al, '+'
        je      8f
        cmp     al, '='
        je      8f
        cmp     ah, 0x49                        # PgUp
        je      8f
        mov     cl, -1
        cmp     al, '-'
        je      8f
        cmp     ah, 0x51                        # PgDn
        je      8f
        cmp     ah, 0x4B                        # Left
        je      9f
        mov     cl, 1
        cmp     ah, 0x4D                        # Right
        je      9f
        cmp     al, 9                           # Tab
        je      10f
        cmp     al, 13                          # Enter
        je      11f
        cmp     al, ' '
        jne     su_wait
        cmp     byte ptr ds:[SU_SEL], 0
        je      su_wait
8:      call    su_change
        jmp     su_loop
9:      cmp     byte ptr ds:[SU_SEL], 0
        jne     8b
        call    su_field
        jmp     su_loop
10:     cmp     byte ptr ds:[SU_SEL], 0         # Tab: through the fields, then on to the next row
        jne     12f
        cmp     byte ptr ds:[SU_FLD], 4
        jb      9b
12:     call    su_down
        jmp     su_loop
11:     cmp     byte ptr ds:[SU_SEL], 3         # Enter
        je      13f
        jmp     9b
13:     call    su_pos                          # the display position screen, then Setup again
        call    su_frame
        jmp     su_loop

su_down:
        inc     byte ptr ds:[SU_SEL]
        cmp     byte ptr ds:[SU_SEL], SU_ROWS
        jb      1f
        mov     byte ptr ds:[SU_SEL], 0
1:      ret
# the field CL (+1 / -1) further, around
su_field:
        mov     al, ds:[SU_FLD]
        add     al, cl
        jns     1f
        mov     al, 4
1:      cmp     al, 4
        jbe     2f
        xor     al, al
2:      mov     ds:[SU_FLD], al
        ret

# leave without saving: a clean text screen, back to the boot (display positions as they were)
su_quit:
        cmp     byte ptr ds:[SU_PCHG], 0
        je      1f
        call    pos_from_cmos
        call    pos_apply
1:      mov     ax, 0x0003
        int     0x10
        pop     es
        pop     ds
        popad
        ret

# save: the clock if it was changed, the settings block (CMOS) and the flash record; then restart
su_save:
        lea     si, msg_su_saving
        call    su_help
        cmp     byte ptr ds:[SU_EDIT], 0
        jne     1f
        call    su_rtc                          # (unchanged: the record gets the time as it is now)
1:      push    ds
        pop     es
        mov     di, NV_NEW + 6                  # year, century, month, day, hour, minute, BCD
        mov     ax, ds:[SU_YEAR]
        mov     bl, 100
        div     bl                              # AL century, AH year in the century
        xchg    al, ah
        call    bin2bcd
        stosb
        mov     ax, ds:[SU_YEAR]
        div     bl
        call    bin2bcd
        stosb
        mov     si, SU_MON
        mov     cx, 4
2:      lodsb
        call    bin2bcd
        stosb
        loop    2b
        cmp     byte ptr ds:[SU_EDIT], 0
        je      3f
        mov     si, NV_NEW + 6
        call    rtc_set
3:      call    su_cdsave
        mov     al, ds:[SU_DISK]
        mov     ds:[E_SETTINGS + 3], al
        mov     al, ds:[SU_FLAGS]
        call    settings_store                  # E_SETTINGS and CMOS 40h-4Fh
        cmp     byte ptr ds:[SU_PCHG], 0
        je      6f
        call    pos_cmos_store                  # display positions: CMOS 50h-5Bh
6:      call    nv_present
        jc      5f
        call    nv_save
        jc      7f
        cmp     byte ptr ds:[SU_PCHG], 0
        je      8f
        call    nv_save_pos
        jc      7f
8:      mov     al, ds:[SU_CDSEL]               # a disc chosen (or none): a type 3 record
        cmp     al, ds:[SU_CD0]
        je      9f
        test    al, al
        jz      9f
        call    nv_save_cd
        jc      7f
9:      mov     al, ds:[SU_FDSEL]               # a floppy disk chosen (or none): a type 4 record
        cmp     al, ds:[SU_FD0]
        je      5f
        call    nv_save_fd
        jnc     5f
7:
        lea     si, msg_su_failed               # the flash write failed: say so (the CMOS copy is there)
        call    puts_con
        lea     si, msg_su_failed
        mov     word ptr ds:[SU_MSG], si
        call    su_items
        xor     ah, ah
        int     0x16
5:      mov     ax, 0x0003
        int     0x10
        lea     si, msg_su_saved
        call    puts
        jmp     hw_reset

# change the selected row's value by CL (+1 / -1)
su_change:
        mov     al, ds:[SU_SEL]
        cmp     al, 1
        jb      su_chdate                       # (named: su_cdsave below has 1: labels of its own)
        mov     ah, 0x01                        # NumLock: bit 0
        je      su_chflag
        mov     ah, 0x02                        # quick boot: bit 1
        cmp     al, 2
        je      su_chflag
        cmp     al, 4                           # hard disk size: CMOS 43h bit 0
        jne     4f
        xor     byte ptr ds:[SU_DISK], 0x01
2:      ret
4:      cmp     al, 7                           # boot order: CMOS 43h bits 4-2
        jne     41f
        mov     al, ds:[SU_DISK]
        call    boot_order
        mov     dl, 6                           # (without the floppy hardware: 0 and 1, whatever was there)
        cmp     byte ptr ds:[E_FD_STAT], 0
        jne     42f
        mov     dl, 2
        call    su_cdfirst
42:     add     al, cl
        jns     43f
        mov     al, dl
        dec     al
43:     cmp     al, dl
        jb      44f
        xor     al, al
44:     shl     al, 2
        and     byte ptr ds:[SU_DISK], 0xE3
        or      ds:[SU_DISK], al
        ret
41:     cmp     al, 6                           # floppy: no disk, the images that can be used, around
        jne     45f
        cmp     byte ptr ds:[E_FD_STAT], 2
        jne     2b
        mov     al, ds:[SU_FDSEL]
46:     add     al, cl
        jns     47f
        mov     al, ds:[E_FD_N]
47:     cmp     al, ds:[E_FD_N]
        jbe     48f
        xor     al, al
48:     mov     ds:[SU_FDSEL], al
        test    al, al
        jz      2b
        push    fs
        push    ds
        pop     fs
        add     al, FD_SLOT - 1
        call    cd_ident
        pop     fs
        mov     al, ds:[SU_FDSEL]
        jc      46b                             # (not a floppy disk's size, too fragmented: the next one)
        ret
45:     cmp     al, 5                           # CD-ROM: off, no disc, the discs, around
        jne     2b
        cmp     byte ptr ds:[E_CD_STAT], 0
        je      2b
        movzx   dx, byte ptr ds:[E_CD_N]
        add     dx, 2                           # (choices)
        movzx   ax, byte ptr ds:[SU_CDSEL]
        movsx   cx, cl
        add     ax, cx
        jns     5f
        add     ax, dx
5:      cmp     ax, dx
        jb      6f
        sub     ax, dx
6:      mov     ds:[SU_CDSEL], al
        ret
# SI = a boot order: AL = 1 the CD-ROM before the hard disk, else 0
su_cdfirst:
        push    si
1:      mov     al, cs:[si]
        inc     si
        cmp     al, 3
        je      1b
        dec     al
        pop     si
        ret
# the CD-ROM row into the settings: CMOS 43h bit 1 (off); a new disc (or none): 46h-4Ch from the drive's table
su_cdsave:
        call    cd_poll_save                    # (the CD-ROM menu's change meanwhile; Setup's own row wins below)
        mov     al, ds:[SU_FDSEL]               # the floppy row: 44h-45h, 4Dh
        cmp     al, ds:[SU_FD0]
        je      11f
        push    fs
        push    ds
        pop     fs
        call    fd_choose
        pop     fs
11:
        cmp     byte ptr ds:[E_CD_STAT], 0
        je      9f
        and     byte ptr ds:[SU_DISK], 0xFD
        mov     al, ds:[SU_CDSEL]
        test    al, al
        jnz     1f
        or      byte ptr ds:[SU_DISK], 0x02
        ret
1:      cmp     al, ds:[SU_CD0]
        je      9f
        xor     eax, eax
        mov     ds:[E_SETTINGS + 6], al
        mov     ds:[E_SETTINGS + 7], ax
        mov     ds:[E_SETTINGS + 9], eax
        mov     al, ds:[SU_CDSEL]
        sub     al, 2
        jb      9f
        push    fs
        push    ds
        pop     fs
        call    cd_ident
        pop     fs
        mov     byte ptr ds:[E_SETTINGS + 6], 1
        mov     ds:[E_SETTINGS + 7], ax
        mov     ds:[E_SETTINGS + 9], edx
9:      ret
su_chflag:
        xor     ds:[SU_FLAGS], ah
        ret
# the date / time field by CL
su_chdate:
        call    su_edited
        movzx   bx, byte ptr ds:[SU_FLD]
        call    su_range                        # AX the value, DX..DI its range
        movsx   cx, cl
        add     ax, cx
        cmp     ax, dx
        jge     2f
        mov     ax, di
2:      cmp     ax, di
        jle     su_put
        mov     ax, dx
# AX -> the field BX; a shorter month takes the day back
su_put: test    bx, bx
        jnz     1f
        mov     ds:[SU_YEAR], ax
        jmp     2f
1:      mov     ds:[SU_MON + bx - 1], al
2:      call    su_mdays
        cmp     ds:[SU_DAY], al
        jbe     3f
        mov     ds:[SU_DAY], al
3:      ret
su_edited:
        cmp     byte ptr ds:[SU_EDIT], 0
        jne     1f
        mov     byte ptr ds:[SU_EDIT], 1
        mov     byte ptr ds:[SU_SEC], 0
1:      ret
# field BX: AX = its value, DX / DI = the smallest / largest one
su_range:
        mov     ax, ds:[SU_YEAR]
        mov     dx, 1980
        mov     di, 2099
        test    bx, bx
        jz      1f
        movzx   dx, byte ptr cs:[su_min + bx - 1]
        movzx   di, byte ptr cs:[su_max + bx - 1]
        movzx   ax, byte ptr ds:[SU_MON + bx - 1]
        cmp     bx, 2
        jne     1f
        call    su_mdays                        # the day: up to the month's length
        movzx   di, al
        movzx   ax, byte ptr ds:[SU_DAY]
1:      ret
# AL <- the days of SU_MON / SU_YEAR
su_mdays:
        push    si
        movzx   si, byte ptr ds:[SU_MON]
        mov     al, cs:[su_days + si - 1]
        cmp     si, 2
        jne     1f
        test    word ptr ds:[SU_YEAR], 3        # (1980-2099: every 4th year; 2000 too)
        jnz     1f
        inc     al
1:      pop     si
        ret

# a digit (AL) typed into the date / time
su_digit:
        cmp     byte ptr ds:[SU_SEL], 0
        jne     9f
        sub     al, '0'
        movzx   cx, al
        cmp     byte ptr ds:[SU_TN], 0
        jne     1f
        mov     word ptr ds:[SU_TV], 0
1:      imul    ax, word ptr ds:[SU_TV], 10
        add     ax, cx
        mov     ds:[SU_TV], ax
        inc     byte ptr ds:[SU_TN]
        movzx   bx, byte ptr ds:[SU_FLD]
        call    su_range
        mov     cl, 4
        test    bx, bx
        jz      2f
        mov     cl, 2
        imul    ax, word ptr ds:[SU_TV], 10     # (one digit that cannot be followed by another is enough)
        cmp     ax, di
        ja      3f
2:      cmp     ds:[SU_TN], cl
        jb      9f
3:      call    su_commit
        jc      9f
        cmp     byte ptr ds:[SU_FLD], 4         # on to the next field
        jae     9f
        inc     byte ptr ds:[SU_FLD]
9:      ret
# take the typed digits; CF = not a possible value (the field keeps its old one, the help line says so)
su_commit:
        movzx   bx, byte ptr ds:[SU_FLD]
        mov     ax, ds:[SU_TV]
        mov     cl, ds:[SU_TN]
        mov     byte ptr ds:[SU_TN], 0
        test    bx, bx
        jnz     1f
        cmp     cl, 2                           # a year in two digits: 1980-2079
        ja      1f
        add     ax, 1900
        cmp     ax, 1980
        jae     1f
        add     ax, 100
1:      push    ax
        call    su_range
        pop     ax
        cmp     ax, dx
        jb      2f
        cmp     ax, di
        ja      2f
        call    su_edited
        call    su_put
        clc
        ret
2:      mov     word ptr ds:[SU_MSG], offset msg_su_range
        stc
        ret

# the working copy of the clock from the RTC (read again if the second changed meanwhile)
su_rtc: mov     cx, 8
1:      push    cx
        xor     al, al
        call    cmos_read
        mov     ds:[SU_SEC], al
        mov     al, 0x09
        call    cmos_read
        call    bcd2bin
        movzx   bx, al
        mov     al, 0x32
        call    cmos_read
        call    bcd2bin
        cmp     al, 19
        jae     2f
        mov     al, 20
2:      movzx   ax, al
        imul    ax, ax, 100
        add     ax, bx
        mov     ds:[SU_YEAR], ax
        mov     al, 0x08
        call    cmos_read
        call    bcd2bin
        dec     al                              # (a month outside 1-12 would index past the table)
        cmp     al, 12
        jb      3f
        xor     al, al
3:      inc     al
        mov     ds:[SU_MON], al
        mov     al, 0x07
        call    cmos_read
        call    bcd2bin
        mov     ds:[SU_DAY], al
        mov     al, 0x04
        call    cmos_read
        call    bcd2bin
        mov     ds:[SU_HOUR], al
        mov     al, 0x02
        call    cmos_read
        call    bcd2bin
        mov     ds:[SU_MIN], al
        xor     al, al
        call    cmos_read
        pop     cx
        cmp     al, ds:[SU_SEC]
        loopne  1b
        ret

# ---------------------------------------------------------------- the screen
# the parts that do not change
su_frame:
        call    su_frame0
        jmp     su_frame1
# a blank screen with the title and key lines (also the boot menu's, boot.S)
su_frame0:
        mov     ax, 0x0003
        int     0x10
        mov     ah, 0x01                        # no cursor
        mov     cx, 0x2000
        int     0x10
        mov     ax, 0x0600                      # all blue
        mov     bh, SU_ATTR
        xor     cx, cx
        mov     dx, 0x184F
        int     0x10
        mov     ax, 0x0600                      # the title and key lines
        mov     bh, SU_TITLE
        xor     cx, cx
        mov     dx, 0x004F
        int     0x10
        mov     ax, 0x0600
        mov     bh, SU_BAR
        mov     cx, 0x1800
        mov     dx, 0x184F
        int     0x10
        ret
su_frame1:
        mov     dx, SU_LEFT
        mov     bl, SU_TITLE
        lea     si, msg_su_title
        call    su_str
        mov     dx, SU_LEFT + SU_WIDTH - 5
        lea     si, msg_su_ver
        call    su_str
        mov     dx, 0x1800 + SU_LEFT
        mov     bl, SU_BAR
        lea     si, msg_su_keys
        call    su_str
        mov     dh, SU_R0
        mov     ch, SU_R0 + 9
        lea     si, msg_su_set
        call    su_box
        mov     dh, SU_R1
        mov     ch, SU_R1 + 7
        lea     si, msg_su_info
        call    su_box
        mov     dh, SU_R2
        mov     ch, SU_R2 + SU_HLINES + 1
        lea     si, msg_su_help
        call    su_box
# the computer (read-only)
        lea     di, su_infos
        mov     dh, SU_R1 + 1
1:      mov     si, cs:[di]
        test    si, si
        jz      2f
        push    di
        mov     dl, SU_LCOL
        mov     bl, SU_ATTR
        call    su_str
        mov     dl, SU_VCOL
        mov     bl, SU_VAL
        call    su_at
        pop     di
        push    di
        push    dx
        call    word ptr cs:[di + 2]
        pop     dx
        pop     di
        add     di, 4
        inc     dh
        jmp     1b
2:      ret

# a box on rows DH-CH with the title SI
su_box: push    si
        push    dx
        mov     ax, 0xBFDA                      # the corners (AL left, AH right)
        call    su_rule
1:      inc     dh
        cmp     dh, ch
        je      2f
        mov     bl, SU_LINE
        mov     dl, SU_LEFT
        mov     al, 0xB3
        call    su_chat
        mov     dl, SU_LEFT + SU_WIDTH - 1
        call    su_chat
        jmp     1b
2:      mov     ax, 0xD9C0
        call    su_rule
        pop     dx
        pop     si
        mov     dl, SU_LEFT + 2
        mov     bl, SU_BOXT
        jmp     su_str
# a line across row DH: AL, horizontal, AH
su_rule:
        push    cx
        mov     bl, SU_LINE
        push    ax
        mov     dl, SU_LEFT
        call    su_chat
        inc     dl
        call    su_at
        mov     ax, 0x09C4
        mov     bx, SU_LINE
        mov     cx, SU_WIDTH - 2
        int     0x10
        pop     ax
        mov     al, ah
        mov     dl, SU_LEFT + SU_WIDTH - 1
        call    su_chat
        pop     cx
        ret
# AL at DH:DL in attribute BL
su_chat:
        call    su_at
        jmp     su_chr

# the rows with the selected field highlighted, and the help line
su_items:
        xor     cx, cx
1:      push    cx
        call    su_item
        pop     cx
        inc     cx
        cmp     cl, SU_ROWS
        jb      1b
        movzx   bx, byte ptr ds:[SU_SEL]
        shl     bx, 1
        mov     si, cs:[su_helps + bx]
        mov     ax, ds:[SU_MSG]
        test    ax, ax
        jz      su_help
        mov     si, ax
        mov     bl, SU_WARN
        jmp     su_help1
# SI in the help line
su_help:
        mov     bl, SU_ATTR
su_help1:
        push    bx
        push    si
        mov     dh, SU_R2 + 1                   # clear the box's text lines
1:      mov     dl, SU_LEFT + 2
        call    su_at
        mov     ax, 0x0920
        mov     bx, SU_ATTR
        mov     cx, SU_WIDTH - 4
        int     0x10
        inc     dh
        cmp     dh, SU_R2 + SU_HLINES + 1
        jb      1b
        pop     si
        pop     bx
        mov     dh, SU_R2 + 1                   # the text: '\n' starts the next line, and a line that reaches the
2:      mov     dl, SU_LCOL                     # box's edge goes on in the next one (never past the last line)
        call    su_at
3:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      5f
        cmp     al, 10
        je      4f
        cmp     dl, SU_HEND
        jb      6f
        inc     dh                              # (the edge: on in the next line)
        cmp     dh, SU_R2 + SU_HLINES + 1
        jae     5f
        mov     dl, SU_LCOL
        call    su_at
6:      call    su_chr
        inc     dl
        jmp     3b
4:      inc     dh
        cmp     dh, SU_R2 + SU_HLINES + 1
        jb      2b
5:      ret
# row CL
su_item:
        movzx   di, cl
        shl     di, 1
        mov     dh, cs:[su_rown + di]
        mov     ax, 0x2000 + SU_ATTR            # the marker and the attributes of the label / value
        mov     bl, SU_VAL
        cmp     cl, ds:[SU_SEL]
        jne     1f
        mov     ax, 0x1000 + SU_VAL
        mov     bl, SU_HI
1:      mov     ds:[SU_TATTR], bl
        mov     bl, al
        mov     al, ah
        mov     dl, SU_LCOL - 2
        call    su_chat
        mov     dl, SU_LCOL
        mov     si, cs:[su_labels + di]
        call    su_str
        cmp     cl, 1
        jb      su_date
        mov     al, 0x01
        je      su_onoff
        mov     al, 0x02
        cmp     cl, 2
        je      su_onoff
        cmp     cl, 3
        je      su_posval
        cmp     cl, 4
        je      su_diskval
        cmp     cl, 5
        je      su_cdval
        cmp     cl, 6
        je      su_fdval
        cmp     cl, 7
        je      su_bootval
        ret
# the boot order row's value: the devices with commas (the floppy only where the bitstream has it)
su_bootval:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        call    su_at
        mov     al, ' '
        call    su_chr
        mov     al, ds:[SU_DISK]
        call    boot_order
        mov     cx, 3
        xor     dl, dl                          # (DL: one was shown)
1:      push    si
        mov     al, cs:[si]
        cmp     al, 3
        jne     2f
        cmp     byte ptr ds:[E_FD_STAT], 0
        je      3f
2:      test    dl, dl
        jz      4f
        lea     si, msg_cd_sep
        call    su_puts
4:      pop     si
        push    si
        movzx   si, byte ptr cs:[si]
        shl     si, 1
        mov     si, cs:[su_bdev - 2 + si]
        call    su_puts
        mov     dl, 1
3:      pop     si
        inc     si
        loop    1b
        mov     al, ' '
        call    su_chr
        mov     bl, SU_ATTR
        jmp     su_pad
# the floppy row's value: the disk's name / No disk
su_fdval:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        call    su_at
        lea     si, msg_su_cdnone
        mov     al, ds:[E_FD_STAT]
        cmp     al, 1
        jb      su_cdval1
        lea     si, msg_su_fdnone
        je      su_cdval1
        lea     si, msg_su_fdno
        mov     al, ds:[SU_FDSEL]
        test    al, al
        jz      su_cdval1
        add     al, FD_SLOT - 1
        jmp     su_cdval2
# the CD-ROM row's value: Off / No disc / the disc's name (up to SU_CDW columns, "..." when cut), blanks after it to the
# box's edge
        .set SU_CDW, SU_LEFT + SU_WIDTH - 2 - SU_VCOL - 1
su_cdval:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        call    su_at
        lea     si, msg_su_cdnone
        cmp     byte ptr ds:[E_CD_STAT], 0
        je      1f
        lea     si, msg_su_off
        mov     al, ds:[SU_CDSEL]
        test    al, al
        jz      1f
        lea     si, msg_su_cdno
        sub     al, 2
        jb      1f
su_cdval2:
        push    fs
        push    ds
        pop     fs
        call    cd_ident                        # its name -> CD_NAMEB
        mov     cx, SU_CDW
        call    cd_fit                          # CX characters of it, CF: "..."
        pop     fs
        pushf
        mov     al, ' '
        call    su_chr
        mov     si, CD_NAMEB
        jcxz    3f
2:      mov     al, ds:[si]
        inc     si
        call    su_chr
        loop    2b
3:      popf
        jnc     su_pad
        lea     si, msg_su_dots
        call    su_puts
        jmp     su_pad
su_cdval1:
1:      call    su_puts                         # (a fixed text: blanks over a longer name)
        mov     bl, SU_ATTR
# blanks in attribute BL from the cursor to the box's last inner column
su_pad: push    ax
        push    bx
        push    cx
        push    dx
        mov     ah, 0x03
        xor     bh, bh
        int     0x10
        cmp     dl, SU_LEFT + SU_WIDTH - 2
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        jae     9f
        mov     al, ' '
        call    su_chr
        jmp     su_pad
9:      ret
# the NumLock / quick boot rows' value: On / Off (CMOS 42h bit AL)
su_onoff:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        lea     si, msg_su_off
        test    ds:[SU_FLAGS], al
        jz      4f
        lea     si, msg_su_on
4:      jmp     su_str
# the display position row's value: standard / moved
su_posval:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        lea     si, msg_su_pstd
        push    cx
        push    di
        mov     di, E_POS
        mov     cx, 5
1:      cmp     word ptr ds:[di], 0
        jne     2f
        add     di, 2
        loop    1b
        jmp     3f
2:      lea     si, msg_su_pmov
3:      pop     di
        pop     cx
        jmp     su_str
# the hard disk size row's value: Auto / Bitstream
su_diskval:
        mov     dl, SU_VCOL - 1
        mov     bl, ds:[SU_TATTR]
        lea     si, msg_su_dauto
        test    byte ptr ds:[SU_DISK], 0x01
        jz      1f
        lea     si, msg_su_dbits
1:      jmp     su_str
# the date and time row's value
su_date:
        mov     dh, cs:[su_rown]
        xor     bp, bp                          # BP = the field
1:      mov     dl, cs:[su_fcol + bp]
        call    su_at
        mov     bl, SU_VAL
        mov     cx, 2
        mov     ax, ds:[SU_YEAR]
        test    bp, bp
        jz      2f
        mov     si, bp
        movzx   ax, byte ptr ds:[SU_MON + si - 1]
2:      jnz     3f
        mov     cx, 4
3:      cmp     byte ptr ds:[SU_SEL], 0
        jne     4f
        mov     si, bp
        push    ax
        mov     ax, si
        cmp     al, ds:[SU_FLD]
        pop     ax
        jne     4f
        mov     bl, SU_HI
        cmp     byte ptr ds:[SU_TN], 0
        je      4f
        mov     ax, ds:[SU_TV]                  # being typed: the digits so far, then underscores
        sub     cl, ds:[SU_TN]
        push    cx
        movzx   cx, byte ptr ds:[SU_TN]
        call    su_num
        pop     cx
        jcxz    5f
6:      mov     al, '_'
        call    su_chr
        loop    6b
        jmp     5f
4:      call    su_num
5:      mov     al, cs:[su_fsep + bp]           # the separator after it
        mov     bl, SU_VAL
        call    su_chr
        inc     bp
        cmp     bp, 5
        jb      1b
        mov     al, ds:[SU_SEC]                 # the seconds: shown only
        mov     bl, SU_ATTR
        shr     al, 4
        add     al, '0'
        call    su_chr
        mov     al, ds:[SU_SEC]
        and     al, 0x0F
        add     al, '0'
        jmp     su_chr

# the computer panel's values (at the cursor, attribute BL)
su_i_cpu:
        call    cpu_name                # "486" / "Pentium" (post.S, from CPUID)
        call    su_puts
        lea     si, msg_si_fpu
        cmp     byte ptr ds:[E_FPU], 1
        je      su_puts
        lea     si, msg_si_nofpu
        jmp     su_puts
su_i_mem:
        mov     eax, ds:[E_EXTKB]
        push    eax
        add     eax, 1024
        shr     eax, 10
        call    su_dec
        lea     si, msg_si_mb
        call    su_puts
        pop     eax
        call    su_dec
        lea     si, msg_si_ext
        jmp     su_puts
su_i_disk:
        lea     si, msg_si_none
        test    byte ptr ds:[E_HD_FLAGS], 1
        jz      su_puts
        mov     eax, ds:[E_HD_TOTAL]
        shr     eax, 11
        call    su_dec
        lea     si, msg_si_mb
        call    su_puts
        movzx   eax, word ptr ds:[E_HD_PCYL]
        call    su_dec
        lea     si, msg_si_x
        call    su_puts
        movzx   eax, word ptr ds:[E_HD_PHEAD]
        call    su_dec
        lea     si, msg_si_x
        call    su_puts
        movzx   eax, word ptr ds:[E_HD_PSPT]
        call    su_dec
        lea     si, msg_lba
        test    byte ptr ds:[E_HD_FLAGS], 2
        jz      1f
        call    su_puts
1:      mov     al, ')'
        jmp     su_chr
su_i_mouse:
        push    es
        push    0x40
        pop     es
        test    byte ptr es:[B_EQUIP], 0x04
        pop     es
        lea     si, msg_si_mouse
        jnz     su_puts
        lea     si, msg_si_none
        jmp     su_puts
su_i_bios:
        lea     si, msg_si_bios
        jmp     su_puts
su_i_keep:
        call    nv_present
        lea     si, msg_si_flash
        jnc     su_puts
        lea     si, msg_si_cmos
        jmp     su_puts

# AX as CX decimal digits (zero-padded), attribute BL
su_num: push    bp
        push    dx
        push    di
        mov     bp, cx
        mov     di, 10
1:      xor     dx, dx
        div     di
        push    dx
        loop    1b
        mov     cx, bp
2:      pop     ax
        add     al, '0'
        call    su_chr
        loop    2b
        pop     di
        pop     dx
        pop     bp
        ret
# EAX in decimal, attribute BL
su_dec: push    ecx
        push    edx
        push    di
        mov     ecx, 10
        xor     di, di
1:      xor     edx, edx
        div     ecx
        push    dx
        inc     di
        test    eax, eax
        jnz     1b
2:      pop     ax
        add     al, '0'
        call    su_chr
        dec     di
        jnz     2b
        pop     di
        pop     edx
        pop     ecx
        ret
# cursor to DH:DL
su_at:  push    ax
        push    bx
        mov     ah, 0x02
        xor     bh, bh
        int     0x10
        pop     bx
        pop     ax
        ret
# CS:SI at DH:DL (su_str) / at the cursor (su_puts) in attribute BL
su_str: call    su_at
su_puts:
        mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        call    su_chr
        jmp     su_puts
2:      ret
# AL at the cursor in attribute BL, cursor + 1
su_chr: pusha
        mov     ah, 0x09
        xor     bh, bh
        mov     cx, 1
        int     0x10
        mov     ah, 0x03
        int     0x10
        inc     dl
        mov     ah, 0x02
        int     0x10
        popa
        ret

# BCD <-> binary (AL)
bcd2bin:
        push    cx
        mov     cl, al
        shr     al, 4
        mov     ch, 10
        mul     ch
        and     cl, 0x0F
        add     al, cl
        pop     cx
        ret
bin2bcd:
        push    cx
        xor     ah, ah
        mov     cl, 10
        div     cl
        shl     al, 4
        or      al, ah
        pop     cx
        ret

        .section .rodata
su_min:   .byte  1, 1, 0, 0                     # month, day, hour, minute
su_max:   .byte  12, 31, 23, 59
su_days:  .byte  31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
su_fcol:  .byte  SU_VCOL, SU_VCOL + 5, SU_VCOL + 8, SU_VCOL + 12, SU_VCOL + 15
su_fsep:  .ascii "-- ::"
su_rown:  .word  SU_R0 + 1, SU_R0 + 2, SU_R0 + 3, SU_R0 + 4, SU_R0 + 5, SU_R0 + 6, SU_R0 + 7, SU_R0 + 8
su_labels: .word su_l0, su_l1, su_l2, su_lp, su_ld, su_lc, su_lf, su_lb
su_helps:  .word su_h0, su_h1, su_h2, su_hp, su_hd, su_hc, su_hf, su_hb
su_bdev:   .word msg_su_bhd, msg_su_bcd, msg_su_bfd
su_infos:  .word su_n0, su_i_cpu, su_n1, su_i_mem, su_n2, su_i_disk, su_n3, su_i_mouse, su_n4, su_i_bios
           .word su_n5, su_i_keep, 0
su_l0:    .asciz "Date and time"
su_l1:    .asciz "NumLock at boot"
su_l2:    .asciz "Quick boot"
su_lp:    .asciz "Display position"
su_hp:    .asciz "Move the picture for a capture adapter that shows it off-centre.\nEnter: the display position screen."
msg_su_pstd:  .asciz " Standard (Enter: change) "
msg_su_pmov:  .asciz " Moved (Enter: change)    "
su_ld:    .asciz "Hard disk size"
su_hd:    .asciz "Auto: the hard disk is sized from the SD card's partitions.\nBitstream: the fixed size built into the bitstream.\n+ / -: change."
msg_su_dauto: .asciz " Auto      "
msg_su_dbits: .asciz " Bitstream "
su_lc:    .asciz "CD-ROM"
su_hc:    .asciz "The disc in the CD-ROM drive: one of the .ISO files in the SD\ncard's CDROMS partition, no disc, or Off (no drive).\n+ / -: change.  Ctrl+Alt+Scroll Lock changes the disc at any time."
msg_su_cdno:   .asciz " No disc "
msg_su_dots:   .asciz "..."
msg_su_cdnone: .asciz " Not in this bitstream "
su_lf:    .asciz "Floppy A:"
su_hf:    .asciz "The disk in floppy drive A: one of the .IMG / .IMA files in the\nSD card's CDROMS partition, or no disk.  + / -: change.\nCtrl+Alt+Scroll Lock changes the disk at any time."
msg_su_fdno:   .asciz " No disk "
msg_su_fdnone: .asciz " No disk images on the card "
su_lb:    .asciz "Boot order"
su_hb:    .asciz "The drive the computer starts from first, and the ones after it.\n+ / -: change.  F11 at the start screen: choose a drive once."
msg_su_bhd:   .asciz "Hard disk"
msg_su_bcd:   .asciz "CD-ROM"
msg_su_bfd:   .asciz "Floppy"
su_h0:    .asciz "The date and time of the computer's clock.\nLeft / Right: the field.  + / - (PgUp / PgDn): change it,\nor type the digits."
su_h1:    .asciz "Turn NumLock on when the computer starts.\n+ / -: On / Off."
su_h2:    .asciz "Shorten the 5 second start screen to half a second.\n+ / -: On / Off."
su_n0:    .asciz "Processor"
su_n1:    .asciz "Memory"
su_n2:    .asciz "Hard disk"
su_n3:    .asciz "Mouse"
su_n4:    .asciz "System BIOS"
su_n5:    .asciz "Settings kept in"
msg_si_fpu:   .asciz " with floating point unit"
msg_si_nofpu: .asciz " without floating point unit"
msg_si_mb:    .asciz " MB  ("
msg_si_ext:   .asciz " KB above the first megabyte)"
msg_si_x:     .asciz " x "
msg_si_none:  .asciz "Not found"
msg_si_mouse: .asciz "PS/2"
msg_si_bios:  .ascii "Vayner Systems BIOS v"
          VERSION_STR
          .byte 0
msg_si_flash: .asciz "Flash memory (kept without power)"
msg_si_cmos:  .asciz "CMOS (lost when the power goes off)"
msg_su_title: .asciz "Vayner Systems BIOS Setup"
msg_su_ver:   .ascii " v"
          VERSION_STR
          .byte 0
msg_su_keys:  .byte 0x18, 0x19
          .ascii " Row   "
          .byte 0x1B, 0x1A
          .asciz " Field   +/- Change   0-9 Type   F10 Save, restart   Esc Exit"
msg_su_set:   .asciz " Settings "
msg_su_info:  .asciz " This computer "
msg_su_help:  .asciz " Help "
msg_su_on:    .asciz " On  "
msg_su_off:   .asciz " Off "
msg_su_range: .asciz "That value is not possible here - the old one is kept."
msg_su_saving: .asciz "Saving the settings..."
msg_su_failed: .asciz "Flash write failed: the settings last until power-off only.\nPress a key."
msg_su_saved: .asciz "Settings saved, restarting.\n"
        .text
