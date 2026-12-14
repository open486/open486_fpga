# BLTTEST.COM: the 2D blitter (blt2d.v) from plain DOS, the way the Windows driver uses it - for checking the
# hardware without Windows in the way. Sets 640x480x16 through the ASVGA registers, runs solid fills (32-bit OUTs
# to 2A0h-2B4h, then polls STATUS until not busy, at most 4M polls), waits for a key, restores text mode and prints
# per fill: the polls it took (or TIMEOUT) and the last status read.
# Expected picture: blue screen, a red bar across the top, a green square, a white square, a grey rectangle at
# odd coordinates.
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: cld
        # 640x480x16, linear framebuffer
        mov     bx, 4                   # ENABLE = 0
        xor     ax, ax
        call    asvga
        mov     bx, 1
        mov     ax, 640
        call    asvga
        mov     bx, 2
        mov     ax, 480
        call    asvga
        mov     bx, 3
        mov     ax, 16
        call    asvga
        mov     bx, 4
        mov     ax, 0x41                # enabled, LFB
        call    asvga
        mov     si, offset fills
        mov     di, offset results
1:      cmp     word ptr [si], 0xFFFF
        je      3f
        call    fill
        add     si, 14
        add     di, 8
        jmp     1b
3:      xor     ah, ah                  # wait for a key
        int     0x16
        mov     bx, 4                   # ASVGA off, text mode
        xor     ax, ax
        call    asvga
        mov     ax, 3
        int     0x10
        # report
        mov     dx, offset msg_hdr
        mov     ah, 9
        int     0x21
        mov     si, offset results
        mov     cx, [nfills]
4:      push    cx
        mov     eax, [si]
        cmp     eax, -1
        jne     5f
        mov     dx, offset msg_to
        mov     ah, 9
        int     0x21
        jmp     6f
5:      call    hex32
6:      mov     dl, ' '
        mov     ah, 2
        int     0x21
        mov     eax, [si+4]
        call    hex32
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        add     si, 8
        pop     cx
        loop    4b
        mov     ax, 0x4C00
        int     0x21

# fill: [si] x, [si+2] y, [si+4] w, [si+6] h, [si+8] colour (5-6-5). Result: [di] polls (or -1), [di+4] last status
fill:   inc     word ptr [nfills]
        movzx   eax, word ptr [si+2]    # DST = y * 1280 + x * 2
        imul    eax, eax, 1280
        movzx   ebx, word ptr [si]
        shl     ebx, 1
        add     eax, ebx
        mov     dx, 0x2A4
        out     dx, eax
        mov     eax, 1280               # PITCH
        mov     dx, 0x2AC
        out     dx, eax
        mov     ax, [si+6]              # SIZE = h:w
        shl     eax, 16
        mov     ax, [si+4]
        mov     dx, 0x2B0
        out     dx, eax
        movzx   eax, word ptr [si+8]    # COLOR
        mov     dx, 0x2B4
        out     dx, eax
        mov     eax, 5                  # CMD: fill, 16 bpp
        mov     dx, 0x2A0
        out     dx, eax
        xor     ecx, ecx
1:      in      eax, dx
        inc     ecx
        test    al, 1
        jz      2f
        cmp     ecx, 0x00400000
        jb      1b
        mov     ecx, -1
2:      mov     [di], ecx
        mov     [di+4], eax
        ret

# asvga: register BX <- AX
asvga:  push    ax
        mov     dx, 0x1CE
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, 0x1CF
        out     dx, ax
        ret

hex32:  mov     cx, 8
1:      rol     eax, 4
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dl, al
        mov     ah, 2
        int     0x21
        pop     eax
        loop    1b
        ret

        .p2align 1
nfills: .word   0
#               x    y    w    h    colour
fills:  .word   0,   0,   640, 480, 0x001F, 0, 0    # blue screen
        .word   0,   0,   640, 40,  0xF800, 0, 0    # red bar
        .word   100, 100, 200, 200, 0x07E0, 0, 0    # green square
        .word   340, 100, 200, 200, 0xFFFF, 0, 0    # white square
        .word   101, 333, 437, 77,  0x8410, 0, 0    # grey, odd coordinates
        .word   0xFFFF
msg_hdr: .ascii "BLTTEST: per fill (blue, red, green, white, grey): polls until done, last status\r\n$"
msg_to:  .ascii "TIMEOUT!$"
msg_nl:  .ascii "\r\n$"
results: .fill  64, 1, 0
