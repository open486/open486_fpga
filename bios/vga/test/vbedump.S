# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# vbedump: VBE test payload (docs/VGA_BIOS_IMPL.md 3.5) - the vgadump harness, VBE functions instead.
#
# Runs at 1000:0000 like vgadump (rom_wrap.S with VBEDUMP=1 in simulation, boot.S in QEMU), BL = platform
# (1 = pc_soc simulation: console port 0x8888; 2 = QEMU: port 0xE9), in real mode. Lines:
#   T name                              a test
#   R ax bx cx dx                       the registers an INT 10h call returned
#   H off bytes                         a returned buffer (hex)
#   S off string / L modes              a 4F00h string / the mode list it points at
#   A r0 .. r10                         ASVGA registers 0-10
#   D m49 b9 ba                         BDA: 40:49h, 40:B9h, 40:BAh (word)
#   C value                             OR of dwords sampled every 4 KB over 2 MB (0: cleared)
#   W a b                               dwords read through the linear framebuffer after writes through the window
#   SHOT nn                             a frame is captured (the pattern just drawn)
# The framebuffer (E0000000h) is reached through a flat ES / FS (unreal mode, set up here).

        .intel_syntax noprefix
        .code16
        .arch i486

        .set PLAT_SIM, 1
        .set PLAT_QEMU, 2
        .set LFB, 0xE0000000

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
        sti
1:      in      al, 0x92                # A20 on (the framebuffer's second megabyte)
        or      al, 2
        and     al, 0xFE
        out     0x92, al
        call    unreal
        lea     si, msg_start
        call    puts

        # ---- 4F00h, a VBE 2.0 caller
        lea     si, t_info2
        call    title
        call    fill_buf
        mov     dword ptr [buf], 0x32454256
        mov     ax, 0x4F00
        lea     di, buf
        call    v10
        lea     si, buf
        mov     cx, 0x22
        call    hdump
        call    info_strings
        # ---- 4F00h, a VBE 1.x caller
        lea     si, t_info1
        call    title
        call    fill_buf
        mov     ax, 0x4F00
        lea     di, buf
        call    v10
        lea     si, buf
        mov     cx, 0x14
        call    hdump
        mov     bx, 0x06
        call    str_at
        call    list_at

        # ---- 4F01h for our modes and some others
        lea     si, modes_q
1:      lodsw
        cmp     ax, 0xFFFF
        je      2f
        push    si
        mov     [mode], ax
        lea     si, t_minfo
        call    title_mode
        call    fill_buf
        mov     ax, 0x4F01
        mov     cx, [mode]
        lea     di, buf
        call    v10
        cmp     word ptr [r_ax], 0x004F
        jne     3f
        lea     si, buf
        mov     cx, 0x42
        call    hdump
3:      pop     si
        jmp     1b

        # ---- 4F02h each mode: registers, BDA, clear, a pattern, the queries
2:      lea     si, modes_ours
4:      lodsw
        cmp     ax, 0xFFFF
        je      5f
        push    si
        mov     [mode], ax
        call    dirty
        lea     si, t_set
        call    title_mode
        mov     ax, 0x4F02
        mov     bx, [mode]
        or      bh, 0x40
        call    v10
        call    dump_asvga
        mov     ax, 0x4F03
        call    v10
        call    dump_bda
        call    clr_check
        call    pattern
        call    shot
        mov     ax, 0x4F06
        mov     bl, 1
        call    v10
        mov     ax, 0x4F07
        mov     bl, 1
        call    v10
        mov     ax, 0x4F08
        mov     bl, 1
        call    v10
        pop     si
        jmp     4b

        # ---- 4F02h without the LFB bit: the bank window (H1)
5:      lea     si, t_nolfb
        call    title
        mov     word ptr [mode], 0x101
        call    dirty
        mov     ax, 0x4F02
        mov     bx, 0x0101
        call    v10
        call    clr_check
        call    dump_asvga
        mov     ax, 0x4F05              # bank 3: A000:0000 / A000:FFFC -> LFB + 30000h / 3FFFCh
        xor     bx, bx
        mov     dx, 3
        call    v10
        push    es
        mov     ax, 0xA000
        mov     es, ax
        mov     dword ptr es:[0], 0x11223344
        mov     dword ptr es:[0xFFFC], 0x55667788
        pop     es
        mov     ax, 0x4F05
        mov     bx, 0x0100
        call    v10
        mov     edi, LFB + 0x30000
        call    win_check
        mov     ax, 0x4F01              # the far-call window function from the mode information: bank 5
        mov     cx, 0x101
        lea     di, buf
        call    v10
        mov     eax, [buf + 0x0C]
        mov     [winfn], eax
        xor     bx, bx
        mov     dx, 5
        call    dword ptr [winfn]
        push    es
        mov     ax, 0xA000
        mov     es, ax
        mov     dword ptr es:[0], 0x99AABBCC
        mov     dword ptr es:[0xFFFC], 0xDDEEFF00
        pop     es
        mov     edi, LFB + 0x50000
        call    win_check
        mov     ax, 0x4F07              # display start at the retrace (H2: the SVGA's)
        mov     bl, 0x80
        xor     cx, cx
        mov     dx, 1
        call    v10
        mov     ax, 0x4F02              # the LFB mode: no window (4F05h fails)
        mov     bx, 0x4101
        call    v10
        mov     ax, 0x4F05
        xor     bx, bx
        mov     dx, 1
        call    v10
        call    dump_asvga
        lea     si, t_keep
        call    title
        mov     ax, 0x4F02
        mov     bx, 0x4101
        call    v10
        mov     word ptr [mode], 0x101
        call    dirty
        mov     ax, 0x4F02
        mov     bx, 0xC101
        call    v10
        call    clr_check
        call    dump_bda

        # ---- 4F06h: logical width
        lea     si, t_scan
        call    title
        mov     ax, 0x4F02
        mov     bx, 0x4101
        call    v10
        mov     ax, 0x4F06
        mov     bl, 0
        mov     cx, 1000
        call    v10
        mov     ax, 0x4F06
        mov     bl, 2
        mov     cx, 1280
        call    v10
        mov     ax, 0x4F06
        mov     bl, 3
        call    v10
        mov     ax, 0x4F06
        mov     bl, 1
        call    v10
        mov     ax, 0x4F06
        mov     bl, 0
        mov     cx, 0x7000              # too wide for the memory: fails
        call    v10
        call    dump_asvga

        # ---- 4F07h: display start (640 bytes per line again)
        lea     si, t_start
        call    title
        mov     ax, 0x4F06
        mov     bl, 0
        mov     cx, 640
        call    v10
        mov     word ptr [mode], 0x101
        call    pattern
        mov     ax, 0x4F07
        mov     bl, 0
        xor     cx, cx
        mov     dx, 100
        call    v10
        mov     ax, 0x4F07
        mov     bl, 1
        call    v10
        call    shot
        mov     ax, 0x4F07
        mov     bl, 0x80
        mov     cx, 8
        xor     dx, dx
        call    v10
        mov     ax, 0x4F07
        mov     bl, 1
        call    v10
        call    dump_asvga

        # ---- 4F08h / 4F09h: DAC width and palette
        lea     si, t_dac
        call    title
        mov     ax, 0x4F08
        mov     bx, 0x0800
        call    v10
        mov     ax, 0x4F08
        mov     bl, 1
        call    v10
        mov     ax, 0x4F09
        mov     bl, 0
        mov     cx, 4
        mov     dx, 16
        lea     di, pal8
        call    v10
        call    fill_buf
        mov     ax, 0x4F09
        mov     bl, 1
        mov     cx, 4
        mov     dx, 16
        lea     di, buf
        call    v10
        lea     si, buf                 # 8-bit read-back (H3; without it 024Fh and the fill pattern)
        mov     cx, 16
        call    hdump
        call    shot                    # entries 16-19 at 8 bits
        mov     ax, 0x4F08
        mov     bx, 0x0600
        call    v10
        mov     ax, 0x4F09
        mov     bl, 0x80
        mov     cx, 4
        mov     dx, 16
        lea     di, pal6
        call    v10
        call    fill_buf
        mov     ax, 0x4F09
        mov     bl, 1
        mov     cx, 4
        mov     dx, 16
        lea     di, buf
        call    v10
        lea     si, buf
        mov     cx, 16
        call    hdump
        mov     ax, 0x4F09
        mov     bl, 0
        mov     cx, 2
        mov     dx, 255                 # past entry 255: fails
        lea     di, pal6
        call    v10
        call    dump_asvga

        # ---- 4F04h: save in mode 111h, mode 03h, restore
        lea     si, t_state
        call    title
        mov     ax, 0x4F02
        mov     bx, 0x4111
        call    v10
        mov     ax, 0x4F04
        mov     dl, 0
        mov     cx, 0x000F
        call    v10
        mov     ax, 0x4F04
        mov     dl, 1
        mov     cx, 0x000F
        lea     bx, sbuf
        call    v10
        mov     ax, 0x4F02
        mov     bx, 0x0003
        call    v10
        mov     ax, 0x4F04
        mov     dl, 2
        mov     cx, 0x000F
        lea     bx, sbuf
        call    v10
        mov     ax, 0x4F03
        call    v10
        call    dump_asvga
        call    dump_bda

        # ---- the rest: no window, no protected-mode interface, not a VBE function
        lea     si, t_misc
        call    title
        mov     ax, 0x4F05
        xor     bx, bx
        xor     dx, dx
        call    v10
        mov     ax, 0x4F0A
        xor     bx, bx
        call    v10
        mov     ax, 0x4F0B
        call    v10
        mov     ax, 0x4F01              # 4F01h with a mode number's flag bits: the mode number counts
        mov     cx, 0x4101
        lea     di, buf
        call    v10

        # ---- back to a standard mode through 4F02h
        lea     si, t_std
        call    title
        mov     ax, 0x4F02
        mov     bx, 0x0003
        call    v10
        mov     ax, 0x4F03
        call    v10
        call    dump_asvga
        call    dump_bda
        mov     ax, 0x0F00
        call    v10

        lea     si, msg_end
        call    puts
        lea     si, msg_pass
        call    puts
        cmp     byte ptr [plat], PLAT_SIM
        jne     1f
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
1:      cli
        hlt
        jmp     1b

# ---------------------------------------------------------------- calls
# INT 10h with AX, BX, CX, DX, ES:DI (ES = ours); prints R ax bx cx dx
v10:    push    es
        push    ds
        pop     es
        int     0x10
        pop     es
        push    ds
        push    cs
        pop     ds
        mov     [r_ax], ax
        mov     [r_bx], bx
        mov     [r_cx], cx
        mov     [r_dx], dx
        pop     ds
        push    si
        lea     si, msg_r
        call    puts
        lea     si, r_ax
        mov     cx, 4
1:      lodsw
        call    space
        call    hex16
        loop    1b
        call    nl
        pop     si
        ret

title:  push    si
        lea     si, msg_t
        call    puts
        pop     si
        call    puts
        jmp     nl
title_mode:
        push    si
        lea     si, msg_t
        call    puts
        pop     si
        call    puts
        call    space
        mov     ax, [mode]
        call    hex16
        jmp     nl

fill_buf:                               # buf := 55h (512 bytes)
        push    di
        push    es
        push    ds
        pop     es
        lea     di, buf
        mov     cx, 256
        mov     ax, 0x5555
        rep stosw
        pop     es
        pop     di
        ret

# H off bytes for CX bytes at SI (32 per line)
hdump:  xor     bx, bx
1:      push    si
        lea     si, msg_h
        call    puts
        pop     si
        mov     ax, bx
        call    hex16
        call    space
        mov     dx, 32
2:      lodsb
        call    hex8
        inc     bx
        dec     cx
        jz      3f
        dec     dx
        jnz     2b
        call    nl
        jmp     1b
3:      jmp     nl

# S off string for the far pointer at buf + BX
str_at: push    si
        lea     si, msg_s
        call    puts
        mov     ax, bx
        call    hex8
        call    space
        push    ds
        lds     si, [buf + bx]
        mov     cx, 64
1:      lodsb
        test    al, al
        jz      2f
        call    putc
        loop    1b
2:      pop     ds
        call    nl
        pop     si
        ret
# L modes from the far pointer at buf + 0Eh (up to 64)
list_at:
        lea     si, msg_l
        call    puts
        push    ds
        lds     si, [buf + 0x0E]
        mov     cx, 64
1:      lodsw
        call    space
        call    hex16
        cmp     ax, 0xFFFF
        je      2f
        loop    1b
2:      pop     ds
        jmp     nl
info_strings:
        mov     bx, 0x06
        call    str_at
        mov     bx, 0x16
        call    str_at
        mov     bx, 0x1A
        call    str_at
        mov     bx, 0x1E
        call    str_at
        jmp     list_at

dump_asvga:
        lea     si, msg_a
        call    puts
        xor     bx, bx
1:      mov     dx, 0x1CE
        mov     ax, bx
        out     dx, ax
        inc     dx
        in      ax, dx
        call    space
        call    hex16
        inc     bx
        cmp     bx, 10
        jbe     1b
        jmp     nl

dump_bda:
        lea     si, msg_d
        call    puts
        push    es
        mov     ax, 0x40
        mov     es, ax
        mov     al, es:[0x49]
        call    hex8
        call    space
        mov     al, es:[0xB9]
        call    hex8
        call    space
        mov     ax, es:[0xBA]
        call    hex16
        pop     es
        jmp     nl

# ---------------------------------------------------------------- framebuffer
# flat ES and FS (unreal mode); ES is set back to our segment afterwards (the 4 GB limit stays)
unreal: pushf
        cli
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
        mov     es, bx
        mov     fs, bx
        and     al, 0xFE
        mov     cr0, eax
        jmp     2f
2:      xor     ax, ax
        mov     fs, ax
        mov     ax, cs
        mov     es, ax
        popf
        ret

# A5A5A5A5h every 4 KB over 2 MB (the board's video memory): what a mode set must clear
dirty:  mov     edi, LFB
        mov     cx, 512
        mov     eax, 0xA5A5A5A5
1:      mov     fs:[edi], eax
        add     edi, 4096
        loop    1b
        ret

# C: the OR of the dwords every 4 KB over 2 MB - all of the board's video memory, not only the frame (programs that
# flip pages with 4F07h expect the other pages blank too)
clr_check:
        mov     ecx, 512
        mov     edi, LFB
        xor     edx, edx
1:      or      edx, fs:[edi]
        add     edi, 4096
        loop    1b
        lea     si, msg_c
        call    puts
        mov     eax, edx
        call    hex32
        jmp     nl

# W: the dwords at EDI and EDI + FFFCh through the linear framebuffer
win_check:
        lea     si, msg_w
        call    puts
        mov     eax, fs:[edi]
        call    hex32
        call    space
        mov     eax, fs:[edi + 0xFFFC]
        call    hex32
        jmp     nl

# ECX = bytes per frame of [mode]; ESI = bytes per line; EBX = lines
frame_bytes:
        mov     ax, [mode]
        lea     si, mdims
1:      cmp     [si], ax
        je      2f
        add     si, 8
        jmp     1b
2:      movzx   ecx, word ptr [si + 2]
        movzx   eax, byte ptr [si + 6]
        imul    ecx, eax
        movzx   ebx, word ptr [si + 4]
        mov     esi, ecx
        imul    ecx, ebx
        ret

# pattern: line y = colour (y / 2) (8 bpp: palette index; 16 bpp: (y / 2) * 0x0841 + x-band bit), 8-pixel white
# frame edge columns - written row by row with 32-bit stores
pattern:
        call    frame_bytes             # ESI = bytes per line, EBX = lines
        push    es
        xor     ax, ax
        mov     es, ax
        mov     edi, LFB
        xor     edx, edx                # EDX = line
1:      mov     eax, edx
        shr     eax, 1
        cmp     esi, 1024               # (16 bpp lines are 1280 / 1600 / 2048 bytes; 8 bpp at most 1024)
        ja      2f
        mov     ah, al                  # 8 bpp: 4 pixels of index y / 2
        mov     ecx, eax
        shl     ecx, 16
        mov     cx, ax
        mov     eax, ecx
        jmp     3f
2:      and     eax, 0x1F               # 16 bpp: grey-ish 5:6:5 ramp
        imul    eax, eax, 0x0841
        mov     ecx, eax
        shl     ecx, 16
        mov     cx, ax
        mov     eax, ecx
3:      mov     ecx, esi
        shr     ecx, 2
        .byte   0x67
        rep stosd
        mov     dword ptr es:[edi - 4], 0xFFFFFFFF      # right edge
        mov     ecx, esi
        neg     ecx
        mov     dword ptr es:[edi + ecx], 0xFFFFFFFF    # left edge
        inc     edx
        cmp     edx, ebx
        jb      1b
        pop     es
        ret

# a frame capture (vgadump's): simulation - port 8889h, then 4 retraces; QEMU - the harness's screendump
shot:   push    si
        lea     si, msg_shot
        call    puts
        mov     al, [shotno]
        call    hex8
        call    nl
        pop     si
        inc     byte ptr [shotno]
        cmp     byte ptr [plat], PLAT_SIM
        jne     shot_qemu
        mov     dx, 0x8889
        mov     al, [shotno]
        dec     al
        or      al, 0x80
        out     dx, al
        mov     cx, 4
        mov     dx, 0x3DA
1:      in      al, dx
        test    al, 8
        jnz     1b
2:      in      al, dx
        test    al, 8
        jz      2b
        loop    1b
        ret
shot_qemu:
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     bx, ds:[0x46C]
        add     bx, 9
1:      sti
        hlt
        mov     ax, ds:[0x46C]
        sub     ax, bx
        js      1b
        pop     ds
        ret

# ---------------------------------------------------------------- console (vgadump's)
putc:   push    dx
        mov     dx, cs:[cport]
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

# ---------------------------------------------------------------- data
        .section .rodata
        .p2align 3
gdt:    .quad   0
        .byte   0xFF, 0xFF, 0x00, 0x00, 0x00, 0x93, 0x8F, 0x00
modes_q:    .word 0x101, 0x103, 0x105, 0x111, 0x114, 0x117, 0x100, 0x112, 0x1FF, 0xFFFF
modes_ours: .word 0x101, 0x103, 0x105, 0x111, 0x114, 0x117, 0xFFFF
mdims:  .word   0x101, 640, 480
        .byte   1, 0
        .word   0x103, 800, 600
        .byte   1, 0
        .word   0x105, 1024, 768
        .byte   1, 0
        .word   0x111, 640, 480
        .byte   2, 0
        .word   0x114, 800, 600
        .byte   2, 0
        .word   0x117, 1024, 768
        .byte   2, 0
pal8:   .byte   0x00, 0x00, 0xFF, 0, 0x00, 0xFF, 0x00, 0, 0xFF, 0x00, 0x00, 0, 0x80, 0xC0, 0xFF, 0
pal6:   .byte   0x00, 0x00, 0x3F, 0, 0x00, 0x3F, 0x00, 0, 0x3F, 0x00, 0x00, 0, 0x20, 0x30, 0x3F, 0
msg_start: .asciz "VBEDUMP 1\n"
msg_end:   .asciz "END\n"
msg_pass:  .asciz "PASS\n"
msg_t:     .asciz "T "
msg_r:     .asciz "R"
msg_h:     .asciz "H "
msg_s:     .asciz "S "
msg_l:     .asciz "L"
msg_a:     .asciz "A"
msg_d:     .asciz "D "
msg_c:     .asciz "C "
msg_w:     .asciz "W "
msg_shot:  .asciz "SHOT "
t_info2:   .asciz "info-vbe2"
t_info1:   .asciz "info-vbe1"
t_minfo:   .asciz "modeinfo"
t_set:     .asciz "set"
t_nolfb:   .asciz "window"
t_keep:    .asciz "set-keep"
t_scan:    .asciz "scanline"
t_start:   .asciz "start"
t_dac:     .asciz "dac"
t_state:   .asciz "state"
t_misc:    .asciz "misc"
t_std:     .asciz "std"

        .data
        .p2align 1
gdtr:   .word   15
        .long   0

        .bss
plat:   .space 1
shotno: .space 1
        .p2align 1
cport:  .space 2
mode:   .space 2
winfn:  .space 4
r_ax:   .space 2
r_bx:   .space 2
r_cx:   .space 2
r_dx:   .space 2
        .p2align 4
buf:    .space 512
sbuf:   .space 2048
