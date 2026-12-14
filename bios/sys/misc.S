# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Small interrupt handlers: unused IRQs, NMI, print screen, equipment, memory size, serial and
# printer stubs (the PC has no such ports), x87 error (IRQ 13), IRQ 9 redirection.

dummy_iret:
        iret

dummy_irq_master:                       # IRQ 3-7 nobody claimed
        push    ax
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret

dummy_irq_slave:                        # IRQ 10, 11, 15
        push    ax
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        pop     ax
        iret

int71:                                  # IRQ 9 -> INT 0Ah (the old IRQ 2)
        push    ax
        mov     al, 0x20
        out     0xA0, al
        pop     ax
        int     0x0A
        iret

int75:                                  # x87 error (IRQ 13) -> NMI handler, as on an AT
        push    ax
        xor     al, al
        out     0xF0, al
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        pop     ax
        int     0x02
        iret

int05:                                  # print screen: no printer (50:00h = FFh: error)
        push    ds
        push    0x50
        pop     ds
        mov     byte ptr ds:[0], 0xFF
        pop     ds
        iret

int11:
        push    ds
        push    0x40
        pop     ds
        mov     ax, ds:[B_EQUIP]
        pop     ds
        iret

int12:
        push    ds
        push    0x40
        pop     ds
        mov     ax, ds:[B_MEMKB]
        pop     ds
        iret

int14:                                  # serial: no ports - time-out
        mov     ah, 0x80
        iret

int17:                                  # printer: no ports - time-out, not selected
        mov     ah, 0x01
        iret
