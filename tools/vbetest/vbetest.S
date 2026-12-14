# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# VBETEST.COM: the VBE 2.0 BIOS on the board (docs/VGA_BIOS_IMPL.md 8.5) - what bios/vga/test/vbedump.S checks in
# simulation and QEMU, as a DOS program. Run it from plain DOS (no EMM386, not in a Windows DOS box): in V86 mode
# the linear framebuffer checks are skipped.
#   VBETEST        each picture stays 5 s, or until a key (Esc stops the tests)
#   VBETEST /A     1 s per picture
# The results are printed at the end (VBETEST > VBE.TXT keeps them) and go out live on the debug UART (port 8888h,
# the board's USB serial port, between the heartbeat lines).
#
# What it does:
#   4F00h   controller information, strings, the mode list; ASVGA registers 0 (ID), 10 (memory), 28h (H1/H2/H3)
#   4F01h   every mode in the list
#   each 8- / 16-bit mode:
#     banked: 4F02h, 4F03h, 3DAh retrace count (H2), a picture drawn through window A with 4F05h (H1), read back
#             through the window and through the linear framebuffer
#     linear: 4F02h with bit 14, 4F05h must fail, a mirrored picture through the linear framebuffer, read back
#   101h:   4F07h page flip between two pictures (lines 0 and 480), get, 120 flips at the retrace (flips / s)
#           4F08h / 4F09h: palette at 8 bits, set and read back (H3), then at 6 bits
# Picture: hue bars (8 bit, default palette 32-103) or red / green / blue gradients (16 bit), a white border and a
# white diagonal; the linear one is mirrored (other diagonal, bars reversed).
#
# Build: as --32 -o vbetest.o vbetest.S && ld -m elf_i386 -Ttext=0x100 --oformat binary -o VBETEST.COM vbetest.o

        .intel_syntax noprefix
        .code16
        .arch i486

        .set VIB,    0x4000             # VbeInfoBlock (512 bytes)
        .set MIB,    0x4200             # ModeInfoBlock (256)
        .set PALB,   0x4300             # palette buffer (64)
        .set MODES,  0x4400             # the mode list, copied (up to 63 modes)
        .set COLTAB, 0x4800             # per-column pixel values (1024 words)
        .set LOG,    0x5000             # the log (40 KB)
        .set LOGEND, 0xF000
        .ifdef QEMU                     # test build (--defsym QEMU=1): QEMU's debugcon, SHOT / END lines
        .set CPORT,  0xE9
        .else
        .set CPORT,  0x8888             # debug console
        .endif
        .set P_AI,   0x1CE              # ASVGA index / data

        .macro SAY str
        call    say_inline
        .asciz  "\str"
        .endm

        .text
        .globl  _start
_start: cld
        mov     word ptr [logp], LOG
        mov     si, 0x81                # /A
1:      lodsb
        cmp     al, 13
        je      2f
        or      al, 0x20
        cmp     al, 'a'
        jne     1b
        mov     word ptr [wait_t], 18
2:      mov     dx, offset msg_run
        mov     ah, 9
        int     0x21

        SAY     "VBETEST 1.0\r\n"
        smsw    ax
        and     al, 1
        mov     [v86], al
        jz      3f
        SAY     "V86 mode (EMM386 or Windows): linear framebuffer checks skipped\r\n"
        jmp     4f
3:      in      al, 0x92                # A20 on (the framebuffer's second megabyte)
        or      al, 2
        and     al, 0xFE
        out     0x92, al
        call    unreal

        # ---- 4F00h
4:      mov     dword ptr [VIB], 0x32454256     # "VBE2": ask for the 2.0 block
        mov     ax, 0x4F00
        mov     di, VIB
        int     0x10
        SAY     "4F00h"
        call    chk
        cmp     ax, 0x004F
        jne     finish
        SAY     " sig "
        mov     cx, 4
        mov     si, VIB
5:      lodsb
        call    putc
        loop    5b
        SAY     " version "
        mov     ax, [VIB + 4]
        call    hex16
        SAY     " caps "
        mov     eax, [VIB + 0x0A]
        call    hex32
        SAY     " memory "
        mov     ax, [VIB + 0x12]
        shl     ax, 6
        call    dec16
        SAY     " KB oem rev "
        mov     ax, [VIB + 0x14]
        call    hex16
        call    nl
        SAY     "  oem: "
        mov     eax, [VIB + 6]
        call    putsfar
        SAY     " / vendor: "
        mov     eax, [VIB + 0x16]
        call    putsfar
        SAY     " / product: "
        mov     eax, [VIB + 0x1A]
        call    putsfar
        SAY     " / rev: "
        mov     eax, [VIB + 0x1E]
        call    putsfar
        call    nl
        SAY     "  modes:"
        push    es                      # copy the list (it may be in the block, which 4F01h does not touch)
        les     si, [VIB + 0x0E]
        mov     di, MODES
        mov     cx, 63
6:      mov     ax, es:[si]
        mov     [di], ax
        cmp     ax, 0xFFFF
        je      7f
        call    space
        call    hex16
        add     si, 2
        add     di, 2
        loop    6b
        mov     word ptr [di], 0xFFFF
7:      pop     es
        call    nl
        SAY     "ASVGA id "
        xor     cx, cx
        call    aget
        call    hex16
        SAY     " memory(64K) "
        mov     cx, 10
        call    aget
        call    hex16
        SAY     " features(28h) "
        mov     cx, 0x28
        call    aget
        mov     [feat], ax
        call    hex16
        SAY     " =H1:"
        mov     bl, 1
        call    featbit
        SAY     " H2:"
        mov     bl, 2
        call    featbit
        SAY     " H3:"
        mov     bl, 4
        call    featbit
        call    nl

        # ---- 4F01h, every mode
        mov     word ptr [mi], MODES
8:      mov     si, [mi]
        mov     cx, [si]
        cmp     cx, 0xFFFF
        je      9f
        call    modeinfo
        add     word ptr [mi], 2
        jmp     8b

        # ---- each 8- / 16-bit mode
9:      mov     word ptr [mi], MODES
10:     mov     si, [mi]
        mov     cx, [si]
        cmp     cx, 0xFFFF
        je      11f
        call    test_mode
        cmp     byte ptr [esc], 0
        jne     finish
        add     word ptr [mi], 2
        jmp     10b

11:     call    flip_test
        cmp     byte ptr [esc], 0
        jne     finish
        call    dac_test

finish: mov     ax, 0x0003
        int     0x10
        SAY     "done: "
        mov     ax, [fails]
        call    dec16
        SAY     " failure(s)\r\n"
        mov     cx, [logp]
        sub     cx, LOG
        mov     dx, LOG
        mov     bx, 1
        mov     ah, 0x40
        int     0x21
        .ifdef QEMU
        SAY     "END\n"
        .endif
        mov     ax, 0x4C00
        int     0x21

# ---------------------------------------------------------------- per mode
# 4F01h for mode CX: fills MIB and the mode variables, prints a line. CF if it failed.
modeinfo:
        mov     [cur], cx
        mov     di, MIB
        mov     ax, 0x4F01
        int     0x10
        SAY     "mode "
        push    ax
        mov     ax, [cur]
        call    hex16
        pop     ax
        cmp     ax, 0x004F
        je      1f
        SAY     " 4F01h"
        call    chk
        call    nl
        stc
        ret
1:      SAY     ": attr "
        mov     ax, [MIB]
        call    hex16
        call    space
        mov     ax, [MIB + 0x12]
        mov     [xres], ax
        dec     ax
        mov     [xm1], ax
        inc     ax
        call    dec16
        mov     al, 'x'
        call    putc
        mov     ax, [MIB + 0x14]
        mov     [yres], ax
        dec     ax
        mov     [ym1], ax
        inc     ax
        call    dec16
        mov     al, 'x'
        call    putc
        movzx   ax, byte ptr [MIB + 0x19]
        mov     [bits], al
        call    dec16
        SAY     " model "
        mov     al, [MIB + 0x1B]
        call    hex8
        SAY     " winA "
        mov     al, [MIB + 2]
        call    hex8
        SAY     " seg "
        mov     ax, [MIB + 8]
        mov     [winseg], ax
        call    hex16
        SAY     " gran "
        mov     ax, [MIB + 4]
        mov     [gran], ax
        call    dec16
        SAY     "K size "
        mov     ax, [MIB + 6]
        call    dec16
        SAY     "K bpl "
        mov     ax, [MIB + 0x10]
        mov     [bpl], ax
        call    dec16
        SAY     " lfb "
        mov     eax, [MIB + 0x28]
        mov     [lfb], eax
        call    hex32
        call    nl
        clc
        ret

test_mode:
        call    modeinfo
        jc      9f
        mov     ax, [MIB]
        and     ax, 0x11                # supported, graphics
        cmp     ax, 0x11
        jne     9f
        mov     al, [bits]
        shr     al, 3
        mov     [bpp], al
        cmp     byte ptr [bits], 8
        je      1f
        cmp     byte ptr [bits], 16
        je      1f
        SAY     "  skipped: only 8 and 16 bits are drawn\r\n"
        ret
1:      SAY     "  banked: 4F02h"
        mov     bx, [cur]
        mov     ax, 0x4F02
        int     0x10
        call    chk
        cmp     ax, 0x004F
        jne     8f
        SAY     " 4F03h"
        mov     ax, 0x4F03
        int     0x10
        call    chk
        mov     ax, bx
        call    space
        call    hex16
        and     bx, 0x1FF
        mov     ax, [cur]
        and     ax, 0x1FF
        cmp     ax, bx
        je      2f
        SAY     " FAIL(mode)"
        inc     word ptr [fails]
2:      call    retrace
        call    nl
        cmp     word ptr [gran], 64
        jne     3f
        cmp     word ptr [MIB + 6], 64
        je      4f
3:      SAY     "  window is not 64K / 64K: not drawn\r\n"
        jmp     5f
4:      mov     byte ptr [pat], 0
        mov     dword ptr [base], 0
        call    setcols
        mov     byte ptr [op], 0        # draw through the window
        call    walk
        SAY     "  window: drawn, bank errors "
        mov     ax, [bankerr]
        call    dec16
        SAY     ", read back through the window:"
        mov     byte ptr [op], 1
        call    walk
        call    report
        cmp     byte ptr [v86], 0
        jne     5f
        SAY     "  same picture read through the linear framebuffer:"
        call    unreal
        mov     byte ptr [op], 3
        call    walk
        call    report
5:      call    wait_key
        cmp     byte ptr [esc], 0
        jne     9f
        cmp     byte ptr [v86], 0
        jne     9f
        test    byte ptr [MIB], 0x80
        jz      9f
        SAY     "  linear: 4F02h"
        mov     bx, [cur]
        or      bx, 0x4000
        mov     ax, 0x4F02
        int     0x10
        call    chk
        cmp     ax, 0x004F
        jne     8f
        SAY     " 4F05h (must fail)"
        mov     ax, 0x4F05
        xor     bx, bx
        xor     dx, dx
        int     0x10
        SAY     " ax="
        call    hex16
        cmp     ax, 0x004F
        jne     6f
        SAY     " FAIL"
        inc     word ptr [fails]
6:      call    nl
        mov     byte ptr [pat], 1
        call    setcols
        call    unreal
        mov     byte ptr [op], 2
        call    walk
        SAY     "  linear: drawn (mirrored), read back:"
        mov     byte ptr [op], 3
        call    walk
        call    report
        call    wait_key
9:      ret
8:      call    nl
        ret

# mismatches of the last read-back walk
report: mov     eax, [bad]
        test    eax, eax
        jnz     1f
        SAY     " OK\r\n"
        ret
1:      SAY     " FAIL "
        inc     word ptr [fails]
        call    hex32
        SAY     " pixels differ, first at "
        mov     ax, [fx]
        call    dec16
        mov     al, ','
        call    putc
        mov     ax, [fy]
        call    dec16
        SAY     " got "
        mov     ax, [fgot]
        call    hex16
        SAY     " expected "
        mov     ax, [fexp]
        call    hex16
        jmp     nl

# rising edges of 3DAh bit 3 in 18 timer ticks (~1 s); also bit 0 edges
retrace:
        sti
        SAY     " retrace/s "
        call    ticks
        mov     [t0], eax
1:      call    ticks
        cmp     eax, [t0]
        je      1b
        mov     [t0], eax
        xor     si, si
        xor     di, di
        mov     dx, 0x3DA
        in      al, dx
        mov     bl, al
2:      in      al, dx
        mov     bh, al
        xor     bh, bl
        test    bh, 8
        jz      3f
        test    al, 8
        jz      3f
        inc     si
3:      test    bh, 1
        jz      4f
        test    al, 1
        jz      4f
        inc     di
4:      mov     bl, al
        call    ticks
        sub     eax, [t0]
        cmp     eax, 18
        jb      2b
        mov     ax, si
        call    dec16
        cmp     ax, 40
        jb      5f
        cmp     ax, 100
        jbe     6f
5:      SAY     " FAIL"
        inc     word ptr [fails]
6:      SAY     " (blank/s "
        mov     ax, di
        call    dec16
        mov     al, ')'
        jmp     putc

# ---------------------------------------------------------------- 101h: page flip and the DAC
flip_test:
        mov     cx, 0x101
        call    modeinfo
        jc      9f
        mov     byte ptr [bpp], 1
        SAY     "page flip (101h): 4F02h"
        mov     bx, 0x101
        mov     ax, 0x4F02
        int     0x10
        call    chk
        cmp     ax, 0x004F
        jne     8f
        mov     byte ptr [pat], 0
        mov     dword ptr [base], 0
        call    setcols
        mov     byte ptr [op], 0
        call    walk
        mov     byte ptr [pat], 1       # page 1 = lines 480-959, mirrored
        movzx   eax, word ptr [bpl]
        movzx   ebx, word ptr [yres]
        mul     ebx
        mov     [base], eax
        call    setcols
        call    walk
        mov     byte ptr [op], 1
        call    walk
        SAY     " page 1 read back:"
        call    report
        SAY     "  4F07h set line 480"
        mov     ax, 0x4F07
        xor     bx, bx
        xor     cx, cx
        mov     dx, [yres]
        int     0x10
        call    chk
        SAY     " get"
        mov     ax, 0x4F07
        mov     bx, 1
        int     0x10
        call    chk
        SAY     " cx "
        mov     ax, cx
        call    dec16
        SAY     " dx "
        mov     ax, dx
        call    dec16
        cmp     dx, [yres]
        jne     1f
        test    cx, cx
        jz      2f
1:      SAY     " FAIL"
        inc     word ptr [fails]
2:      call    nl
        mov     cx, 8                   # slow: 4 times each page, ~0.5 s apart
3:      push    cx
        mov     dx, cx
        and     dx, 1
        imul    dx, [yres]
        xor     cx, cx
        mov     ax, 0x4F07
        mov     bx, 0x80
        int     0x10
        call    ticks
        mov     [t0], eax
4:      call    ticks
        sub     eax, [t0]
        cmp     eax, 9
        jb      4b
        pop     cx
        loop    3b
        SAY     "  120 flips at the retrace (4F07h BL=80h):"
        sti
        call    ticks
        mov     [t0], eax
5:      call    ticks
        cmp     eax, [t0]
        je      5b
        mov     [t0], eax
        mov     cx, 120
6:      push    cx
        mov     dx, cx
        and     dx, 1
        imul    dx, [yres]
        xor     cx, cx
        mov     ax, 0x4F07
        mov     bx, 0x80
        int     0x10
        pop     cx
        loop    6b
        call    ticks
        sub     eax, [t0]
        push    eax
        SAY     " ticks "
        call    dec16
        SAY     " flips/s "
        pop     ebx                     # 120 * 18.2065 / ticks
        test    ebx, ebx
        jz      7f
        mov     eax, 21848              # 120 * 182.065
        xor     edx, edx
        div     ebx
        xor     edx, edx
        mov     ebx, 10
        div     ebx
7:      call    dec16
        cmp     ax, 40
        jb      71f
        cmp     ax, 100
        jbe     72f
71:     SAY     " FAIL"
        inc     word ptr [fails]
72:     call    nl
        mov     ax, 0x4F07
        xor     bx, bx
        xor     cx, cx
        xor     dx, dx
        int     0x10
        call    wait_key
9:      ret
8:      jmp     nl

dac_test:
        SAY     "DAC (101h): 4F08h get"
        mov     ax, 0x4F08
        mov     bx, 0x0001
        int     0x10
        call    chk
        SAY     " bits "
        movzx   ax, bh
        call    dec16
        SAY     ", set 8"
        mov     ax, 0x4F08
        mov     bx, 0x0800
        int     0x10
        call    chk
        SAY     " -> bits "
        movzx   ax, bh
        call    dec16
        call    nl
        cmp     bh, 8
        jne     5f
        SAY     "  8-bit 4F09h set 16-19"
        mov     si, offset pal8
        call    palcheck
        mov     ax, 0x4F08
        mov     bx, 0x0600
        int     0x10
5:      SAY     "  6-bit 4F09h set 16-19"
        mov     si, offset pal6
        call    palcheck
        ret

# set entries 16-19 from SI (B G R x), read them back into PALB, compare
palcheck:
        mov     [palp], si
        mov     di, si
        mov     ax, 0x4F09
        mov     bx, 0x0000
        mov     cx, 4
        mov     dx, 16
        int     0x10
        call    chk
        SAY     " get"
        mov     di, PALB
        mov     cx, 16
        mov     al, 0x55
        push    di
        rep     stosb
        pop     di
        mov     ax, 0x4F09
        mov     bx, 0x0001
        mov     cx, 4
        mov     dx, 16
        int     0x10
        SAY     " ax="
        call    hex16
        cmp     ax, 0x024F
        jne     1f
        SAY     " (not supported by the hardware / BIOS: H3 missing)\r\n"
        ret
1:      cmp     ax, 0x004F
        jne     3f
        mov     di, PALB
        mov     si, [palp]
        xor     bx, bx
        xor     dx, dx
2:      call    space
        mov     al, [di + 2]            # R G B
        call    hex8
        mov     al, [di + 1]
        call    hex8
        mov     al, [di]
        call    hex8
        mov     ax, [di]
        cmp     ax, [si]
        jne     4f
        mov     al, [di + 2]
        cmp     al, [si + 2]
        je      5f
4:      inc     dx
5:      add     di, 4
        add     si, 4
        inc     bx
        cmp     bx, 4
        jb      2b
        test    dx, dx
        jnz     3f
        SAY     " OK\r\n"
        ret
3:      SAY     " FAIL\r\n"
        inc     word ptr [fails]
        ret

# ---------------------------------------------------------------- the picture
# COLTAB[x] for the mode and pattern
setcols:
        xor     cx, cx
1:      cmp     cx, [xres]
        jae     9f
        movzx   eax, cx
        cmp     byte ptr [bpp], 1
        jne     3f
        imul    eax, eax, 24            # 8 bit: hue 0-23
        xor     edx, edx
        movzx   ebx, word ptr [xres]
        div     ebx
        cmp     byte ptr [pat], 0
        je      2f
        neg     ax
        add     ax, 23
2:      add     ax, 32
        jmp     6f
3:      shl     eax, 5                  # 16 bit: r = 0-31, b = 31 - r
        xor     edx, edx
        movzx   ebx, word ptr [xres]
        div     ebx
        mov     bx, 31
        sub     bx, ax
        cmp     byte ptr [pat], 0
        je      4f
        xchg    ax, bx
4:      shl     ax, 11
        or      ax, bx
6:      mov     bx, cx
        shl     bx, 1
        mov     [bx + COLTAB], ax
        inc     cx
        jmp     1b
9:      mov     word ptr [white], 15
        cmp     byte ptr [bpp], 1
        je      1f
        mov     word ptr [white], 0xFFFF
1:      ret

# per-row values for [py]
setrow: mov     ax, [py]
        mov     byte ptr [rowwhite], 1
        test    ax, ax
        jz      1f
        cmp     ax, [ym1]
        je      1f
        mov     byte ptr [rowwhite], 0
1:      movzx   eax, word ptr [py]      # the diagonal
        movzx   ebx, word ptr [xres]
        mul     ebx
        movzx   ebx, word ptr [yres]
        div     ebx
        cmp     byte ptr [pat], 0
        je      2f
        neg     ax
        add     ax, [xm1]
2:      mov     [dpos], ax
        movzx   eax, word ptr [py]
        cmp     byte ptr [bpp], 1
        jne     3f
        imul    eax, eax, 3             # 8 bit: three brightness bands of 24 hues
        xor     edx, edx
        div     ebx
        imul    ax, ax, 24
        mov     [rowv], ax
        ret
3:      shl     eax, 6                  # 16 bit: g = 0-63
        xor     edx, edx
        div     ebx
        cmp     byte ptr [pat], 0
        je      4f
        neg     ax
        add     ax, 63
4:      shl     ax, 5
        mov     [rowv], ax
        ret

# AX := the pixel at column CX of the current row
pixval: cmp     byte ptr [rowwhite], 0
        jne     1f
        jcxz    1f
        cmp     cx, [xm1]
        je      1f
        cmp     cx, [dpos]
        je      1f
        mov     bx, cx
        shl     bx, 1
        mov     ax, [bx + COLTAB]
        add     ax, [rowv]
        ret
1:      mov     ax, [white]
        ret

# every pixel of the picture at [base]: op 0 write / 1 compare through window A, 2 write / 3 compare through the
# linear framebuffer (FS flat). Mismatches -> [bad] and the first one's place and values.
walk:   push    es
        mov     ax, [winseg]
        mov     es, ax
        mov     word ptr [cbank], 0xFFFF
        mov     word ptr [bankerr], 0
        mov     dword ptr [bad], 0
        mov     word ptr [py], 0
1:      mov     ax, [py]
        cmp     ax, [yres]
        jae     9f
        call    setrow
        movzx   eax, word ptr [py]
        movzx   ebx, word ptr [bpl]
        mul     ebx
        add     eax, [base]
        mov     [roff], eax
        xor     cx, cx
2:      cmp     cx, [xres]
        jae     8f
        call    pixval
        mov     [val], ax
        movzx   edi, cx
        cmp     byte ptr [bpp], 1
        je      3f
        shl     edi, 1
3:      add     edi, [roff]
        test    byte ptr [op], 2
        jnz     5f
        mov     eax, edi                # window A
        shr     eax, 16
        cmp     ax, [cbank]
        je      4f
        call    setbank
4:      and     edi, 0xFFFF
        mov     ax, [val]
        test    byte ptr [op], 1
        jnz     41f
        cmp     byte ptr [bpp], 1
        jne     42f
        mov     es:[di], al
        jmp     7f
42:     mov     es:[di], ax
        jmp     7f
41:     mov     ax, es:[di]
        jmp     6f
5:      add     edi, [lfb]              # linear
        mov     ax, [val]
        test    byte ptr [op], 1
        jnz     51f
        cmp     byte ptr [bpp], 1
        jne     52f
        mov     fs:[edi], al
        jmp     7f
52:     mov     fs:[edi], ax
        jmp     7f
51:     mov     ax, fs:[edi]
6:      mov     bx, [val]
        cmp     byte ptr [bpp], 1
        jne     61f
        xor     ah, ah
        xor     bh, bh
61:     cmp     ax, bx
        je      7f
        inc     dword ptr [bad]
        cmp     dword ptr [bad], 1
        jne     7f
        mov     [fx], cx
        mov     dx, [py]
        mov     [fy], dx
        mov     [fgot], ax
        mov     [fexp], bx
7:      inc     cx
        jmp     2b
8:      inc     word ptr [py]
        jmp     1b
9:      pop     es
        ret

# window A := bank AX (4F05h)
setbank:
        mov     [cbank], ax
        pushad
        mov     dx, ax
        xor     bx, bx
        mov     ax, 0x4F05
        int     0x10
        cmp     ax, 0x004F
        je      1f
        inc     word ptr [bankerr]
1:      popad
        ret

# ---------------------------------------------------------------- helpers
# FS (and ES) with a 4 GB limit, back in real mode
unreal: pushf
        cli
        push    es
        mov     ax, cs
        movzx   eax, ax
        shl     eax, 4
        add     eax, offset gdt
        mov     [gdtr + 2], eax
        lgdt    [gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     1f
1:      mov     bx, 8
        mov     fs, bx
        and     al, 0xFE
        mov     cr0, eax
        jmp     2f
2:      xor     ax, ax
        mov     fs, ax
        pop     es
        popf
        ret

# AX := ASVGA register CX
aget:   push    dx
        mov     dx, P_AI
        mov     ax, cx
        out     dx, ax
        inc     dx
        in      ax, dx
        pop     dx
        ret

featbit:
        test    [feat], bl
        mov     al, 'n'
        jz      1f
        mov     al, 'y'
1:      jmp     putc

ticks:  push    ds
        xor     ax, ax
        mov     ds, ax
        mov     eax, [0x46C]
        pop     ds
        ret

# up to [wait_t] ticks or a key; Esc sets [esc]
wait_key:
        sti
        .ifdef QEMU
        SAY     "SHOT "
        inc     byte ptr [shotn]
        mov     al, [shotn]
        call    hex8
        call    nl
        .endif
        call    ticks
        mov     [t0], eax
1:      mov     ah, 1
        int     0x16
        jnz     2f
        call    ticks
        sub     eax, [t0]
        cmp     ax, [wait_t]
        jb      1b
        ret
2:      xor     ah, ah
        int     0x16
        cmp     al, 27
        jne     3f
        mov     byte ptr [esc], 1
3:      ret

# " ax=XXXX", and FAIL unless AX = 004Fh. Preserves AX.
chk:    push    ax
        SAY     " ax="
        call    hex16
        cmp     ax, 0x004F
        je      1f
        SAY     " FAIL"
        inc     word ptr [fails]
1:      pop     ax
        ret

say_inline:
        pop     si
        call    puts
        push    si
        ret

# the string at SI (SI ends past its 0)
puts:   push    ax
1:      lodsb
        test    al, al
        jz      2f
        call    putc
        jmp     1b
2:      pop     ax
        ret

# the string at the far pointer EAX (at most 80 characters)
putsfar:
        push    es
        push    si
        push    cx
        mov     si, ax
        shr     eax, 16
        mov     es, ax
        mov     cx, 80
1:      mov     al, es:[si]
        test    al, al
        jz      2f
        call    putc
        inc     si
        loop    1b
2:      pop     cx
        pop     si
        pop     es
        ret

nl:     push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret

space:  push    ax
        mov     al, ' '
        call    putc
        pop     ax
        ret

hex32:  rol     eax, 16
        call    hex16
        rol     eax, 16
hex16:  xchg    al, ah
        call    hex8
        xchg    al, ah
hex8:   push    ax
        shr     al, 4
        call    hexn
        pop     ax
        push    ax
        and     al, 15
        call    hexn
        pop     ax
        ret
hexn:   add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
# AL -> the debug console and the log. Preserves all.
putc:   push    bx
        push    dx
        mov     dx, CPORT
        out     dx, al
        mov     bx, [logp]
        cmp     bx, LOGEND
        jae     1f
        mov     [bx], al
        inc     word ptr [logp]
1:      pop     dx
        pop     bx
        ret

dec16:  push    ax
        push    bx
        push    cx
        push    dx
        mov     bx, 10
        xor     cx, cx
1:      xor     dx, dx
        div     bx
        push    dx
        inc     cx
        test    ax, ax
        jnz     1b
2:      pop     ax
        add     al, '0'
        call    putc
        loop    2b
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

# ---------------------------------------------------------------- data
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF92000000FFFF      # flat data
gdtr:   .word   15
        .long   0

pal8:   .byte   0xFF, 0x00, 0x00, 0     # B G R x: blue, green, red, (80 C0 FF)
        .byte   0x00, 0xFF, 0x00, 0
        .byte   0x00, 0x00, 0xFF, 0
        .byte   0xFF, 0xC0, 0x80, 0
pal6:   .byte   0x3F, 0x00, 0x00, 0
        .byte   0x00, 0x3F, 0x00, 0
        .byte   0x00, 0x00, 0x3F, 0
        .byte   0x3F, 0x30, 0x20, 0

msg_run: .ascii "VBETEST: drawing in each VBE mode (5 s per picture or a key, Esc stops).\r\n"
         .ascii "Results at the end and on the debug UART.\r\n$"

wait_t: .word   91
logp:   .word   0
fails:  .word   0
mi:     .word   0
cur:    .word   0
feat:   .word   0
xres:   .word   0
yres:   .word   0
xm1:    .word   0
ym1:    .word   0
bpl:    .word   0
gran:   .word   0
winseg: .word   0
lfb:    .long   0
base:   .long   0
roff:   .long   0
bad:    .long   0
t0:     .long   0
fx:     .word   0
fy:     .word   0
fgot:   .word   0
fexp:   .word   0
py:     .word   0
dpos:   .word   0
rowv:   .word   0
white:  .word   0
val:    .word   0
cbank:  .word   0
bankerr: .word  0
bits:   .byte   0
bpp:    .byte   0
pat:    .byte   0
op:     .byte   0
rowwhite: .byte 0
v86:    .byte   0
esc:    .byte   0
shotn:  .byte   0
palp:   .word   0
