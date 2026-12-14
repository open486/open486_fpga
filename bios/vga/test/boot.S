# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# QEMU wrapper for vgadump: boot sector of a raw disk image; the payload follows from LBA 1.
# Loads NSECT sectors to 1000:0000 with INT 13h AH=42h and starts it with BL = 2.

        .intel_syntax noprefix
        .code16
        .text
        .globl _start
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        mov     si, 0x7C00 + (dap - _start)
        mov     ah, 0x42
        int     0x13
        jc      fail
        mov     bl, 2
        .byte   0xEA
        .word   0x0000, 0x1000
fail:   mov     dx, 0xE9
        mov     al, '!'
        out     dx, al
        cli
        hlt
dap:    .byte   16, 0
        .word   NSECT, 0x0000, 0x1000
        .long   1, 0
        .org    510
        .byte   0x55, 0xAA
