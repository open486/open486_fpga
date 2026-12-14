# VGA test ROM (64 KB at physical 0xF0000). No VGA BIOS needed.
#
# The VGA (vga_core) resets into 320x200x256 chain-4 graphics with the A0000-AFFFF
# window mapped (like mode 13h), but with an all-zero attribute palette and DAC.
# This ROM:
#   1. programs the attribute controller (identity palette, 8-bit mode, video on)
#   2. loads the DAC with a 3-3-2 RGB palette (colour index = RRRGGGBB)
#   3. draws: 8 colour bars on top, an R/G gradient below, white border
#   4. reads pixels back through the bridge and checks them, plus the DAC read path
# Console: I/O 0x8888. Exit: I/O 0x888C (AL = code).

        .intel_syntax noprefix
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C

        .text
        .code16
        .globl _start
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax

        lea     si, msg_hello
        call    puts16

# ---- 1. attribute controller ------------------------------------------------
        mov     dx, 0x3DA
        in      al, dx                  # reset the index/data flip-flop
        mov     dx, 0x3C0
        xor     cl, cl
1:      mov     al, cl                  # index i (bit 5 clear while programming)
        out     dx, al
        out     dx, al                  # value i: identity palette
        inc     cl
        cmp     cl, 16
        jb      1b
        mov     al, 0x10                # mode control: graphics, 8-bit colour
        out     dx, al
        mov     al, 0x41
        out     dx, al
        mov     al, 0x20                # index with PAS set: video enabled
        out     dx, al

# ---- 2. DAC: index = RRRGGGBB -> 6-bit R,G,B ----------------------------------
        mov     dx, 0x3C8
        xor     al, al
        out     dx, al                  # start at entry 0
        mov     dx, 0x3C9
        xor     cx, cx                  # cl = index
2:      mov     al, cl                  # R = (i >> 5) * 9
        shr     al, 5
        mov     bl, 9
        mul     bl
        out     dx, al
        mov     al, cl                  # G = ((i >> 2) & 7) * 9
        shr     al, 2
        and     al, 7
        mul     bl
        out     dx, al
        mov     al, cl                  # B = (i & 3) * 21
        and     al, 3
        mov     bl, 21
        mul     bl
        out     dx, al
        inc     cx
        cmp     cx, 256
        jb      2b
        lea     si, msg_pal
        call    puts16

# ---- 3. draw ------------------------------------------------------------------
        mov     ax, 0xA000
        mov     es, ax
        xor     di, di
        xor     bp, bp                  # bp = y

row:    cmp     bp, 40
        jae     grad
        # colour bars: 8 x 40 pixels
        lea     si, bars
        mov     bx, 8
3:      lodsb
        mov     cx, 40
        rep stosb
        dec     bx
        jnz     3b
        jmp     row_done

grad:   # pixel = seg << 5 | g << 2 | b, g = (y - 40) / 20, b = (y >> 4) & 3
        mov     ax, bp
        sub     ax, 40
        mov     bl, 20
        div     bl                      # al = g (0..7)
        shl     al, 2
        mov     dh, al
        mov     ax, bp
        shr     ax, 4
        and     al, 3
        or      dh, al                  # dh = g << 2 | b
        xor     bl, bl                  # seg << 5
4:      mov     al, bl
        or      al, dh
        mov     cx, 40
        rep stosb
        add     bl, 0x20
        jnz     4b                      # 8 segments (wraps to 0 after 0xE0)

row_done:
        inc     bp
        cmp     bp, 200
        jb      row

        # white border
        mov     al, 0xFF
        xor     di, di
        mov     cx, 320
        rep stosb                       # top row
        mov     di, 199 * 320
        mov     cx, 320
        rep stosb                       # bottom row
        xor     di, di
        mov     cx, 200
5:      mov     es:[di], al             # left column
        mov     es:[di + 319], al       # right column
        add     di, 320
        loop    5b

        lea     si, msg_drawn
        call    puts16

# ---- 4. read back -------------------------------------------------------------
        cmp     byte ptr es:[0], 0xFF               # border corner
        jne     fail
        cmp     byte ptr es:[1 * 320 + 1], 0xE0     # first bar: red
        jne     fail
        cmp     byte ptr es:[20 * 320 + 100], 0x03  # third bar: blue
        jne     fail
        cmp     byte ptr es:[20 * 320 + 300], 0x00  # last bar: black
        jne     fail
        # gradient: y = 150 -> g = 5, b = (150 >> 4) & 3 = 1; x = 200 -> seg 5
        cmp     byte ptr es:[150 * 320 + 200], 0xB5
        jne     fail
        # 32-bit read of 4 pixels in the second bar (green 0x1C)
        mov     eax, es:[30 * 320 + 48]
        cmp     eax, 0x1C1C1C1C
        jne     fail
        lea     si, msg_readback
        call    puts16

        # DAC read path: entry 0xFF should be (63, 63, 63)
        mov     dx, 0x3C7
        mov     al, 0xFF
        out     dx, al
        mov     dx, 0x3C9
        in      al, dx
        cmp     al, 63
        jne     fail
        in      al, dx
        cmp     al, 63
        jne     fail
        in      al, dx
        cmp     al, 63
        jne     fail
        # entry 0xE0 (pure red) should be (63, 0, 0); 3C7 rewinds the read index
        mov     dx, 0x3C7
        mov     al, 0xE0
        out     dx, al
        mov     dx, 0x3C9
        in      al, dx
        cmp     al, 63
        jne     fail
        in      al, dx
        test    al, al
        jne     fail
        lea     si, msg_dac
        call    puts16

        lea     si, msg_pass
        call    puts16
        xor     al, al
        jmp     sim_exit

fail:
        lea     si, msg_fail
        call    puts16
        mov     al, 1

sim_exit:
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

# ---- helpers --------------------------------------------------------------------
puts16:                                 # DS:SI -> NUL-terminated string
        push    ax
        push    dx
        mov     dx, DBG_PORT
6:      lodsb
        test    al, al
        jz      7f
        out     dx, al
        jmp     6b
7:      pop     dx
        pop     ax
        ret

# ---- data ---------------------------------------------------------------------
bars:   .byte   0xE0, 0x1C, 0x03, 0xFC, 0x1F, 0xE3, 0xFF, 0x00   # R G B Y C M W K

msg_hello:    .asciz "\nVGA test\n"
msg_pal:      .asciz "palette + DAC loaded\n"
msg_drawn:    .asciz "test pattern drawn\n"
msg_readback: .asciz "framebuffer readback ok\n"
msg_dac:      .asciz "DAC readback ok\n"
msg_pass:     .asciz "PASS\n"
msg_fail:     .asciz "FAIL\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
