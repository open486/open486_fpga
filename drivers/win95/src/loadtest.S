# Load test: the smallest DLL that Windows can load as a display driver. DriverInit
# writes "ARTY: loaded" to the QEMU debug port 0xE9 and returns success.
        .intel_syntax noprefix
        .code16
        .include "ne.inc"

        .text
        .globl DriverInit
DriverInit:
        push    si
        lea     si, msg
1:      lodsb
        test    al, al
        jz      2f
        out     0xE9, al
        jmp     1b
2:      pop     si
        mov     ax, 1
        retf

EXP_Enable_5:
        xor     ax, ax
        retf    0x16

        .data
msg:    .asciz  "ARTY: loaded\n"
