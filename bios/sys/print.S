# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# POST output: every character goes to the console port (0x8888: board UART, simulation)
# and, once a VGA BIOS is up, to the screen through INT 10h AH=0Eh.

# AL = character
putc:
        push    dx
        push    ax
        mov     dx, P_DEBUG
        out     dx, al
        push    ds
        EBDA_SEG ds
        cmp     byte ptr ds:[E_VIDEO], 1
        pop     ds
        jne     1f
        push    bx
        push    bp                      # (some VGA BIOSes clobber BP in 0Eh)
        mov     ah, 0x0E
        mov     bx, 0x0007
        int     0x10
        pop     bp
        pop     bx
1:      pop     ax
        pop     dx
        ret

# CS:SI = zero-terminated string ('\n' is sent as CR LF)
puts:
        push    ax
        push    si
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        cmp     al, 10
        jne     3f
        mov     al, 13
        call    putc
        mov     al, 10
3:      call    putc
        jmp     1b
2:      pop     si
        pop     ax
        ret

# EAX = unsigned number, decimal
putdec:
        pushad
        mov     ebx, 10
        xor     cx, cx
1:      xor     edx, edx
        div     ebx
        push    dx
        inc     cx
        test    eax, eax
        jnz     1b
2:      pop     ax
        add     al, '0'
        call    putc
        loop    2b
        popad
        ret

# AL = byte, hex
puthex8:
        push    ax
        shr     al, 4
        call    1f
        pop     ax
        push    ax
        call    1f
        pop     ax
        ret
1:      and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      jmp     putc

puthex16:
        xchg    al, ah
        call    puthex8
        xchg    al, ah
        jmp     puthex8

# CMOS register AL -> AL (NMI stays disabled while we touch the index)
cmos_read:
        or      al, 0x80
        out     P_CMOSIDX, al
        in      al, P_CMOSDAT
        ret
# CMOS register AL := AH
cmos_write:
        or      al, 0x80
        out     P_CMOSIDX, al
        mov     al, ah
        out     P_CMOSDAT, al
        ret

        .if LOG
# LOG=1 builds: "<vector> AX BX CX DX" for INT 13h / 15h / 1Ah calls on the console port.
# AL = vector; the INT frame is at BP.
log_call:
        pushad
        push    ds
        EBDA_SEG ds
        mov     byte ptr ds:[E_VIDEO], 0x81             # (console only while logging)
        pop     ds
        call    puthex8
        mov     si, F_AX
        call    log_w
        mov     si, F_BX
        call    log_w
        mov     si, F_CX
        call    log_w
        mov     si, F_DX
        call    log_w
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        push    ds
        EBDA_SEG ds
        and     byte ptr ds:[E_VIDEO], 0x01
        pop     ds
        popad
        ret
log_w:  mov     al, ' '
        call    putc
        mov     ax, [bp + si]
        jmp     puthex16
        .endif

# debug console only (port 0x8888, never the screen): AL = character / AL = byte in hex + ' ' / AX = word in hex + ' '
dputc:
        push    dx
        mov     dx, P_DEBUG
        out     dx, al
        pop     dx
        ret
dhex16:
        push    ax
        mov     al, ah
        call    dhex4p
        pop     ax
        push    ax
        call    dhex4p
        mov     al, ' '
        call    dputc
        pop     ax
        ret
dhex8:
        push    ax
        call    dhex4p
        mov     al, ' '
        call    dputc
        pop     ax
        ret
dhex4p:                                 # AL as two hex digits
        push    ax
        shr     al, 4
        call    dhexd
        pop     ax
dhexd:  push    ax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      call    dputc
        pop     ax
        ret
