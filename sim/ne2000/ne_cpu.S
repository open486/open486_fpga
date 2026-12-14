# NE2000 through the CPU (64 KB test ROM; tb_pc_soc loops the MII back): reset, PROM
# read (byte mode), init (word mode), a frame sent with REP OUTSW and received with REP
# INSW, its header and data checked. Prints PASS / FAIL on the debug console.
        .intel_syntax noprefix
        .code16
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .set NIC, 0x300
        .set FLEN, 98                   # frame length (even)
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        lea     si, msg_start
        call    puts_cs

        # ---- reset
        mov     dx, NIC + 0x1F
        in      al, dx
        out     dx, al
        mov     cx, 1000
1:      mov     dx, NIC + 7
        in      al, dx
        test    al, 0x80
        jnz     2f
        loop    1b
        jmp     fail
2:
        # ---- PROM: byte mode, 32 bytes from 0
        mov     si, offset init_prom
        call    outs_tab
        mov     di, 0x1000
        mov     cx, 32
        mov     dx, NIC + 0x10
3:      in      al, dx
        stosb
        loop    3b
        mov     si, 0x1000              # bytes 0, 2, .. 10 = the MAC (each doubled)
        mov     di, offset mac
        mov     cx, 6
4:      mov     al, [si]
        cmp     al, cs:[di]
        jne     fail
        cmp     al, [si + 1]
        jne     fail
        add     si, 2
        inc     di
        loop    4b
        cmp     byte ptr [0x1000 + 28], 0x57
        jne     fail

        # ---- init (word mode, receive ring 0x46-0x80, our MAC, CURR 0x47)
        mov     si, offset init_tab
        call    outs_tab

        # ---- frame in RAM at 0x2000: to us, from 10..15, type 0800, payload pattern
        mov     di, 0x2000
        mov     si, offset mac
        mov     cx, 6
5:      mov     al, cs:[si]
        stosb
        inc     si
        loop    5b
        mov     al, 0x10
        mov     cx, 6
6:      stosb
        inc     al
        loop    6b
        mov     ax, 0x0008
        stosw
        mov     cx, FLEN - 14
        mov     al, 0x5A
7:      stosb
        add     al, 7
        loop    7b

        # ---- remote write 0x4000, FLEN bytes, REP OUTSW
        mov     si, offset rw_tab
        call    outs_tab
        mov     si, 0x2000
        mov     cx, FLEN / 2
        mov     dx, NIC + 0x10
        rep outsw
        mov     dx, NIC + 7
8:      in      al, dx
        test    al, 0x40
        jz      8b
        mov     al, 0x40
        out     dx, al
        # ---- transmit
        mov     si, offset tx_tab
        call    outs_tab
        mov     dx, NIC + 7
        mov     cx, 60000
9:      in      al, dx
        test    al, 0x01                # PRX (the loopback brings it back)
        jnz     10f
        loop    9b
        lea     si, msg_norx
        call    puts_cs
        jmp     fail
10:     mov     al, 0xFF
        out     dx, al
        # ---- read header + frame from page 0x47: REP INSW to 0x3000
        mov     si, offset rr_tab
        call    outs_tab
        mov     di, 0x3000
        mov     cx, (FLEN + 4) / 2
        mov     dx, NIC + 0x10
        rep insw
        cmp     byte ptr [0x3000], 0x01         # status PRX
        jne     fail
        cmp     word ptr [0x3002], FLEN + 4     # length incl. CRC
        jne     fail
        mov     si, 0x2000
        mov     di, 0x3004
        mov     cx, FLEN
        repe cmpsb
        jne     fail
        lea     si, msg_pass
        call    puts_cs
        xor     al, al
        jmp     exit
fail:   lea     si, msg_fail
        call    puts_cs
        mov     al, 1
exit:   mov     dx, SIM_PORT
        out     dx, al
        hlt
        jmp     exit

# CS:SI -> table of (port offset, value) byte pairs, 0xFF ends
outs_tab:
        mov     dl, cs:[si]
        cmp     dl, 0xFF
        je      2f
        mov     dh, 0x03
        mov     al, cs:[si + 1]
        out     dx, al
        add     si, 2
        jmp     outs_tab
2:      ret

putc:   push    dx
        mov     dx, DBG_PORT
        out     dx, al
        pop     dx
        ret
puts_cs:
        push    ax
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        call    putc
        jmp     1b
2:      pop     ax
        ret

mac:    .byte   0x02, 0x41, 0x52, 0x54, 0x59, 0x01
init_prom:
        .byte   0x00,0x21, 0x0E,0x48, 0x0A,0x00, 0x0B,0x00, 0x0F,0x00, 0x07,0xFF
        .byte   0x0C,0x20, 0x0D,0x02, 0x0A,32, 0x0B,0x00, 0x08,0x00, 0x09,0x00, 0x00,0x0A, 0xFF
init_tab:
        .byte   0x00,0x21, 0x0E,0x49, 0x0A,0x00, 0x0B,0x00, 0x0C,0x04, 0x0D,0x00, 0x04,0x40
        .byte   0x01,0x46, 0x03,0x46, 0x02,0x80, 0x07,0xFF, 0x0F,0x00
        .byte   0x00,0x61, 0x01,0x02, 0x02,0x41, 0x03,0x52, 0x04,0x54, 0x05,0x59, 0x06,0x01, 0x07,0x47
        .byte   0x00,0x22, 0xFF
rw_tab: .byte   0x07,0x40, 0x0A,FLEN, 0x0B,0x00, 0x08,0x00, 0x09,0x40, 0x00,0x12, 0xFF
tx_tab: .byte   0x04,0x40, 0x05,FLEN, 0x06,0x00, 0x00,0x26, 0xFF
rr_tab: .byte   0x0A,FLEN + 4, 0x0B,0x00, 0x08,0x00, 0x09,0x47, 0x00,0x0A, 0xFF
msg_start: .asciz "NE2000 CPU test\n"
msg_norx:  .asciz "no frame received\n"
msg_pass:  .asciz "PASS\n"
msg_fail:  .asciz "FAIL\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
