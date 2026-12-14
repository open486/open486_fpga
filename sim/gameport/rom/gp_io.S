# Whole-SoC check of the game port's I/O path (sim/pc_soc): port 201h / 205h reach gameport.v (no USB device
# in the simulation: 201h after a write reads FFh - nothing connected -, 205h reads the diagnostics: types 0).
# POST codes: 1 = before, then the bytes read from 201h (before / after a write) and 205h, then EE.
        .intel_syntax noprefix
        .code16
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     al, 1
        out     0x80, al
        mov     dx, 0x201
        in      al, dx                  # one-shots idle: axis bits 0 -> F0
        out     0x80, al
        out     dx, al                  # fire
        in      al, dx                  # no stick connected: bits stay 1 -> FF
        out     0x80, al
        mov     dx, 0x205
        in      al, dx                  # diagnostics: 0 (no USB devices) - not FF
        out     0x80, al
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, 0x888C
        out     dx, al
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
