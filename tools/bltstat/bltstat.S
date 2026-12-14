# BLTSTAT.COM: the 2D blitter's registers (blt2d.v, ports 2A0h-2BFh), for checking after Windows ran with the
# accelerated driver. Run in plain DOS (e.g. after "Restart in MS-DOS mode", which keeps the hardware state).
#   ID/STATUS  DST  SRC  PITCH  SIZE  COLOR  BG
# BG = 0000DEAD: the driver timed out waiting for a fill and turned acceleration off (SIZE etc. are that fill's).
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: mov     dx, offset msg_hdr
        mov     ah, 9
        int     0x21
        mov     si, 0x2A0
1:      mov     dx, si
        in      eax, dx
        call    hex32
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        add     si, 4
        cmp     si, 0x2C0
        jb      1b
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        mov     dx, offset msg_rst
        mov     ah, 9
        int     0x21
        mov     dx, offset msg_cmos             # the driver's marks in CMOS 50h-57h
        mov     ah, 9
        int     0x21
        mov     bl, 0x50
3:      mov     al, bl
        out     0x70, al
        in      al, 0x71
        call    hex8
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        inc     bl
        cmp     bl, 0x58
        jb      3b
        mov     dx, offset msg_cmos2
        mov     ah, 9
        int     0x21
        mov     dx, 0x2A0
        in      eax, dx
        shr     eax, 16
        cmp     ax, 0x2D42
        mov     dx, offset msg_none
        jne     9f
        mov     dx, 0x2B8
        in      eax, dx
        cmp     eax, 0xDEAD
        mov     dx, offset msg_gave
        je      9f
        mov     dx, offset msg_ok
9:      mov     ah, 9
        int     0x21
        mov     ax, 0x4C00
        int     0x21
hex8:   push    eax
        shl     eax, 24
        mov     cx, 2
        call    hexn
        pop     eax
        ret
hex32:  mov     cx, 8
hexn:
1:      rol     eax, 4
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dl, al
        mov     ah, 2
        int     0x21
        pop     eax
        loop    1b
        ret
msg_hdr:  .ascii  "BLTSTAT  ID/STAT DST      SRC      PITCH    SIZE     COLOR    BG       RESET\r\n         $"
msg_nl:   .ascii  "\r\n$"
msg_rst:  .ascii  "RESET = count(16) : cause of the last reset (bits 8-12): 01 PLL lock lost, 02 RESET button,\r\n"
          .ascii  "  04 BTN0, 08 DDR3 calibration dropped, 10 the PC's own reset (8042 / port 92h / triple fault)\r\n$"
msg_cmos: .ascii  "Driver marks (CMOS 50-57): $"
msg_cmos2: .ascii "\r\n  50 = A1 blitter found at DriverInit (A0 not), 51 fills started, 52 finished, 53 given up,\r\n  54-57 = the status read when it gave up (low byte first).\r\n$"
msg_none: .ascii  "No blitter in this bitstream.\r\n$"
msg_gave: .ascii  "The driver TIMED OUT on a fill and turned acceleration off (BG = DEAD).\r\n$"
msg_ok:   .ascii  "No timeout recorded: acceleration stayed on (if the accelerated driver ran).\r\n$"
