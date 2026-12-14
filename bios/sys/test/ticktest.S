# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Time-of-day test disk (sim/sysbios, TEST=ticktest): POST sets the BIOS tick count (40:6Ch, INT 1Ah AH=00h) from
# the RTC's time, as a PC BIOS does - DOS and Windows take their time of day from it (without it: 00:00, "12:00 AM").
#   run 1: set the RTC to 13:45:00 with INT 1Ah AH=03h, mark CMOS 7Eh, restart as Windows does (1234h at 40:72h,
#          jump to FFFF:0000) -> POST again -> this sector again: the mark is there -> the tick count must be
#          13:45:00's (901220) up to two minutes later: PASS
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
        mov     al, 0x7E
        call    cmos_rd
        cmp     al, 0x5A
        jne     set
        xor     ah, ah                  # clear the mark (the next run starts over)
        mov     al, 0x7E
        call    cmos_wr
        xor     ah, ah                  # the tick count: CX:DX
        int     0x1A
        shl     ecx, 16
        mov     cx, dx
        cmp     ecx, 901220             # 13:45:00 = 49500 s * 1800B0h / 86400
        jb      fail
        cmp     ecx, 901220 + 2185      # + 2 minutes
        ja      fail
        lea     si, m_pass
        call    puts
        xor     al, al
        jmp     exit

set:    mov     ah, 0x5A
        mov     al, 0x7E
        call    cmos_wr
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

m_set:  .asciz "ticktest: RTC set to 13:45:00, restarting\r\n"
m_pass: .asciz "ticktest: tick count = the RTC's time: PASS\r\n"
m_fail: .asciz "ticktest: tick count is not the RTC's time: FAIL\r\n"
        .org    510
        .byte   0x55, 0xAA
