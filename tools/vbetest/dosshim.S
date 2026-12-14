# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# dosshim: VBETEST.COM without DOS, for QEMU (tools/vbetest/Makefile, make qemu). Loaded at 1000:0000 by
# bios/vga/test/boot.S: this 256-byte block is the PSP (an empty command tail at 80h), the COM follows at
# 1000:0100. INT 21h AH=09h / 40h print to port E9h, AH=4Ch halts; anything else returns unchanged.
        .intel_syntax noprefix
        .code16
        .text
        .globl _start
_start: cli
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0xFFFE
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     word ptr [0x84], offset i21
        mov     [0x86], cs
        pop     ds
        sti
        .byte   0xEA
        .word   0x0100, 0x1000
i21:    push    si
        push    dx
        push    cx
        push    ax
        mov     si, dx
        mov     dx, 0xE9
        cmp     ah, 0x09
        je      1f
        cmp     ah, 0x40
        je      3f
        cmp     ah, 0x4C
        je      5f
        jmp     9f
1:      lodsb
        cmp     al, '$'
        je      9f
        out     dx, al
        jmp     1b
3:      jcxz    9f
        lodsb
        out     dx, al
        dec     cx
        jmp     3b
5:      cli
        hlt
        jmp     5b
9:      pop     ax
        pop     cx
        pop     dx
        pop     si
        iret
        .org    0x80
        .byte   0, 13
        .org    0x100
