# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
# test_sdcard.sh: a stand-in boot sector for partition 1. Checks what the MBR code hands over (DL = 80h,
# DS:SI = the active entry, at 0:7C00h) and reports on QEMU's debug console (port E9h), then exits QEMU.
        .code16
        .intel_syntax noprefix
        .text
        .globl  _start
_start:
        mov     al, 'D'
        cmp     dl, 0x80
        jne     bad
        mov     al, 'S'
        cmp     byte ptr [si], 0x80             # the active entry
        jne     bad
        cmp     dword ptr [si + 8], 2048        # partition 1's start
        jne     bad
        mov     si, offset ok - _start + 0x7C00
1:      lodsb
        test    al, al
        jz      done
        out     0xE9, al
        jmp     1b
bad:    mov     ah, al
        mov     al, '!'
        out     0xE9, al
        mov     al, ah
        out     0xE9, al
done:   mov     al, 0
        out     0xF4, al                        # isa-debug-exit
        hlt
ok:     .asciz  "VBR OK"
