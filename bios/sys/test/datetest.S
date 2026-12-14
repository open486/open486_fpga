# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Setup date keys test disk (sim/sysbios, TEST=datetest CARD=setupdate, DEFINES=UART_KBD, +board_reset): the keys
# (bios/sys/test/mksizedisk.py) open Setup, type the year 2030 on the date row, go back to the year (Left), then
# + PgUp PgUp PgDn - (2031), F10: saved, a board reset -> this sector: the clock's year must be 2031.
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
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     ah, 0x04                # the date: CH century, CL year (BCD)
        int     0x1A
        mov     bx, cx
        lea     si, m_year
        call    puts
        mov     ax, bx
        call    hex4
        lea     si, m_crlf
        call    puts
        cmp     bx, 0x2031
        jne     fail
        lea     si, m_pass
        call    puts
        xor     al, al
        jmp     exit
fail:   lea     si, m_fail
        call    puts
        mov     al, 1
exit:   mov     dx, 0x888C
        out     dx, al
9:      hlt
        jmp     9b

hex4:   mov     cx, 4                   # AX in hex
1:      rol     ax, 4
        push    ax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dx, 0x8888
        out     dx, al
        pop     ax
        loop    1b
        ret
puts:   mov     dx, 0x8888
1:      lodsb
        test    al, al
        jz      2f
        out     dx, al
        jmp     1b
2:      ret

m_year: .asciz "datetest: the year "
m_crlf: .asciz "\r\n"
m_pass: .asciz "datetest: PASS\r\n"
m_fail: .asciz "datetest: FAIL (2031 expected)\r\n"
        .org    510
        .byte   0x55, 0xAA
