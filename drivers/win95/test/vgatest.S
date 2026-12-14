# VGATEST.COM: a DOS program for testing the screen hand-over between Windows and DOS
# (ARTYVDD.VXD). Sets VGA mode 13h, draws 16 horizontal bands of the default palette's
# first colours plus a white frame, waits about ten seconds (BIOS tick count) or a key,
# then returns to text mode 3 and exits. Writes "VGATEST: start/end" to port 0xE9 (QEMU
# -debugcon), so test scripts can follow it.
#   VGATEST [n]   n = seconds to show the picture (1-9, default 10 s)

        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start:
        mov     bx, 182                 # ticks (18.2 per second)
        mov     si, 0x81                # command tail: first digit, if any
1:      lodsb
        cmp     al, 13
        je      2f
        cmp     al, '1'
        jb      1b
        cmp     al, '9'
        ja      1b
        sub     al, '0'
        mov     ah, 18
        mul     ah
        mov     bx, ax
2:      mov     si, offset msg_start
        call    e9
        mov     ax, 0x0013              # mode 13h
        int     0x10
        mov     ax, 0xA000
        mov     es, ax
        xor     di, di
        xor     dx, dx                  # row
3:      mov     ax, dx                  # colour = 32 + row / 12.5 (16 bands of the
        shl     ax, 4                   # default palette's bright colours)
        mov     cx, 200
        push    dx
        xor     dx, dx
        div     cx
        pop     dx
        add     al, 32
        mov     cx, 320
        cmp     dx, 0                   # white frame: first/last row and column
        je      4f
        cmp     dx, 199
        je      4f
        mov     byte ptr es:[di], 15
        inc     di
        sub     cx, 2
        rep     stosb
        mov     byte ptr es:[di], 15
        inc     di
        jmp     5f
4:      mov     al, 15
        rep     stosb
5:      inc     dx
        cmp     dx, 200
        jb      3b

        xor     ax, ax                  # wait BX ticks or a key
        mov     es, ax
        mov     cx, es:[0x046C]
6:      mov     ah, 1
        int     0x16
        jnz     7f
        mov     ax, es:[0x046C]
        sub     ax, cx
        cmp     ax, bx
        jb      6b
        jmp     8f
7:      xor     ah, ah
        int     0x16
8:      mov     ax, 0x0003
        int     0x10
        mov     si, offset msg_end
        call    e9
        mov     dx, offset msg
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C00
        int     0x21

e9:     lodsb                           # the NUL-terminated string at SI to port 0xE9
        test    al, al
        jz      1f
        out     0xE9, al
        jmp     e9
1:      ret

msg_start: .asciz "VGATEST: start\n"
msg_end:   .asciz "VGATEST: end\n"

msg:    .ascii  "VGATEST done.\r\n$"
