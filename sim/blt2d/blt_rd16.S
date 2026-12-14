# blt_rd16.S: the driver's read of the blitter ID from 16-bit protected-mode code: ES = a 4 KB data segment based at
# E0FFF000h; "mov eax, es:[0]" (66 26 A1 00 00, the moffs form) and other forms. POST: D1 moffs, D2 [bx], D3 [si+0],
# D4 ax-moffs, each followed by EAX low byte first. Expected 00 05 42 2D (D4: 00 05 then 2D42 unchanged high = ?).
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, offset pm16               # 16-bit code segment, base F0000h
pm16:   mov     ax, 0x10
        mov     ss, ax
        mov     ds, ax
        mov     ax, 0x20
        mov     es, ax
        mov     al, 0xD1
        out     0x80, al
        xor     eax, eax
        mov     eax, es:[0]
        call    post32
        mov     al, 0xD2
        out     0x80, al
        xor     eax, eax
        xor     bx, bx
        mov     eax, es:[bx]
        call    post32
        mov     al, 0xD3
        out     0x80, al
        xor     eax, eax
        xor     si, si
        mov     eax, es:[si+0x20]               # (register 0 again: the 8 registers repeat every 20h)
        call    post32
        mov     al, 0xD4
        out     0x80, al
        xor     eax, eax
        mov     ax, es:[2]
        call    post32
        mov     al, 0xB0
        out     0x80, al
4:      hlt
        jmp     4b
post32: push    cx
        mov     cx, 4
1:      out     0x80, al
        ror     eax, 8
        loop    1b
        pop     cx
        ret
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code 32 flat
        .quad   0x00CF92000000FFFF              # 10 data 32 flat
        .word   0xFFFF, 0x0000                  # 18 code 16, base F0000h
        .byte   0x0F, 0x9A, 0x00, 0x00
        .word   0x0FFF, 0xF000                  # 20 data 16, base E0FFF000h, limit FFFh
        .byte   0xFF, 0x92, 0x00, 0xE0
gdtr:   .word   0x27
        .long   B + gdt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
