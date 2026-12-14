# SBTEST.COM: the Sound Blaster / AdLib detection most DOS games use, with every value
# printed (Wolf3D's sequence: timers reset, status, timer 1 at 0xFF started, a delay,
# status again; then the DSP reset at 0x226 and 0xAA from 0x22A).
#   as --32 -o sbtest.o sbtest.S && ld -m elf_i386 -Ttext 0x100 --oformat binary -o SBTEST.COM sbtest.o
        .intel_syntax noprefix
        .code16
        .text
        .globl _start
_start:
        lea     dx, m_title
        call    puts
        # ---- how many port reads fit in one timer tick (18.2 Hz): the I/O speed
        call    tick_sync
        xor     si, si
        mov     dx, 0x388
        mov     ax, 0x40
        mov     es, ax
        mov     bx, es:[0x6C]
1:      in      al, dx
        inc     si
        cmp     bx, es:[0x6C]
        je      1b
        lea     dx, m_rate
        call    puts
        mov     ax, si
        call    hex16
        call    crlf

        mov     dx, 0x388
        call    adlib
        mov     dx, 0x228
        call    adlib

        # ---- DSP reset at 0x226
        lea     dx, m_dsp
        call    puts
        mov     dx, 0x226
        mov     al, 1
        out     dx, al
        mov     cx, 100
2:      in      al, dx
        loop    2b
        xor     al, al
        out     dx, al
        mov     cx, 1000
        mov     dx, 0x22E
3:      in      al, dx
        test    al, 0x80
        jnz     4f
        loop    3b
4:      push    ax
        lea     dx, m_avail
        call    puts
        pop     ax
        call    hex8
        lea     dx, m_data
        call    puts
        mov     dx, 0x22A
        in      al, dx
        call    hex8
        call    crlf
        # version (E1)
        mov     al, 0xE1
        call    dspw
        call    dspr
        push    ax
        lea     dx, m_ver
        call    puts
        pop     ax
        call    hex8
        mov     al, '.'
        call    putc
        call    dspr
        call    hex8
        call    crlf
        # BLASTER
        lea     dx, m_env
        call    puts
        mov     es, cs:[0x2C]
        xor     di, di
5:      cmp     byte ptr es:[di], 0
        je      8f
        cmp     word ptr es:[di], 'B' | ('L' << 8)
        jne     6f
        cmp     word ptr es:[di+2], 'A' | ('S' << 8)
        jne     6f
7:      mov     al, es:[di]
        test    al, al
        jz      8f
        call    putc
        inc     di
        jmp     7b
6:      cmp     byte ptr es:[di], 0      # next string
        je      61f
        inc     di
        jmp     6b
61:     inc     di
        jmp     5b
8:      call    crlf
        mov     ax, 0x4C00
        int     0x21

# DX = index port: Wolf3D's AdLib test, with the status read at several delays
adlib:
        push    dx
        lea     dx, m_adlib
        call    puts
        pop     dx
        mov     ax, dx
        call    hex16
        mov     ah, 4
        mov     al, 0x60
        call    alout
        mov     ah, 4
        mov     al, 0x80
        call    alout
        in      al, dx
        push    dx
        push    ax
        lea     dx, m_s1
        call    puts
        pop     ax
        call    hex8
        pop     dx
        mov     ah, 2
        mov     al, 0xFF
        call    alout
        mov     ah, 4
        mov     al, 0x21
        call    alout
        # status now, then after 1 tick (~55 ms) of reading it
        in      al, dx
        push    dx
        push    ax
        lea     dx, m_s2a
        call    puts
        pop     ax
        call    hex8
        pop     dx
        push    dx
        call    tick_sync
        pop     dx
        in      al, dx
        push    dx
        push    ax
        lea     dx, m_s2
        call    puts
        pop     ax
        call    hex8
        call    crlf
        pop     dx
        mov     ah, 4
        mov     al, 0x60
        call    alout
        mov     ah, 4
        mov     al, 0x80
        call    alout
        ret

alout:                                  # register AH = AL at DX / DX+1, Wolf3D's delays
        push    cx
        pushf
        cli
        xchg    al, ah
        out     dx, al
        mov     cx, 6
1:      in      al, dx
        loop    1b
        inc     dx
        xchg    al, ah
        out     dx, al
        dec     dx
        popf
        mov     cx, 35
2:      in      al, dx
        loop    2b
        pop     cx
        ret

tick_sync:                              # wait for the next BIOS tick
        push    es
        push    ax
        mov     ax, 0x40
        mov     es, ax
        mov     ax, es:[0x6C]
1:      cmp     ax, es:[0x6C]
        je      1b
        pop     ax
        pop     es
        ret

dspw:   push    dx
        push    cx
        push    ax
        mov     dx, 0x22C
        mov     cx, 0xFFFF
1:      in      al, dx
        test    al, 0x80
        jz      2f
        loop    1b
2:      pop     ax
        pop     cx
        out     dx, al
        pop     dx
        ret
dspr:   push    dx
        push    cx
        mov     dx, 0x22E
        mov     cx, 0xFFFF
1:      in      al, dx
        test    al, 0x80
        jnz     2f
        loop    1b
2:      mov     dx, 0x22A
        in      al, dx
        pop     cx
        pop     dx
        ret

puts:   mov     ah, 9
        int     0x21
        ret
putc:   push    dx
        push    ax
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     ax
        pop     dx
        ret
crlf:   push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret
hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        shr     al, 4
        call    hex4
        pop     ax
hex4:   push    ax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      call    putc
        pop     ax
        ret

m_title: .ascii "SBTEST: AdLib / Sound Blaster detection\r\n$"
m_rate:  .ascii "reads of 0x388 per tick: $"
m_adlib: .ascii "AdLib at $"
m_s1:    .ascii ": after reset $"
m_s2a:   .ascii ", timer 1 started $"
m_s2:    .ascii ", after 55 ms $"
m_dsp:   .ascii "DSP reset 0x226: $"
m_avail: .ascii "22E=$"
m_data:  .ascii " 22A=$"
m_ver:   .ascii "DSP version $"
m_env:   .ascii "$"
