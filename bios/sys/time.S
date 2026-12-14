# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Timer tick (INT 08h), time of day / RTC (INT 1Ah), RTC interrupt (INT 70h: the periodic
# interrupt behind INT 15h AH=83h/86h, the alarm -> INT 4Ah).

int08:
        push    ds
        push    ax
        push    0x40
        pop     ds
        inc     dword ptr ds:[B_TICKS]
        cmp     dword ptr ds:[B_TICKS], 0x001800B0      # 24 hours
        jb      1f
        mov     dword ptr ds:[B_TICKS], 0
        mov     byte ptr ds:[B_MIDNIGHT], 1
1:      int     0x1C
        cli
        mov     al, 0x20
        out     0x20, al
        pop     ax
        pop     ds
        iret

# wait (bounded) while an RTC update is in progress
rtc_wait_uip:
        push    cx
        mov     cx, 0xFFFF
1:      mov     al, 0x0A
        call    cmos_read
        test    al, 0x80
        loopnz  1b
        pop     cx
        ret

# the time-of-day tick count (BDA 40:6Ch) from the RTC's time - POST's last step, as a PC BIOS does (DOS and
# Windows take their time of day from it: without it they start at 00:00, "12:00 AM"). The RTC is BCD, 24 h
# (init_rtc). ticks = seconds * 1800B0h / 86400 (1800B0h ticks a day)
rtc_to_ticks:
        pushad
        push    ds
        call    rtc_wait_uip
        mov     al, 0x04                # hours
        call    cmos_read
        call    bcd2bin
        movzx   ebx, al
        imul    ebx, ebx, 60
        mov     al, 0x02                # minutes
        call    cmos_read
        call    bcd2bin
        movzx   eax, al
        add     ebx, eax
        imul    ebx, ebx, 60
        mov     al, 0x00                # seconds
        call    cmos_read
        call    bcd2bin
        movzx   eax, al
        add     eax, ebx
        cmp     eax, 86400              # (a bad RTC value: midnight)
        jb      1f
        xor     eax, eax
1:      mov     ecx, 0x001800B0
        mul     ecx
        mov     ecx, 86400
        div     ecx
        push    0x40
        pop     ds
        pushf
        cli
        mov     ds:[B_TICKS], eax
        mov     byte ptr ds:[B_MIDNIGHT], 0
        popf
        pop     ds
        popad
        ret

int1a:
        sti
        cld
        INT_ENTER
        push    0x40
        pop     ds
        .if LOG
        push    ax
        mov     al, 0x1A
        call    log_call
        pop     ax
        .endif
        and     word ptr [bp + F_FL], 0xFFFE
        cmp     ah, 0x07
        ja      t_out
        movzx   si, ah
        shl     si, 1
        jmp     word ptr cs:[t_table + si]
t_err:  or      word ptr [bp + F_FL], 1
t_out:  INT_LEAVE

t_read_ticks:                           # 00h
        cli
        mov     ax, ds:[B_TICKS]
        mov     [bp + F_DX], ax
        mov     ax, ds:[B_TICKS + 2]
        mov     [bp + F_CX], ax
        mov     al, ds:[B_MIDNIGHT]
        mov     [bp + F_AL], al
        mov     byte ptr ds:[B_MIDNIGHT], 0
        sti
        jmp     t_out
t_set_ticks:                            # 01h
        cli
        mov     ds:[B_TICKS], dx
        mov     ds:[B_TICKS + 2], cx
        mov     byte ptr ds:[B_MIDNIGHT], 0
        sti
        jmp     t_out
t_read_time:                            # 02h: CH hours, CL minutes, DH seconds, DL DST
        call    rtc_wait_uip
        mov     al, 0x00
        call    cmos_read
        mov     [bp + F_DH], al
        mov     al, 0x02
        call    cmos_read
        mov     [bp + F_CL], al
        mov     al, 0x04
        call    cmos_read
        mov     [bp + F_CH], al
        mov     al, 0x0B
        call    cmos_read
        and     al, 1
        mov     [bp + F_DL], al
        jmp     t_out
t_set_time:                             # 03h
        call    rtc_set_begin
        mov     al, 0x00
        mov     ah, dh
        call    cmos_write
        mov     al, 0x02
        mov     ah, cl
        call    cmos_write
        mov     al, 0x04
        mov     ah, ch
        call    cmos_write
        mov     al, 0x0B                # end SET, DST from DL
        call    cmos_read
        and     al, 0x7E
        mov     ah, dl
        and     ah, 1
        or      ah, al
        mov     al, 0x0B
        call    cmos_write
        jmp     t_out
t_read_date:                            # 04h: CH century, CL year, DH month, DL day
        call    rtc_wait_uip
        mov     al, 0x32
        call    cmos_read
        mov     [bp + F_CH], al
        mov     al, 0x09
        call    cmos_read
        mov     [bp + F_CL], al
        mov     al, 0x08
        call    cmos_read
        mov     [bp + F_DH], al
        mov     al, 0x07
        call    cmos_read
        mov     [bp + F_DL], al
        jmp     t_out
t_set_date:                             # 05h
        call    rtc_set_begin
        mov     al, 0x32
        mov     ah, ch
        call    cmos_write
        mov     al, 0x09
        mov     ah, cl
        call    cmos_write
        mov     al, 0x08
        mov     ah, dh
        call    cmos_write
        mov     al, 0x07
        mov     ah, dl
        call    cmos_write
        call    rtc_set_end
        jmp     t_out
t_set_alarm:                            # 06h: CH hours, CL minutes, DH seconds
        mov     al, 0x0B
        call    cmos_read
        test    al, 0x20
        jnz     t_err                   # already set
        mov     al, 0x01
        mov     ah, dh
        call    cmos_write
        mov     al, 0x03
        mov     ah, cl
        call    cmos_write
        mov     al, 0x05
        mov     ah, ch
        call    cmos_write
        mov     al, 0x0B
        call    cmos_read
        or      al, 0x20
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
        in      al, 0xA1
        and     al, 0xFE                # IRQ 8
        out     0xA1, al
        jmp     t_out
t_reset_alarm:                          # 07h
        mov     al, 0x0B
        call    cmos_read
        and     al, 0xDF
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
        jmp     t_out

rtc_set_begin:                          # register B: SET
        call    rtc_wait_uip
        mov     al, 0x0B
        call    cmos_read
        or      al, 0x80
        mov     ah, al
        mov     al, 0x0B
        jmp     cmos_write
rtc_set_end:
        mov     al, 0x0B
        call    cmos_read
        and     al, 0x7F
        mov     ah, al
        mov     al, 0x0B
        jmp     cmos_write

        .section .rodata
        .p2align 1
t_table:
        .word   t_read_ticks, t_set_ticks, t_read_time, t_set_time
        .word   t_read_date, t_set_date, t_set_alarm, t_reset_alarm
        .text

# ---------------------------------------------------------------- INT 70h (IRQ 8)
int70:
        push    ds
        push    es
        pusha
        push    0x40
        pop     ds
        mov     al, 0x0C                # flags (reading clears them)
        call    cmos_read
        mov     bl, al
        mov     al, 0x0B
        call    cmos_read
        and     bl, al                  # only the enabled sources
        test    bl, 0x40                # periodic: the wait of INT 15h 83h / 86h
        jz      2f
        test    byte ptr ds:[B_WAITACT], 1
        jz      2f
        sub     dword ptr ds:[B_WAITCNT], 976
        jg      2f
        and     byte ptr ds:[B_WAITACT], 0xFE
        les     di, ds:[B_WAITPTR]
        or      byte ptr es:[di], 0x80
        mov     al, 0x0B                # periodic interrupt off
        call    cmos_read
        and     al, 0xBF
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
2:      test    bl, 0x20                # alarm
        jz      3f
        sti
        int     0x4A
        cli
3:      mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        popa
        pop     es
        pop     ds
        iret
