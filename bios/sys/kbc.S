# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# 8042 keyboard controller (hw/rtl/port/kbc8042.v; the board's virtual PS/2 devices answer through
# hw/rtl/port/ps2_device.v). All waits are bounded: by the 18.2 Hz tick count when
# interrupts are on, and by a loop count always.

# wait until the input buffer is empty (CF = timeout)
kbc_wait_in:
        push    ecx
        mov     ecx, 0x100000
1:      in      al, P_KBSTAT
        test    al, 2
        jz      2f
        dec     ecx
        jnz     1b
        pop     ecx
        stc
        ret
2:      pop     ecx
        clc
        ret

# AL -> command port / data port
kbc_cmd:
        push    ax
        call    kbc_wait_in
        pop     ax
        out     P_KBSTAT, al
        ret
kbc_data:
        push    ax
        call    kbc_wait_in
        pop     ax
        out     P_KBDATA, al
        ret

# AL <- data port; CF = nothing within ~0.5 s (ticks) / the loop limit
kbc_read:
        push    ecx
        push    edx
        push    ds
        push    0x40
        pop     ds
        mov     edx, ds:[B_TICKS]
        mov     ecx, 0x400000
1:      in      al, P_KBSTAT
        test    al, 1
        jnz     2f
        mov     eax, ds:[B_TICKS]
        sub     eax, edx
        cmp     eax, 10
        ja      3f
        dec     ecx
        jnz     1b
3:      pop     ds
        pop     edx
        pop     ecx
        stc
        ret
2:      in      al, P_KBDATA
        pop     ds
        pop     edx
        pop     ecx
        clc
        ret

# drop anything waiting in the output buffer
kbc_flush:
        push    cx
        mov     cx, 32
1:      in      al, P_KBSTAT
        test    al, 1
        jz      2f
        in      al, P_KBDATA
        loop    1b
2:      pop     cx
        ret

# AL = command byte
kbc_set_cmdbyte:
        push    ax
        mov     al, 0x60
        call    kbc_cmd
        pop     ax
        jmp     kbc_data

kbc_get_cmdbyte:
        mov     al, 0x20
        call    kbc_cmd
        jmp     kbc_read

# keyboard: send AL, expect FAh (one resend). CF = no ACK.
kbd_send:
        push    cx
        mov     ch, al
        mov     cl, 2
1:      mov     al, ch
        call    kbc_data
        call    kbc_read
        jc      2f
        cmp     al, 0xFA
        je      3f
        cmp     al, 0xFE
        jne     2f
        dec     cl
        jnz     1b
2:      pop     cx
        stc
        ret
3:      pop     cx
        clc
        ret

# mouse: send AL through D4h, expect FAh. CF = no ACK.
mouse_send:
        push    ax
        mov     al, 0xD4
        call    kbc_cmd
        pop     ax
        call    kbc_data
        call    kbc_read
        jc      1f
        cmp     al, 0xFA
        je      2f
1:      stc
        ret
2:      clc
        ret

# ---------------------------------------------------------------- POST
init_kbd:
        in      al, 0x21                # IRQ 1 masked while we poll (INT 09h would take the answers)
        or      al, 0x02
        out     0x21, al
        call    kbc_flush
        mov     al, 0xAD                # keyboard off while we set up
        call    kbc_cmd
        mov     al, 0xA7
        call    kbc_cmd
        call    kbc_flush
        mov     al, 0xAA                # controller self test -> 55h
        call    kbc_cmd
        call    kbc_read
        mov     al, 0xAB                # keyboard interface test -> 00h
        call    kbc_cmd
        call    kbc_read
        mov     al, 0x64                # command byte: system flag, translate, mouse off, no IRQs
        call    kbc_set_cmdbyte         # (polling here; INT 09h would take the answers)
        mov     al, 0xAE
        call    kbc_cmd
        mov     al, 0xFF                # keyboard reset -> FAh, AAh
        call    kbd_send
        jc      1f
        call    kbc_read
1:      mov     al, 0xF4                # enable scanning
        call    kbd_send
        # mouse present? reset -> FAh AAh 00h
        mov     al, 0xA8
        call    kbc_cmd
        mov     al, 0xFF
        call    mouse_send
        jc      2f
        call    kbc_read
        jc      2f
        cmp     al, 0xAA
        jne     2f
        call    kbc_read
        push    0x40
        pop     ds
        or      word ptr ds:[B_EQUIP], 0x0004     # pointing device
2:      mov     al, 0xA7                # mouse port off until INT 15h C2h enables it
        call    kbc_cmd
        call    kbc_flush
        mov     al, 0x65                # keyboard IRQ on
        call    kbc_set_cmdbyte
        in      al, 0x21
        and     al, 0xFD
        out     0x21, al
        ret

# Keyboard LEDs from 40:17h (called from INT 16h, outside INT 09h): ED + value
update_leds:
        push    ax
        push    ds
        push    0x40
        pop     ds
        mov     al, ds:[B_KBF0]
        shr     al, 4
        and     al, 7                   # scroll, num, caps -> LED bits 0, 1, 2
        mov     ah, ds:[B_LEDS]
        and     ah, 7
        cmp     al, ah
        je      9f
        and     byte ptr ds:[B_LEDS], 0xF8
        or      ds:[B_LEDS], al
        pushf
        cli
        mov     ah, al
        mov     al, 0xED
        push    ax                      # (kbc_read takes all of EAX)
        call    kbd_send
        pop     ax
        jc      8f
        mov     al, ah
        call    kbd_send
8:      popf
9:      pop     ds
        pop     ax
        ret
