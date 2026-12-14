# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Simulation wrapper for vgadump (64 KB system ROM at 0xF0000, no system BIOS):
# PIC initialised and masked, every vector -> IRET, a minimal BDA, the VGA BIOS's POST
# entry (C000:0003) called, then the payload copied to 1000:0000 and started (BL = 1).

        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
_start:
        cli
        cld
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        # PIC: vectors 08h / 70h, everything masked
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x70
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFF
        out     0x21, al
        out     0xA1, al
        # IVT: all vectors -> F000:iret_stub
        xor     di, di
        mov     cx, 256
1:      mov     ax, offset iret_stub
        stosw
        mov     ax, 0xF000
        stosw
        loop    1b
        # BDA 40:00-40:FF = 0, then the fields a VGA BIOS expects from the system BIOS
        xor     ax, ax
        mov     cx, 128
        rep stosw
        mov     word ptr ds:[0x410], 0x0020     # equipment: 80x25 colour
        mov     word ptr ds:[0x413], 639        # base memory (KB): EBDA at 9FC0h
        mov     word ptr ds:[0x40E], 0x9FC0
        # the VGA BIOS's POST entry
        mov     ax, 0xC000
        mov     es, ax
        cmp     word ptr es:[0], 0xAA55
        jne     2f
        .byte   0x9A                    # call far C000:0003
        .word   0x0003, 0xC000
2:      cli
        cld
        # payload -> 1000:0000
        mov     ax, cs
        mov     ds, ax
        mov     ax, 0x1000
        mov     es, ax
        mov     si, offset payload
        xor     di, di
        mov     cx, offset (payload_end - payload + 1) / 2
        rep movsw
        mov     bl, 1
        .byte   0xEA                    # jmp far 1000:0000
        .word   0x0000, 0x1000

iret_stub:
        iret

payload:
        .ifdef VBEDUMP
        .incbin "vbedump.bin"
        .else
        .incbin "vgadump.bin"
        .endif
payload_end:

        .org    0xFFF0
        .byte   0xEA                    # reset vector: jmp far F000:_start
        .word   _start, 0xF000
        .org    0x10000
