# Speculative I/O test ROM (64 KB at 0xF0000): port writes on a wrong path must not reach the hardware.
# DAC entries are written in loops that end with a mispredicted backward branch (core 2 predicts it taken,
# so the loop body's OUT follows it into the pipeline once too often); one more OUT on the wrong path
# shifts the DAC's auto-incrementing index, and the read-back below no longer matches. Also a REP OUTSB
# (the fast path runs elements ahead of the REP end). PASS / FAIL on the console.
# Run: make -C sim/pc_soc verilator ROM=iospec_test
        .intel_syntax noprefix
        .code16
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        push    cs
        pop     ds
        xor     ax, ax
        mov     es, ax
        # 1: DAC entries 0-3 = (1,2,3) (4,5,6) (7,8,9) (10,11,12) - one byte per iteration
        mov     dx, 0x3C8
        xor     al, al
        out     dx, al
        inc     dx                      # 3C9h
        mov     al, 1
        mov     cx, 12
1:      out     dx, al
        inc     al
        nop                             # (padding: the previous iteration's branch retires first, so this
        nop                             #  one is predicted - and the exit is a misprediction)
        nop
        nop
        nop
        nop
        dec     cx
        jnz     1b
        # entry 4 = (40, 41, 42)
        mov     al, 40
        out     dx, al
        inc     al
        out     dx, al
        inc     al
        out     dx, al
        # 2: entries 5-6 by REP OUTSB from a table (6 bytes)
        mov     si, OFFSET tab
        mov     cx, 6
        rep outsb
        # entry 7 = (50, 51, 52)
        mov     al, 50
        out     dx, al
        inc     al
        out     dx, al
        inc     al
        out     dx, al
        # read entries 0-7 back (24 bytes) into 0000:0500 and compare: the first 6 bytes by REP INSB (its
        # element is the IN itself, right behind the REP end), the rest one by one
        mov     dx, 0x3C7
        xor     al, al
        out     dx, al
        add     dx, 2                   # 3C9h
        mov     di, 0x500
        mov     cx, 6
        rep insb
        mov     cx, 18
2:      in      al, dx
        stosb
        loop    2b
        mov     si, OFFSET expect
        mov     di, 0x500
        mov     cx, 24
        repe cmpsb
        mov     si, OFFSET pass
        je      3f
        mov     si, OFFSET fail
3:      mov     al, cs:[si]
        test    al, al
        jz      4f
        mov     dx, 0x8888
        out     dx, al
        inc     si
        jmp     3b
4:      mov     dx, 0x888C
        xor     al, al
        out     dx, al
5:      hlt
        jmp     5b
tab:    .byte   20, 21, 22, 23, 24, 25
expect: .byte   1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 40, 41, 42, 20, 21, 22, 23, 24, 25, 50, 51, 52
pass:   .asciz  "PASS\n"
fail:   .asciz  "FAIL\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
