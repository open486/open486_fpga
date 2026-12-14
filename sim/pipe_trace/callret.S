# pipeline timing probe (core 2, +c2cyc): a chain of taken short jumps between ALU instructions
        .intel_syntax noprefix
        .code16
        .text
_start: cli
        xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     cx, 4
0:      cmp     cx, 1
        jne     6f
        mov     dx, 0x80
        mov     al, 1
        out     dx, al
6:      call    7f
        jmp     8f
7:      ret
8:      call    17f
        jmp     18f
17:     ret
18:     add     bx, 1
        loop    0b
        mov     dx, 0x80
        mov     al, 2
        out     dx, al
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
5:      hlt
        jmp     5b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
