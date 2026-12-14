# PIT latch test ROM (64 KB at 0xF0000): programs counter 0 as Windows does (mode 2,
# LSB then MSB, count 0x4000), then 12 times: latch (OUT 43h, 00h), read LSB and MSB,
# print the count; then the same with the read-back command (OUT 43h, D2h). The counts
# must go down between reads.
        .intel_syntax noprefix
        .code16
        .text
_start:
        cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax
        mov     al, 0x34                # counter 0, LSB then MSB, mode 2
        out     0x43, al
        mov     al, 0x00
        out     0x40, al
        mov     al, 0x40
        out     0x40, al
        mov     bl, 0x00                # latch command
        call    series
        mov     bl, 0xD2                # read-back: latch counter 0
        call    series
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      hlt
        jmp     1b

series:
        mov     cx, 12
2:      mov     al, bl
        out     0x43, al
        in      al, 0x40
        mov     ah, al
        in      al, 0x40
        xchg    al, ah                  # ax = MSB:LSB
        call    hex16
        mov     al, ' '
        call    putc
        push    cx
        mov     cx, 200                 # let some time pass
3:      loop    3b
        pop     cx
        loop    2b
        mov     al, 10
        call    putc
        ret

hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        shr     al, 4
        call    hexd
        pop     ax
hexd:   and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
putc:   push    dx
        mov     dx, 0x8888
        out     dx, al
        pop     dx
        ret

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
