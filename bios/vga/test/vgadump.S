# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# vgadump: VGA BIOS test payload (docs/VGA_BIOS_IMPL.md 3.1).
#
# Runs at 1000:0000 (copied there by rom_wrap.S in simulation, loaded there by boot.S in
# QEMU), BL = platform (1 = pc_soc simulation, 2 = QEMU). For every case of the table below
# it calls INT 10h, optionally draws a fixed pattern through the BIOS, and dumps the VGA
# state as text lines on the console (simulation: port 0x8888; QEMU: port 0xE9):
#   CASE nn name
#   RET  ax bx cx dx es di bp          registers returned by the case's last call
#   MISC / SEQ / CRTC / GC / ATTR / PEL / DAC / ASVGA / BDA / BDA2 / VEC   register groups
#   PLANE crc0 crc1 crc2 crc3          hash of the first 38400 bytes of each plane
#   BUF  ...                           a returned buffer (1Bh / 1130h font hash)
#   SHOT nn                            a frame is captured now (simulation: tb_vgabios.v
#                                      sees the byte written to port 0x8889; QEMU: the harness
#                                      runs screendump)
# tools/vgadump_cmp.py compares two such logs.

        .intel_syntax noprefix
        .code16
        .arch i486

        .set PLAT_SIM, 1
        .set PLAT_QEMU, 2

        # case flags
        .set F_DUMP, 0x01               # dump the register groups after the case
        .set F_CAP,  0x02               # capture a frame
        .set F_CRC,  0x04               # plane hashes
        .set F_ESBP, 0x08               # ES:BP = extra
        .set F_ESDX, 0x10               # ES:DX = extra
        .set F_ESDI, 0x20               # ES:DI = buf, print 64 bytes of it afterwards
        .set F_FPTR, 0x40               # hash 1024 bytes at the returned ES:BP
        .set F_LAST, 0x80               # end of the table

        # draw kinds
        .set D_NONE, 0
        .set D_TEXT, 1                  # text pattern
        .set D_TEXTF, 2                 # load our font of the current height (1110h), then text
        .set D_GFX, 3                   # graphics pattern
        .set D_PAGE, 4                  # text on page 1 (after AH=05h)
        .set D_SAVE, 5                  # 1C01h save, mode 13h, 1C02h restore

        .text
        .globl _start
_start:
        cli
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0xFFF0
        mov     [plat], bl
        mov     word ptr [cport], 0x8888
        cmp     bl, PLAT_QEMU
        jne     1f
        mov     word ptr [cport], 0x00E9
        sti                             # QEMU: the system BIOS's timer runs (SHOT waits on it)
1:      lea     si, msg_start
        call    puts

        lea     si, cases
        xor     bp, bp                  # case number
next_case:
        mov     [cur], si
        mov     [caseno], bp
        test    byte ptr [si+12], F_DUMP
        jz      2f
        lea     si, msg_case            # "CASE nn name"
        call    puts
        mov     ax, bp
        call    hex8
        call    space
        mov     si, [cur]
        mov     si, [si]
        call    puts
        call    nl
2:      call    run_call
        call    do_draw
        mov     si, [cur]
        test    byte ptr [si+12], F_DUMP
        jz      3f
        call    print_ret
        call    dump_regs
        mov     si, [cur]
        test    byte ptr [si+12], F_ESDI
        jz      4f
        lea     si, msg_buf
        call    puts
        lea     si, rbuf
        mov     cx, 64
        call    hexbytes
        call    nl
4:      mov     si, [cur]
        test    byte ptr [si+12], F_FPTR
        jz      5f
        call    fptr_hash
5:      mov     si, [cur]
        test    byte ptr [si+12], F_CRC
        jz      3f
        call    plane_hash
3:      mov     si, [cur]
        test    byte ptr [si+12], F_CAP
        jz      6f
        call    shot
6:      mov     si, [cur]
        test    byte ptr [si+12], F_LAST
        jnz     done
        add     si, 16
        inc     bp
        jmp     next_case

done:   lea     si, msg_end
        call    puts
        lea     si, msg_pass
        call    puts
        cmp     byte ptr [plat], PLAT_SIM
        jne     1f
        mov     dx, 0x888C              # simulation: exit code 0
        xor     al, al
        out     dx, al
1:      cli
        hlt
        jmp     1b

# ---------------------------------------------------------------- the case's INT 10h call
# record: +0 name, +2 AX, +4 BX, +6 CX, +8 DX, +10 extra, +12 flags (byte), +13 draw (byte)
run_call:
        mov     si, [cur]
        cmp     word ptr [si+2], 0xFFFF # AX = FFFF: no call (dump only)
        je      9f
        push    cs
        pop     es
        mov     ax, [si+2]
        mov     bx, [si+4]
        mov     cx, [si+6]
        mov     dx, [si+8]
        xor     di, di
        test    byte ptr [si+12], F_ESDI
        jz      1f
        lea     di, rbuf
        push    di
        push    cx
        mov     cx, 64                  # clear the buffer first
        push    ax
        xor     al, al
        rep stosb
        pop     ax
        pop     cx
        pop     di
1:      test    byte ptr [si+12], F_ESDX
        jz      1f
        mov     dx, [si+10]
1:      push    bp
        test    byte ptr [si+12], F_ESBP
        jz      1f
        mov     bp, [si+10]
1:      int     0x10
        mov     [r_ax], ax
        mov     [r_bx], bx
        mov     [r_cx], cx
        mov     [r_dx], dx
        mov     [r_es], es
        mov     [r_di], di
        mov     [r_bp], bp
        pop     bp
        push    cs
        pop     es
        mov     ax, cs
        mov     ds, ax
9:      ret

print_ret:
        lea     si, msg_ret
        call    puts
        lea     si, r_ax
        mov     cx, 7
1:      lodsw
        call    hex16
        call    space
        loop    1b
        jmp     nl

# ---------------------------------------------------------------- drawing
do_draw:
        push    bp
        call    do_draw1
        pop     bp
        push    cs
        pop     ds
        push    cs
        pop     es
        ret
do_draw1:
        mov     si, [cur]
        mov     al, [si+13]
        cmp     al, D_TEXT
        je      draw_text
        cmp     al, D_TEXTF
        je      draw_textf
        cmp     al, D_GFX
        je      draw_gfx
        cmp     al, D_PAGE
        je      draw_page
        cmp     al, D_SAVE
        je      draw_save
        ret

draw_save:                              # save all, set mode 13h, restore: the state comes back
        push    cs
        pop     es
        mov     ax, 0x1C01
        mov     cx, 7
        lea     bx, sbuf
        int     0x10
        mov     ax, 0x0013
        int     0x10
        push    cs
        pop     es
        mov     ax, 0x1C02
        mov     cx, 7
        lea     bx, sbuf
        int     0x10
        push    cs
        pop     ds
        ret

draw_textf:                             # our font of the current character height
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     bh, ds:[0x485]
        pop     ds
        lea     bp, font16
        cmp     bh, 16
        je      1f
        lea     bp, font14
        cmp     bh, 14
        je      1f
        lea     bp, font8
        mov     bh, 8
1:      push    cs
        pop     es
        mov     ax, 0x1110
        xor     bl, bl
        mov     cx, 256
        xor     dx, dx
        int     0x10
        push    cs
        pop     ds
        # fall through
draw_text:
        xor     bp, bp                  # character code
1:      mov     ax, bp
        mov     dh, al
        shr     dh, 5
        inc     dh                      # row 1 + c / 32
        mov     dl, al
        and     dl, 31                  # column c % 32
        mov     ah, 0x02
        xor     bh, bh
        int     0x10
        mov     ax, bp
        mov     bl, al
        imul    bx, bx, 7
        add     bl, 3
        and     bl, 0x7F                # attribute (no blink)
        mov     ah, 0x09
        xor     bh, bh
        mov     cx, 1
        int     0x10
        inc     bp
        cmp     bp, 256
        jb      1b
        # teletype a line at row 10
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0A00
        int     0x10
        lea     si, txt_fox
        call    tty
        # wrap and scroll at the bottom right
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     dl, ds:[0x44A]
        mov     dh, ds:[0x484]
        pop     ds
        sub     dl, 10
        mov     ah, 0x02
        xor     bh, bh
        int     0x10
        lea     si, txt_wrap
        call    tty
        # scroll windows
        mov     ax, 0x0602
        mov     bh, 0x1E
        mov     cx, 0x0C02
        mov     dx, 0x1014
        int     0x10
        mov     ax, 0x0701
        mov     bh, 0x2F
        mov     cx, 0x0D19
        mov     dx, 0x1223
        int     0x10
        # 0Ah: character only
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x1405
        int     0x10
        mov     ax, 0x0A5A
        xor     bh, bh
        mov     cx, 10
        int     0x10
        # 13h: string with attribute, cursor moved
        push    cs
        pop     es
        mov     ax, 0x1301
        mov     bx, 0x004E
        mov     cx, offset txt_str_len
        mov     dx, 0x1503
        lea     bp, txt_str
        int     0x10
        # 08h: read back at row 1 column 1, and 03h
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0101
        int     0x10
        mov     ah, 0x08
        xor     bh, bh
        int     0x10
        mov     [rd08], ax
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0505
        int     0x10
        mov     ah, 0x03
        xor     bh, bh
        int     0x10
        mov     [rd03], dx
        mov     [rd03c], cx
        push    cs
        pop     ds
        lea     si, msg_rd
        call    puts
        mov     ax, [rd08]
        call    hex16
        call    space
        mov     ax, [rd03]
        call    hex16
        call    space
        mov     ax, [rd03c]
        call    hex16
        jmp     nl

draw_page:                              # after AH=05h AL=1: write on page 1
        mov     ah, 0x02
        mov     bh, 1
        mov     dx, 0x0203
        int     0x10
        lea     si, txt_page
        mov     bh, 1
        call    tty_page
        ret

tty:    xor     bh, bh
tty_page:
1:      lodsb
        test    al, al
        jz      2f
        mov     ah, 0x0E
        mov     bl, 0x0E                # foreground for graphics modes
        push    si
        push    bx
        int     0x10
        pop     bx
        pop     si
        push    cs
        pop     ds
        jmp     1b
2:      ret

draw_gfx:
        # 16 colour blocks of 4x4 at (8 + 8c, 8)
        xor     bp, bp
1:      mov     di, 0                   # dy
2:      mov     si, 0                   # dx
3:      mov     cx, bp
        shl     cx, 3
        add     cx, 8
        add     cx, si
        mov     dx, 8
        add     dx, di
        mov     ax, bp
        mov     ah, 0x0C
        xor     bh, bh
        push    si
        push    di
        int     0x10
        pop     di
        pop     si
        inc     si
        cmp     si, 4
        jb      3b
        inc     di
        cmp     di, 4
        jb      2b
        inc     bp
        cmp     bp, 16
        jb      1b
        # one pixel per colour value 0-255 at y = 16
        xor     bp, bp
1:      mov     cx, bp
        add     cx, 8
        mov     dx, 16
        mov     ax, bp
        mov     ah, 0x0C
        xor     bh, bh
        int     0x10
        inc     bp
        cmp     bp, 256
        jb      1b
        # XOR diagonal
        xor     bp, bp
1:      mov     cx, bp
        add     cx, 10
        mov     dx, bp
        add     dx, 6
        mov     ax, 0x0C8F
        xor     bh, bh
        int     0x10
        inc     bp
        cmp     bp, 16
        jb      1b
        # read pixel (9, 9) and (12, 16)
        mov     ah, 0x0D
        xor     bh, bh
        mov     cx, 9
        mov     dx, 9
        int     0x10
        mov     [rd08], ax
        mov     ah, 0x0D
        xor     bh, bh
        mov     cx, 12
        mov     dx, 16
        int     0x10
        mov     [rd03], ax
        # our 8x8 / 8x14 / 8x16 font as INT 43h / 1Fh for the graphics text, set directly
        # (the frames then compare across BIOSes; no BIOS call involved)
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     cx, ds:[0x485]
        lea     ax, font16
        cmp     cl, 16
        je      1f
        lea     ax, font14
        cmp     cl, 14
        je      1f
        lea     ax, font8
1:      mov     ds:[0x43 * 4], ax
        mov     ds:[0x43 * 4 + 2], cs
        lea     ax, font8 + 0x400
        mov     ds:[0x1F * 4], ax
        mov     ds:[0x1F * 4 + 2], cs
        pop     ds
        # text: teletype at row 3, 09h at row 4
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0301
        int     0x10
        lea     si, txt_gfx
        call    tty
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0401
        int     0x10
        mov     ax, 0x0923
        mov     bx, 0x000C
        mov     cx, 3
        int     0x10
        mov     ah, 0x02
        xor     bh, bh
        mov     dx, 0x0405
        int     0x10
        mov     ax, 0x0941
        mov     bx, 0x008A              # XOR
        mov     cx, 2
        int     0x10
        # scroll rows 5-6 up by one
        mov     ax, 0x0601
        xor     bh, bh
        mov     cx, 0x0500
        mov     dx, 0x0614
        int     0x10
        push    cs
        pop     ds
        lea     si, msg_rd
        call    puts
        mov     ax, [rd08]
        call    hex16
        call    space
        mov     ax, [rd03]
        call    hex16
        jmp     nl

# ---------------------------------------------------------------- register dump
dump_regs:
        mov     dx, 0x3CC
        in      al, dx
        mov     [misc], al
        mov     word ptr [crtc], 0x3D4
        mov     word ptr [istat], 0x3DA
        test    al, 1
        jnz     1f
        mov     word ptr [crtc], 0x3B4
        mov     word ptr [istat], 0x3BA
1:      lea     si, msg_misc
        call    puts
        mov     al, [misc]
        call    hex8
        call    nl
        # sequencer 0-4
        mov     dx, 0x3C4
        mov     cx, 5
        lea     si, msg_seq
        call    dump_indexed
        # CRTC 0-18h
        mov     dx, [crtc]
        mov     cx, 0x19
        lea     si, msg_crtc
        call    dump_indexed
        # GC 0-8
        mov     dx, 0x3CE
        mov     cx, 9
        lea     si, msg_gc
        call    dump_indexed
        # attribute 0-14h
        lea     si, msg_attr
        call    puts
        xor     bx, bx
1:      mov     dx, [istat]
        in      al, dx
        mov     dx, 0x3C0
        mov     al, bl
        or      al, 0x20
        out     dx, al
        inc     dx
        in      al, dx
        call    hex8
        call    space
        inc     bx
        cmp     bx, 0x15
        jb      1b
        mov     dx, [istat]
        in      al, dx
        mov     dx, 0x3C0
        mov     al, 0x20
        out     dx, al
        call    nl
        # pel mask, DAC
        lea     si, msg_pel
        call    puts
        mov     dx, 0x3C6
        in      al, dx
        call    hex8
        call    nl
        mov     dx, 0x3C7
        xor     al, al
        out     dx, al
        mov     dx, 0x3C9
        lea     di, buf
        mov     cx, 768
1:      in      al, dx
        stosb
        loop    1b
        lea     si, msg_dac
        call    puts
        lea     si, buf
        mov     cx, 768
        call    hexbytes
        call    nl
        # ASVGA 0-10
        lea     si, msg_asvga
        call    puts
        xor     bx, bx
1:      mov     dx, 0x1CE
        mov     ax, bx
        out     dx, ax
        inc     dx
        in      ax, dx
        call    hex16
        call    space
        inc     bx
        cmp     bx, 11
        jb      1b
        call    nl
        # BDA
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     si, 0x449
        mov     di, offset buf
        push    es
        push    cs
        pop     es
        mov     cx, 0x1E
        rep movsb                       # 40:49-40:66
        mov     si, 0x484
        mov     cx, 7
        rep movsb                       # 40:84-40:8A
        mov     si, 0x4A8
        mov     cx, 4
        rep movsb                       # 40:A8
        mov     si, 0x410
        mov     cx, 2
        rep movsb                       # 40:10
        mov     si, 0x1F * 4
        mov     cx, 4
        rep movsb                       # INT 1Fh
        mov     si, 0x43 * 4
        mov     cx, 4
        rep movsb                       # INT 43h
        pop     es
        pop     ds
        lea     si, msg_bda
        call    puts
        lea     si, buf
        mov     cx, 0x1E
        call    hexbytes
        call    nl
        lea     si, msg_bda2
        call    puts
        lea     si, buf + 0x1E
        mov     cx, 7 + 4 + 2
        call    hexbytes
        call    nl
        lea     si, msg_vec
        call    puts
        lea     si, buf + 0x1E + 13
        mov     cx, 8
        call    hexbytes
        jmp     nl

# DX = index port, CX = count, SI = label: print registers 0..CX-1 (index restored)
dump_indexed:
        push    dx
        call    puts
        pop     dx
        in      al, dx
        mov     ah, al                  # current index
        push    ax
        xor     bx, bx
1:      mov     al, bl
        out     dx, al
        inc     dx
        in      al, dx
        dec     dx
        call    hex8
        call    space
        inc     bx
        cmp     bx, cx
        jb      1b
        pop     ax
        mov     al, ah
        out     dx, al
        jmp     nl

# ---------------------------------------------------------------- plane hashes
plane_hash:
        mov     dx, 0x3C4
        in      al, dx
        mov     [s_si], al
        mov     al, 4
        out     dx, al
        inc     dx
        in      al, dx
        mov     [s_s4], al
        or      al, 0x04                # odd/even off
        and     al, 0xF7                # chain-4 off
        out     dx, al
        mov     dx, 0x3CE
        in      al, dx
        mov     [s_gi], al
        mov     al, 5
        out     dx, al
        inc     dx
        in      al, dx
        mov     [s_g5], al
        and     al, 0xE4                # read mode 0, no odd/even
        out     dx, al
        dec     dx
        mov     al, 6
        out     dx, al
        inc     dx
        in      al, dx
        mov     [s_g6], al
        and     al, 0xF1
        or      al, 0x04                # A0000, 64 KB, no chain odd/even
        out     dx, al
        dec     dx
        mov     al, 4
        out     dx, al
        inc     dx
        in      al, dx
        mov     [s_g4], al
        lea     si, msg_plane
        call    puts
        xor     bx, bx
1:      mov     dx, 0x3CF               # GC index is 4
        mov     al, bl
        out     dx, al
        push    ds
        mov     ax, 0xA000
        mov     ds, ax
        xor     si, si
        xor     edx, edx
        mov     cx, 38400 / 4
2:      lodsd
        rol     edx, 5
        xor     edx, eax
        loop    2b
        pop     ds
        mov     eax, edx
        call    hex32
        call    space
        inc     bx
        cmp     bx, 4
        jb      1b
        call    nl
        # restore
        mov     dx, 0x3CE
        mov     ax, 0x0004
        mov     ah, [s_g4]
        out     dx, ax
        mov     al, 6
        mov     ah, [s_g6]
        out     dx, ax
        mov     al, 5
        mov     ah, [s_g5]
        out     dx, ax
        mov     al, [s_gi]
        out     dx, al
        mov     dx, 0x3C4
        mov     al, 4
        mov     ah, [s_s4]
        out     dx, ax
        mov     al, [s_si]
        out     dx, al
        ret

# hash of 1024 bytes at the returned ES:BP (font pointers)
fptr_hash:
        lea     si, msg_fptr
        call    puts
        push    ds
        mov     ds, [r_es]
        mov     si, cs:[r_bp]
        xor     edx, edx
        mov     cx, 256
1:      lodsd
        rol     edx, 5
        xor     edx, eax
        loop    1b
        pop     ds
        mov     eax, edx
        call    hex32
        jmp     nl

# ---------------------------------------------------------------- frame capture
shot:                                   # (cursor off while the frame is taken: it blinks)
        mov     dx, [crtc]
        mov     al, 0x0A
        out     dx, al
        inc     dx
        in      al, dx
        push    ax
        or      al, 0x20
        out     dx, al
        call    shot1
        pop     ax
        mov     dx, [crtc]
        inc     dx
        out     dx, al
        ret
shot1:
        lea     si, msg_shot
        call    puts
        mov     ax, [caseno]
        call    hex8
        call    nl
        cmp     byte ptr [plat], PLAT_SIM
        jne     shot_qemu
        mov     dx, 0x8889              # tb_vgabios.v: capture the next frame
        mov     al, byte ptr [caseno]
        or      al, 0x80
        out     dx, al
        mov     cx, 4                   # wait for 4 vertical retraces
        mov     dx, 0x3DA
        test    byte ptr [misc], 1
        jnz     1f
        mov     dx, 0x3BA
1:      in      al, dx
        test    al, 8
        jnz     1b
2:      in      al, dx
        test    al, 8
        jz      2b
        loop    1b
        ret
shot_qemu:                              # the harness needs a moment for screendump
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     bx, ds:[0x46C]
        add     bx, 9                   # ~0.5 s
1:      sti
        hlt
        mov     ax, ds:[0x46C]
        sub     ax, bx
        js      1b
        pop     ds
        ret

# ---------------------------------------------------------------- console
putc:   push    dx
        mov     dx, [cport]
        out     dx, al
        pop     dx
        ret
puts:   push    ax
1:      lodsb
        test    al, al
        jz      2f
        call    putc
        jmp     1b
2:      pop     ax
        ret
space:  push    ax
        mov     al, ' '
        call    putc
        pop     ax
        ret
nl:     push    ax
        mov     al, 10
        call    putc
        pop     ax
        ret
hex32:  push    eax
        shr     eax, 16
        call    hex16
        pop     eax
hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        push    ax
        shr     al, 4
        call    hexdig
        pop     ax
        call    hexdig
        pop     ax
        ret
hexdig: and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 'A' - '9' - 1
1:      jmp     putc
# SI = bytes, CX = count: hex without spaces
hexbytes:
1:      lodsb
        call    hex8
        loop    1b
        ret

# ---------------------------------------------------------------- data
        .section .rodata
msg_start: .asciz "VGADUMP 1\n"
msg_end:   .asciz "END\n"
msg_pass:  .asciz "PASS\n"
msg_case:  .asciz "CASE "
msg_ret:   .asciz "RET "
msg_rd:    .asciz "RD "
msg_misc:  .asciz "MISC "
msg_seq:   .asciz "SEQ "
msg_crtc:  .asciz "CRTC "
msg_gc:    .asciz "GC "
msg_attr:  .asciz "ATTR "
msg_pel:   .asciz "PEL "
msg_dac:   .asciz "DAC "
msg_asvga: .asciz "ASVGA "
msg_bda:   .asciz "BDA "
msg_bda2:  .asciz "BDA2 "
msg_vec:   .asciz "VEC "
msg_plane: .asciz "PLANE "
msg_buf:   .asciz "BUF "
msg_fptr:  .asciz "FPTR "
msg_shot:  .asciz "SHOT "
txt_fox:   .asciz "The quick brown fox jumps over the lazy dog 0123456789\r\n!@#$%^&*()_+{}|:<>?\r\n"
txt_wrap:  .asciz "wrap+scroll test 1234567890"
txt_str:   .ascii "INT 10h AH=13h string"
           .set txt_str_len, . - txt_str
txt_page:  .asciz "page one"
str_attr:  .byte 'A', 0x1F, 'B', 0x2E, 'C', 0x4D, 13, 0x07, 10, 0x07, 'D', 0x70
txt_gfx:   .asciz "VGA gfx 12345"

# palette tables for the 10xx cases
pal_regs:  .byte 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x14, 0x07, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x05
dac_blk:   .byte 63, 0, 0,  0, 63, 0,  0, 0, 63,  63, 63, 0,  21, 42, 63,  10, 20, 30

        .include "test/cases.inc"

        .p2align 4
font8:     .incbin "font8x8.bin"
font14:    .incbin "font8x14.bin"
font16:    .incbin "font8x16.bin"

        .bss
plat:   .space 1
        .p2align 1
cport:  .space 2
cur:    .space 2
caseno: .space 2
crtc:   .space 2
istat:  .space 2
misc:   .space 1
s_si:   .space 1
s_s4:   .space 1
s_gi:   .space 1
s_g4:   .space 1
s_g5:   .space 1
s_g6:   .space 1
        .p2align 1
r_ax:   .space 2
r_bx:   .space 2
r_cx:   .space 2
r_dx:   .space 2
r_es:   .space 2
r_di:   .space 2
r_bp:   .space 2
rd08:   .space 2
rd03:   .space 2
rd03c:  .space 2
buf:    .space 1024
rbuf:   .space 64
sbuf:   .space 2048
