# SVGA (ASVGA / linear framebuffer) test ROM (64 KB at physical 0xF0000). No BIOS needed.
#
# Mode from the assembler (defaults 640x480x16):
#   make frame ROM=svga_test ASFLAGS="--defsym XRES=1024 --defsym YRES=768 --defsym BPP=8 --defsym DAC8=1"
#
#   1. ASVGA registers through the real ports (index 0x1CE, data 0x1CF: the odd data port
#      makes the CPU split each word access in two): ID, write/read-back, VRAM size.
#   2. 8 bpp: load the palette through the VGA DAC (0x3C8 / 0x3C9), 6-bit or 8-bit values.
#   3. The mode with the linear framebuffer (ENABLE = 0x41, + 0x20 for an 8-bit DAC).
#   4. 32-bit protected mode, draw at 0xE0000000:
#        top half: 8 colour bars (R G B Y C M W K)
#        bottom half: R rises left to right, G rises downwards, B falls left to right
#        white 1-pixel border
#      16 bpp: RGB565. 8 bpp: palette 0-7 = the bars, 16-255 = a 15 x 16 colour grid.
#   5. read a few pixels back.
# Console: I/O 0x8888. Exit: I/O 0x888C (AL = code). The testbench then captures a frame.

        .intel_syntax noprefix
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .set ROM_BASE, 0xF0000
        .set FB,       0xE0000000
        .set IDX,      0x01CE
        .set DAT,      0x01CF

        .ifndef XRES
        .set XRES, 640
        .endif
        .ifndef YRES
        .set YRES, 480
        .endif
        .ifndef BPP
        .set BPP, 16
        .endif
        .ifndef DAC8
        .set DAC8, 0
        .endif
        .set BYTES, BPP / 8
        .set PITCH, XRES * BYTES
        .set HALF, YRES / 2
        .set BARW, XRES / 8
        .if DAC8
        .set DACSHIFT, 0
        .else
        .set DACSHIFT, 2
        .endif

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

# ---- 1. registers ---------------------------------------------------------------
        xor     bx, bx                  # ID
        call    rd_reg
        cmp     ax, 0xB0C5
        jne     fail
        mov     bx, 1                   # XRES: write 0x1234, read back
        mov     ax, 0x1234
        call    wr_reg
        call    rd_reg
        cmp     ax, 0x1234
        jne     fail
        mov     bx, 10                  # VIDEO_MEMORY_64K
        call    rd_reg
        test    ax, ax
        jz      fail
        lea     si, msg_regs
        call    puts16

# ---- 2. palette (8 bpp) -----------------------------------------------------------
        .if BPP == 8
        mov     dx, 0x3C8
        xor     al, al
        out     dx, al
        inc     dx                      # 0x3C9
        xor     si, si                  # bars: entries 0-7
1:      mov     al, [bar_rgb + si]
        shr     al, DACSHIFT
        out     dx, al
        inc     si
        cmp     si, 24
        jb      1b
        mov     cx, 8 * 3               # entries 8-15: black
        xor     al, al
2:      out     dx, al
        loop    2b
        xor     bx, bx                  # entries 16-255: bl = xs * 16 + ys
3:      mov     al, bl                  # R = xs * 17
        shr     al, 4
        mov     ah, 17
        mul     ah
        mov     cl, al
        shr     al, DACSHIFT
        out     dx, al
        mov     al, bl                  # G = ys * 17
        and     al, 15
        mov     ah, 17
        mul     ah
        shr     al, DACSHIFT
        out     dx, al
        mov     al, 255                 # B = 255 - R
        sub     al, cl
        shr     al, DACSHIFT
        out     dx, al
        inc     bx
        cmp     bx, 240
        jb      3b
        lea     si, msg_pal
        call    puts16
        .endif

# ---- 3. mode --------------------------------------------------------------------
        mov     bx, 4                   # ENABLE = 0 while programming
        xor     ax, ax
        call    wr_reg
        mov     bx, 1
        mov     ax, XRES
        call    wr_reg
        mov     bx, 2
        mov     ax, YRES
        call    wr_reg
        mov     bx, 3
        mov     ax, BPP
        call    wr_reg
        mov     bx, 6
        mov     ax, XRES
        call    wr_reg
        mov     bx, 4
        mov     ax, 0x41 + 0x20 * DAC8  # enabled + LFB (+ 8-bit DAC)
        call    wr_reg
        lea     si, msg_mode
        call    puts16

# ---- 4. protected mode, draw -------------------------------------------------------
        lgdt    cs:gdt_ptr
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   ROM_BASE + pm32
        .word   0x08

fail:
        lea     si, msg_fail
        call    puts16
        mov     al, 1
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

# bx = index, ax = value
wr_reg:
        push    dx
        push    ax
        mov     dx, IDX
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, DAT
        out     dx, ax
        pop     dx
        ret
# bx = index -> ax
rd_reg:
        push    dx
        mov     dx, IDX
        mov     ax, bx
        out     dx, ax
        mov     dx, DAT
        in      ax, dx
        pop     dx
        ret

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

        .code32
# store one pixel (colour in eax) at edi, advance edi
        .macro  PUTPX
        .if BPP == 8
        stosb
        .else
        stosw
        .endif
        .endm

pm32:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000

        # top half: 8 bars of BARW pixels
        mov     edi, FB
        xor     ebp, ebp                # y
1:      xor     ebx, ebx                # bar
2:      .if BPP == 8
        mov     eax, ebx                # palette index = bar
        .else
        movzx   eax, word ptr [ROM_BASE + bars16 + ebx*2]
        .endif
        mov     ecx, BARW
        .if BPP == 8
        rep     stosb
        .else
        rep     stosw
        .endif
        inc     ebx
        cmp     ebx, 8
        jb      2b
        inc     ebp
        cmp     ebp, HALF
        jb      1b

        # bottom half: gradient
3:      xor     esi, esi                # x
4:      .if BPP == 8
        mov     eax, esi                # xs = x * 15 / XRES
        imul    eax, eax, 15
        xor     edx, edx
        mov     ecx, XRES
        div     ecx
        shl     eax, 4
        mov     ebx, eax
        mov     eax, ebp                # ys = (y - HALF) * 16 / HALF
        sub     eax, HALF
        shl     eax, 4
        xor     edx, edx
        mov     ecx, HALF
        div     ecx
        add     eax, ebx
        add     eax, 16
        .else
        mov     eax, esi                # r = x * 32 / XRES
        shl     eax, 5
        xor     edx, edx
        mov     ecx, XRES
        div     ecx
        mov     ebx, eax
        mov     eax, ebp                # g = (y - HALF) * 64 / HALF
        sub     eax, HALF
        shl     eax, 6
        xor     edx, edx
        mov     ecx, HALF
        div     ecx
        shl     eax, 5
        mov     edx, ebx
        shl     edx, 11
        or      eax, edx
        mov     edx, 31                 # b = 31 - r
        sub     edx, ebx
        or      eax, edx
        .endif
        PUTPX
        inc     esi
        cmp     esi, XRES
        jb      4b
        inc     ebp
        cmp     ebp, YRES
        jb      3b

        # white border
        .if BPP == 8
        mov     eax, 6
        .else
        mov     eax, 0xFFFF
        .endif
        mov     edi, FB
        mov     ecx, XRES
5:      PUTPX
        loop    5b
        mov     edi, FB + (YRES - 1) * PITCH
        mov     ecx, XRES
6:      PUTPX
        loop    6b
        mov     edi, FB
        mov     ecx, YRES
7:      .if BPP == 8
        mov     byte ptr [edi], 6
        mov     byte ptr [edi + PITCH - 1], 6
        .else
        mov     word ptr [edi], 0xFFFF
        mov     word ptr [edi + PITCH - 2], 0xFFFF
        .endif
        add     edi, PITCH
        loop    7b

        lea     esi, [ROM_BASE + msg_drawn]
        call    puts32

        # 5. read back: bar 1 (green) on row 10, the border at (0,0) and the right edge
        .if BPP == 8
        cmp     byte ptr [FB + 10 * PITCH + (BARW + 4)], 1
        jne     fail32
        cmp     byte ptr [FB], 6
        jne     fail32
        cmp     byte ptr [FB + (HALF + 10) * PITCH + PITCH - 1], 6
        jne     fail32
        .else
        cmp     word ptr [FB + 10 * PITCH + (BARW + 4) * 2], 0x07E0
        jne     fail32
        cmp     word ptr [FB], 0xFFFF
        jne     fail32
        cmp     word ptr [FB + (HALF + 10) * PITCH + PITCH - 2], 0xFFFF
        jne     fail32
        .endif

        # the hardware cursor (registers at E0FFF000h): quadrants - top-left white (AND 0 XOR 1), top-right black
        # (AND 0 XOR 0), bottom-left inverted (AND 1 XOR 1), bottom-right transparent (AND 1 XOR 0); at (200, 100)
        mov     edi, 0xE0FFF100
        xor     ecx, ecx
5:      mov     eax, 0x0000FFFF         # AND rows 0-15: 0 left, ... (pixel 0 = bit 31): left half 0, right 0
        cmp     ecx, 16
        jb      6f
        mov     eax, 0xFFFFFFFF         # AND rows 16-31: 1
        jmp     7f
6:      xor     eax, eax                # AND rows 0-15: 0
7:      mov     [edi + ecx*4], eax
        mov     eax, 0xFFFF0000         # XOR code bit 0: left half 1 (white, code 1), right half 0
        mov     [edi + ecx*4 + 128], eax
        mov     eax, 0x00FF0000         # XOR code bit 1: columns 8-15 also -> code 3 (green)
        mov     [edi + ecx*4 + 256], eax
        inc     ecx
        cmp     ecx, 32
        jb      5b
        mov     dword ptr ds:[0xE0FFF050], 0x000000     # colour codes: 0 none, 1 white, 2 grey, 3 green
        mov     dword ptr ds:[0xE0FFF054], 0xFFFFFF
        mov     dword ptr ds:[0xE0FFF058], 0x808080
        mov     dword ptr ds:[0xE0FFF05C], 0x00FF00
        mov     dword ptr ds:[0xE0FFF044], (100 << 16) | 200
        mov     dword ptr ds:[0xE0FFF040], 1
        lea     esi, [ROM_BASE + msg_pass]
        call    puts32
        xor     al, al
        jmp     exit32
fail32:
        lea     esi, [ROM_BASE + msg_fail]
        call    puts32
        mov     al, 1
exit32:
        mov     dx, SIM_PORT
        out     dx, al
8:      hlt
        jmp     8b

puts32:
        push    eax
        push    edx
        mov     dx, DBG_PORT
6:      lodsb
        test    al, al
        jz      7f
        out     dx, al
        jmp     6b
7:      pop     edx
        pop     eax
        ret

# ---- data -----------------------------------------------------------------------
        .p2align 3
gdt:
        .quad   0
        .quad   0x00CF9A000000FFFF      # 0x08: code, base 0, 4 GB, 32-bit
        .quad   0x00CF92000000FFFF      # 0x10: data, base 0, 4 GB
gdt_end:
gdt_ptr:
        .word   gdt_end - gdt - 1
        .long   ROM_BASE + gdt

bars16:  .word  0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F, 0xFFFF, 0x0000   # R G B Y C M W K
bar_rgb: .byte  255,0,0, 0,255,0, 0,0,255, 255,255,0, 0,255,255, 255,0,255, 255,255,255, 0,0,0

msg_hello: .asciz "\nSVGA (ASVGA) test\n"
msg_regs:  .asciz "ASVGA registers ok\n"
msg_pal:   .asciz "palette loaded\n"
msg_mode:  .asciz "mode set, LFB enabled\n"
msg_drawn: .asciz "test pattern drawn\n"
msg_pass:  .asciz "PASS\n"
msg_fail:  .asciz "FAIL\n"

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
