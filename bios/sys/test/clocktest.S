# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Clock-save test disk (sim/sysbios, +board_reset): the BIOS keeps the clock the system last ran with in the
# settings flash (bios/sys/settings.S, clock_save).
#   run 1 (empty flash): the clock is not 25 Dec 2026 -> set 2026-12-25 13:45 with INT 1Ah (as DOS DATE / TIME do),
#          mark CMOS 7Fh, restart as Windows does (1234h at 40:72h, jump to FFFF:0000) -> the BIOS's warm POST saves
#          the clock ("Clock saved to flash") -> this sector again: the mark is there -> the clock still says so: PASS
#   run 2 (+nv_in = run 1's flash: a power-off): POST restores the record -> the clock says 2026-12-25 13:45: PASS
# Console port 8888h, exit code port 888Ch (0 = PASS).

        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     ah, 0x04                # the date: CH century, CL year, DH month, DL day
        int     0x1A
        cmp     cx, 0x2026
        jne     set
        cmp     dx, 0x1225
        jne     set
        mov     ah, 0x02                # the time: CH hours, CL minutes
        int     0x1A
        cmp     cx, 0x1345
        je      1f
        cmp     cx, 0x1346              # (a minute may have passed)
        jne     fail
1:      mov     al, 0x7F                # the mark: after the restart, else after a power-off
        call    cmos_rd
        lea     si, m_warm
        cmp     al, 0xA5
        je      2f
        lea     si, m_cold
2:      call    puts
        xor     ah, ah
        mov     al, 0x7F
        call    cmos_wr
        lea     si, m_pass
        call    puts
        xor     al, al
        jmp     exit

set:    mov     al, 0x7F                # the mark already set: the restart lost the clock
        call    cmos_rd
        cmp     al, 0xA5
        je      fail
        mov     ah, 0xA5
        mov     al, 0x7F
        call    cmos_wr
        mov     ah, 0x05
        mov     cx, 0x2026
        mov     dx, 0x1225
        int     0x1A
        mov     ah, 0x03
        mov     cx, 0x1345
        xor     dx, dx
        int     0x1A
        lea     si, m_set
        call    puts
        mov     word ptr ds:[0x472], 0x1234
        ljmp    0xFFFF, 0x0000

fail:   lea     si, m_fail
        call    puts
        mov     al, 1
exit:   mov     dx, 0x888C
        out     dx, al
9:      hlt
        jmp     9b

cmos_rd:                                # AL = register -> AL
        or      al, 0x80
        out     0x70, al
        in      al, 0x71
        ret
cmos_wr:                                # register AL := AH
        or      al, 0x80
        out     0x70, al
        mov     al, ah
        out     0x71, al
        ret
puts:   mov     dx, 0x8888
1:      lodsb
        test    al, al
        jz      2f
        out     dx, al
        jmp     1b
2:      ret

m_set:  .asciz "clocktest: set 2026-12-25 13:45, restarting\r\n"
m_warm: .asciz "clocktest: after the restart, "
m_cold: .asciz "clocktest: after a power-off (restored from flash), "
m_pass: .asciz "clock right: PASS\r\n"
m_fail: .asciz "clocktest: FAIL\r\n"
        .org    510
        .byte   0x55, 0xAA
