# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# VBE 2.0 over ASVGA (docs/VGA_BIOS_IMPL.md 2.8, milestone M4): 4F00h-4F0Ah, linear framebuffer only.
#
# The modes are what svga_scanout shows (tables/vbe.S): 640x480, 800x600, 1024x768 at 8 and 16 (5:6:5) bits per
# pixel, the linear framebuffer at E0000000h, and window A at A0000h (64 KB, granularity 64 KB) - the hardware's bank
# window (H1: ASVGA enabled without its LFB bit). A mode set with BX bit 14 turns the window off (ENABLE bit 6: our
# Windows driver's setting too), without it the window is on; the linear framebuffer works either way. 3DAh shows
# the SVGA's retrace while a mode is on (H2): 4F07h / 4F09h BL=80h wait for it. In 8-bit DAC mode 4F09h get reads
# the 8-bit values back where the hardware can (H3: ASVGA register 28h bit 2) and answers 024Fh where it cannot.
#
# A VBE mode set leaves the standard VGA in mode 13h (memory kept): its DAC writes are what the scanout's palette
# snoops, and its retrace is the one 3DAh shows. 40:49h then says 13h; 40:B9h bit 0 and 40:BAh hold the VBE mode.
# All of video memory is cleared by the BIOS (ASVGA does not clear), bank by bank through the window - the same in
# real and in V86 mode.
#
# Handlers run as the others (int10.S): DS = 40h, BP = the caller's frame, the caller's registers otherwise.
# The caller's 32-bit registers keep their upper halves (vbe_entry), as 32-bit callers may expect.

        .set VBE_SWREV, 0x0002          # OemSoftwareRev (BCD major.minor: the BIOS version, Makefile VERSION)

vbe_entry:
        cmp     al, 0x0A
        ja      9f                      # not a VBE function: AX as the caller left it (AL != 4Fh)
        push    eax
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    edi
        mov     word ptr [bp + F_AX], 0x014F    # failed, unless the function says otherwise
        movzx   si, al
        shl     si, 1
        call    word ptr cs:[vbe_table + si]
        pop     edi
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
9:      ret

vbe_ok: mov     word ptr [bp + F_AX], 0x004F
        ret
vbe_badmode:                            # invalid in the current video mode
        mov     word ptr [bp + F_AX], 0x034F
        ret
vbe_nothw:                              # not supported in this hardware configuration
        mov     word ptr [bp + F_AX], 0x024F
        ret
vbe_fail:
        ret

# ---------------------------------------------------------------- helpers
# ASVGA register CX := AX. Preserves all.
asvga_set:
        push    dx
        push    ax
        mov     dx, P_ASVGA_I
        mov     ax, cx
        out     dx, ax
        inc     dx
        pop     ax
        out     dx, ax
        pop     dx
        ret

# AX := ASVGA register CX. Preserves the others.
asvga_get:
        push    dx
        mov     dx, P_ASVGA_I
        mov     ax, cx
        out     dx, ax
        inc     dx
        in      ax, dx
        pop     dx
        ret

# CF clear if ASVGA is there (ID B0C0h-B0C5h). Clobbers AX.
vbe_present:
        push    cx
        xor     cx, cx
        call    asvga_get
        pop     cx
        sub     ax, 0xB0C0
        cmp     ax, 6
        cmc
        ret

# EAX = video memory in bytes (ASVGA VIDEO_MEMORY_64K).
vbe_vram:
        push    cx
        mov     cx, 10
        call    asvga_get
        pop     cx
        movzx   eax, ax
        shl     eax, 16
        ret

# EAX := min(EAX, FFFFh)
vbe_cap16:
        cmp     eax, 0xFFFF
        jbe     1f
        mov     eax, 0xFFFF
1:      ret

# CX = mode (bits 0-8) -> CS:SI = its entry in vbe_modes; CF if it is not one of ours.
vbe_find:
        push    cx
        and     cx, 0x1FF
        lea     si, vbe_modes
1:      cmp     word ptr cs:[si], 0xFFFF
        je      8f
        cmp     cs:[si], cx
        je      9f
        add     si, 8
        jmp     1b
8:      stc
9:      pop     cx
        ret

# CF clear if ASVGA's XRES / YRES / BPP are those of the entry at CS:SI. Preserves all.
vbe_match:
        push    ax
        push    cx
        mov     cx, 1
        call    asvga_get
        cmp     ax, cs:[si + 2]
        jne     8f
        inc     cx
        call    asvga_get
        cmp     ax, cs:[si + 4]
        jne     8f
        inc     cx
        call    asvga_get
        cmp     al, cs:[si + 6]
        jne     8f
        clc
        jmp     9f
8:      stc
9:      pop     cx
        pop     ax
        ret

# CF set if no ASVGA mode is on; else ESI = bytes per pixel. Clobbers AX, CX.
vbe_active:
        mov     cx, 4
        call    asvga_get
        test    al, 1
        jz      8f
        mov     cx, 3
        call    asvga_get
        movzx   esi, al
        add     si, 7
        shr     si, 3
        clc
        ret
8:      stc
        ret

# wait for the start of a vertical retrace (the standard VGA's: 3DAh bit 3), at most ~65536 reads per edge
vbe_retrace:
        push    ax
        push    cx
        push    dx
        mov     dx, 0x3DA
        xor     cx, cx
1:      in      al, dx
        test    al, 8
        loopnz  1b
        xor     cx, cx
2:      in      al, dx
        test    al, 8
        loopz   2b
        pop     dx
        pop     cx
        pop     ax
        ret

# ---------------------------------------------------------------- 4F00h: controller information
vbe_info:                               # ES:DI = VbeInfoBlock
        call    vbe_present
        jc      vbe_fail
        xor     dx, dx                  # DX = 1: a VBE 2.0 caller ("VBE2" at ES:DI, 512 bytes)
        cmp     dword ptr es:[di], 0x32454256
        jne     1f
        inc     dx
1:      push    di
        mov     cx, 128
        test    dx, dx
        jz      2f
        shl     cx, 1
2:      xor     ax, ax
        rep stosw
        pop     di
        mov     dword ptr es:[di], 0x41534556   # "VESA"
        mov     word ptr es:[di + 0x04], 0x0200
        mov     byte ptr es:[di + 0x0A], 3      # DAC switchable to 8 bits, not VGA compatible
        mov     cx, 10
        call    asvga_get
        mov     es:[di + 0x12], ax              # TotalMemory (64 KB units)
        test    dx, dx
        jnz     3f
        # VBE 1.x caller: the string and the mode list in the ROM
        mov     word ptr es:[di + 0x06], offset vbe_s_oem
        mov     word ptr es:[di + 0x08], cs
        mov     word ptr es:[di + 0x0E], offset vbe_modelist
        mov     word ptr es:[di + 0x10], cs
        jmp     vbe_ok
3:      # VBE 2.0: the mode list in the reserved area (+22h), the strings in OemData (+100h)
        mov     word ptr es:[di + 0x14], VBE_SWREV
        lea     ax, [di + 0x22]
        mov     es:[di + 0x0E], ax
        mov     word ptr es:[di + 0x10], es
        lea     si, vbe_modelist
        lea     bx, [di + 0x22]
        mov     cx, (vbe_modelist_end - vbe_modelist) / 2
4:      mov     ax, cs:[si]
        mov     es:[bx], ax
        add     si, 2
        add     bx, 2
        loop    4b
        lea     bx, [di + 0x100]        # BX = where the next string goes
        lea     si, vbe_s_oem
        mov     ax, 0x06
        call    vbe_str
        lea     si, vbe_s_vendor
        mov     ax, 0x16
        call    vbe_str
        lea     si, vbe_s_product
        mov     ax, 0x1A
        call    vbe_str
        lea     si, vbe_s_rev
        mov     ax, 0x1E
        call    vbe_str
        jmp     vbe_ok

# the string at CS:SI -> ES:BX, its far pointer -> ES:[DI + AX]; BX advances past it
vbe_str:
        push    di
        add     di, ax
        mov     es:[di], bx
        mov     word ptr es:[di + 2], es
        pop     di
1:      mov     al, cs:[si]
        inc     si
        mov     es:[bx], al
        inc     bx
        test    al, al
        jnz     1b
        ret

# ---------------------------------------------------------------- 4F01h: mode information
vbe_modeinfo:                           # CX = mode, ES:DI = ModeInfoBlock (256 bytes)
        call    vbe_find
        jc      vbe_fail
        push    di
        mov     cx, 128
        xor     ax, ax
        rep stosw
        pop     di
        # supported, optional information, colour, graphics, not VGA compatible, windowed memory, LFB
        mov     word ptr es:[di], 0x00BB
        mov     byte ptr es:[di + 0x02], 0x07   # window A: exists, readable, writable (no window B)
        mov     word ptr es:[di + 0x04], 64     # granularity and size: 64 KB
        mov     word ptr es:[di + 0x06], 64
        mov     word ptr es:[di + 0x08], 0xA000
        mov     word ptr es:[di + 0x0C], offset vbe_winfunc
        mov     word ptr es:[di + 0x0E], cs
        mov     ax, cs:[si + 2]
        mov     es:[di + 0x12], ax      # XResolution
        movzx   bx, byte ptr cs:[si + 7]
        mul     bx
        mov     es:[di + 0x10], ax      # BytesPerScanLine
        mov     es:[di + 0x32], ax      # LinBytesPerScanLine (VBE 3.0 field, harmless)
        movzx   ecx, ax
        movzx   eax, word ptr cs:[si + 4]
        mov     es:[di + 0x14], ax      # YResolution
        imul    ecx, eax                # ECX = bytes per frame
        mov     word ptr es:[di + 0x16], 0x1008 # character cell 8 x 16
        mov     byte ptr es:[di + 0x18], 1      # planes
        mov     al, cs:[si + 6]
        mov     es:[di + 0x19], al      # BitsPerPixel
        mov     byte ptr es:[di + 0x1A], 1      # banks
        mov     byte ptr es:[di + 0x1B], 4      # packed pixel
        mov     byte ptr es:[di + 0x1E], 1      # (reserved: 1)
        call    vbe_vram
        xor     edx, edx
        div     ecx
        dec     eax                     # NumberOfImagePages: the frames that fit, less the visible one
        cmp     eax, 255
        jbe     1f
        mov     al, 255
1:      mov     es:[di + 0x1D], al
        mov     es:[di + 0x34], al      # Bnk / LinNumberOfImagePages (VBE 3.0)
        mov     es:[di + 0x35], al
        cmp     byte ptr cs:[si + 6], 16
        jne     2f
        mov     byte ptr es:[di + 0x1B], 6      # direct colour, 5:6:5
        mov     dword ptr es:[di + 0x1F], 0x05060B05    # red 5 at 11, green 6 at 5
        mov     word ptr es:[di + 0x23], 0x0005         # blue 5 at 0
        mov     dword ptr es:[di + 0x36], 0x05060B05    # (VBE 3.0 linear masks: the same)
        mov     word ptr es:[di + 0x3A], 0x0005
2:      mov     dword ptr es:[di + 0x28], 0xE0000000    # PhysBasePtr
        jmp     vbe_ok

# ---------------------------------------------------------------- 4F02h: set mode
vbe_setmode:                            # BX = mode, bit 14 linear framebuffer, bit 15 keep memory
        mov     cx, bx
        and     cx, 0x1FF
        cmp     cx, 0x100
        jae     1f
        mov     al, cl                  # a standard mode: as AH=00h
        test    bh, 0x80
        jz      2f
        or      al, 0x80
2:      call    set_mode
        jc      vbe_fail
        jmp     vbe_ok
1:      call    vbe_find
        jc      vbe_fail
        call    vbe_present
        jc      vbe_fail
        push    si
        mov     al, 0x93                # the standard VGA as in mode 13h (its DAC and retrace), memory kept
        call    set_mode
        pop     si
        mov     bx, [bp + F_BX]
        and     byte ptr [B_INFO], 0x7F
        test    bh, 0x80
        jz      3f
        or      byte ptr [B_INFO], 0x80
3:      call    vbe_program             # (the window on)
        test    bh, 0x80
        jnz     4f
        call    vbe_vram                # clear all of video memory, not only the visible frame: programs that
        mov     ecx, eax                # flip pages (4F07h) expect the other pages blank too, as on a real card
        call    vbe_clear
4:      mov     bx, [bp + F_BX]
        test    bh, 0x40                # BX bit 14: the linear framebuffer, the window off
        jz      5f
        mov     cx, 4
        mov     ax, 0x00C1
        call    asvga_set
5:      mov     byte ptr [B_VBEFLAG], 1
        mov     bx, [bp + F_BX]
        and     bx, 0xC1FF
        mov     [B_VBEMODE], bx
        jmp     vbe_ok

# ASVGA := the mode at CS:SI (the order of ARTYSVGA.DRV's set_mode): off, the mode, virtual size, bank and
# offsets 0, then on with the bank window (LFB bit clear), no clearing by the hardware, the DAC at 6 bits (VBE: a
# mode set resets it). Preserves BX, SI.
vbe_program:
        push    bx
        mov     cx, 4
        xor     ax, ax
        call    asvga_set
        mov     cx, 1
        mov     ax, cs:[si + 2]
        call    asvga_set
        mov     cx, 2
        mov     ax, cs:[si + 4]
        call    asvga_set
        mov     cx, 3
        movzx   ax, byte ptr cs:[si + 6]
        call    asvga_set
        mov     cx, 6                   # VIRT_WIDTH = XRES
        mov     ax, cs:[si + 2]
        call    asvga_set
        movzx   ebx, word ptr cs:[si + 2]       # VIRT_HEIGHT = all the memory
        movzx   eax, byte ptr cs:[si + 7]
        imul    ebx, eax
        call    vbe_vram
        xor     edx, edx
        div     ebx
        call    vbe_cap16
        mov     cx, 7
        call    asvga_set
        xor     ax, ax
        mov     cx, 5
        call    asvga_set
        mov     cx, 8
        call    asvga_set
        mov     cx, 9
        call    asvga_set
        mov     cx, 4
        mov     ax, 0x0081
        call    asvga_set
        pop     bx
        ret

# clear ECX bytes (a multiple of 4) of the framebuffer from its start, 64 KB per bank through the window (on); the
# bank is 0 afterwards
vbe_clear:
        push    es
        mov     ax, 0xA000
        mov     es, ax
        xor     dx, dx                  # DX = bank
1:      mov     ax, dx
        push    cx
        mov     cx, 5
        call    asvga_set
        pop     cx
        mov     ebx, 0x10000            # this bank: min(ECX, 64 KB)
        cmp     ecx, ebx
        jae     2f
        mov     ebx, ecx
2:      sub     ecx, ebx
        push    ecx
        mov     ecx, ebx
        shr     ecx, 2
        xor     di, di
        xor     eax, eax
        rep stosd
        pop     ecx
        inc     dx
        test    ecx, ecx
        jnz     1b
        xor     ax, ax
        mov     cx, 5
        call    asvga_set
        pop     es
        ret

# ---------------------------------------------------------------- 4F03h: current mode
vbe_getmode:
        mov     cx, 4
        call    asvga_get
        test    al, 1
        jz      5f                      # ASVGA off: the standard mode
        mov     dx, ax                  # DX = ENABLE
        test    byte ptr [B_VBEFLAG], 1
        jz      2f
        mov     cx, [B_VBEMODE]         # ours, if ASVGA still shows it
        call    vbe_find
        jc      2f
        call    vbe_match
        jc      2f
        mov     bx, [B_VBEMODE]
        jmp     8f
2:      lea     si, vbe_modes           # else (a program set ASVGA itself): from the registers
3:      cmp     word ptr cs:[si], 0xFFFF
        je      5f
        call    vbe_match
        jnc     4f
        add     si, 8
        jmp     3b
4:      mov     bx, cs:[si]
        test    dl, 0x40
        jz      8f
        or      bh, 0x40
        jmp     8f
5:      movzx   bx, byte ptr [B_MODE]
8:      mov     [bp + F_BX], bx
        jmp     vbe_ok

# ---------------------------------------------------------------- 4F04h: save / restore state
vbe_state:                              # DL = 0 size, 1 save, 2 restore; CX = states (bit 3: SVGA); ES:BX buffer
        cmp     dl, 2
        ja      vbe_fail
        mov     al, dl
        call    fn_save_state           # (info.S: the AH=1Ch code, whose CX bit 3 is the SVGA block)
        jmp     vbe_ok

# 1Ch / 4F04h SVGA block (SV_SVGA bytes): ASVGA registers 1-9, 40:B9h, 40:BAh
save_svga:                              # ES:DI
        mov     cx, 1
1:      call    asvga_get
        stosw
        inc     cx
        cmp     cx, 9
        jbe     1b
        mov     al, [B_VBEFLAG]
        stosb
        mov     ax, [B_VBEMODE]
        stosw
        ret

restore_svga:                           # ES:SI; ENABLE last
        mov     cx, 4
        xor     ax, ax
        call    asvga_set
        mov     cx, 1
1:      cmp     cx, 4
        je      2f
        mov     ax, es:[si]
        call    asvga_set
2:      add     si, 2
        inc     cx
        cmp     cx, 9
        jbe     1b
        mov     al, es:[si]
        mov     [B_VBEFLAG], al
        mov     ax, es:[si + 1]
        mov     [B_VBEMODE], ax
        mov     ax, es:[si - 12]        # (register 4)
        mov     cx, 4
        call    asvga_set
        ret

# ---------------------------------------------------------------- 4F05h: window control
vbe_window:                             # BH = 0 set window BL (0: A) to bank DX, 1 get it into DX
        mov     cx, 4                   # only with the window on (a VBE mode set without BX bit 14)
        call    asvga_get
        and     al, 0x41
        cmp     al, 0x01
        jne     vbe_badmode
        test    bl, bl
        jnz     vbe_fail
        cmp     bh, 1
        ja      vbe_fail
        je      1f
        mov     ax, dx
        mov     cx, 5
        call    asvga_set
        jmp     vbe_ok
1:      mov     cx, 5
        call    asvga_get
        mov     [bp + F_DX], ax
        jmp     vbe_ok

# WinFuncPtr (4F01h): the window function by far call, as 4F05h (BH = 0 set BL's window to DX, 1 get into DX), no
# checks; AX is changed
vbe_winfunc:
        push    cx
        mov     cx, 5
        test    bh, bh
        jnz     1f
        mov     ax, dx
        call    asvga_set
        jmp     2f
1:      call    asvga_get
        mov     dx, ax
2:      pop     cx
        retf

# ---------------------------------------------------------------- 4F06h: logical scan line length
vbe_scanline:                           # BL = 0 set CX pixels, 1 get, 2 set CX bytes, 3 get the maximum
        call    vbe_active              # ESI = bytes per pixel
        jc      vbe_badmode
        cmp     bl, 3
        ja      vbe_fail
        call    vbe_vram
        mov     edi, eax                # EDI = video memory
        cmp     bl, 1
        je      5f
        cmp     bl, 3
        je      6f
        mov     ax, [bp + F_CX]
        cmp     bl, 2
        je      1f
        mul     si                      # pixels -> bytes
        test    dx, dx
        jnz     vbe_fail
1:      movzx   eax, ax
        add     eax, 15                 # a multiple of 16 bytes (the scanout reads 16-byte units)
        and     al, 0xF0
        push    eax
        mov     cx, 1                   # at least the mode's width
        call    asvga_get
        movzx   ecx, ax
        imul    ecx, esi
        pop     eax
        cmp     eax, ecx
        jae     2f
        mov     eax, ecx
2:      mov     ebx, eax                # EBX = bytes per line
        mov     cx, 2
        call    asvga_get
        movzx   ecx, ax
        mov     eax, ebx
        imul    eax, ecx
        cmp     eax, edi                # the visible frame must fit
        ja      vbe_fail
        mov     eax, ebx
        xor     edx, edx
        div     esi
        cmp     eax, 0xFFFF
        ja      vbe_fail
        mov     cx, 6
        call    asvga_set               # VIRT_WIDTH
        mov     eax, edi
        xor     edx, edx
        div     ebx
        call    vbe_cap16
        mov     cx, 7
        call    asvga_set               # VIRT_HEIGHT
5:      mov     cx, 6                   # BX = bytes per line, CX = pixels, DX = lines that fit
        call    asvga_get
        mov     [bp + F_CX], ax
        movzx   eax, ax
        imul    eax, esi
        mov     [bp + F_BX], ax
        mov     ebx, eax
        mov     eax, edi
        xor     edx, edx
        div     ebx
        call    vbe_cap16
        mov     [bp + F_DX], ax
        jmp     vbe_ok
6:      mov     cx, 2                   # the maximum: all the memory over YRES lines
        call    asvga_get
        movzx   ecx, ax
        mov     eax, edi
        xor     edx, edx
        div     ecx
        and     al, 0xF0
        cmp     eax, 0xFFF0
        jbe     7f
        mov     eax, 0xFFF0
7:      mov     [bp + F_BX], ax
        mov     ebx, eax
        xor     edx, edx
        div     esi
        mov     [bp + F_CX], ax
        mov     eax, edi
        xor     edx, edx
        div     ebx
        call    vbe_cap16
        mov     [bp + F_DX], ax
        jmp     vbe_ok

# ---------------------------------------------------------------- 4F07h: display start
vbe_start:                              # BL = 00h / 80h (at the retrace) set: CX pixel, DX line; 01h get
        call    vbe_active
        jc      vbe_badmode
        cmp     bl, 1
        je      5f
        test    bl, 0x7F
        jnz     vbe_fail
        test    bl, 0x80
        jz      1f
        call    vbe_retrace
1:      mov     ax, [bp + F_CX]
        mov     cx, 8
        call    asvga_set
        mov     ax, [bp + F_DX]
        mov     cx, 9
        call    asvga_set
        jmp     vbe_ok
5:      mov     cx, 8
        call    asvga_get
        mov     [bp + F_CX], ax
        mov     cx, 9
        call    asvga_get
        mov     [bp + F_DX], ax
        mov     byte ptr [bp + F_BH], 0
        jmp     vbe_ok

# ---------------------------------------------------------------- 4F08h: DAC palette format
vbe_dacwidth:                           # BL = 0 set (BH = bits: 8 or more -> 8, else 6), 1 get; BH = the width
        cmp     bl, 1
        ja      vbe_fail
        mov     cx, 4
        call    asvga_get
        cmp     bl, 1
        je      2f
        and     al, 0xDF
        cmp     bh, 8
        jb      1f
        or      al, 0x20
1:      call    asvga_set
2:      mov     byte ptr [bp + F_BH], 6
        test    al, 0x20
        jz      3f
        mov     byte ptr [bp + F_BH], 8
3:      jmp     vbe_ok

# ---------------------------------------------------------------- 4F09h: palette data
vbe_palette:                            # BL = 00h / 80h set, 01h get: CX entries from DX, ES:DI (blue, green, red, 0)
        cmp     bl, 0x80
        je      1f
        cmp     bl, 1
        ja      vbe_fail
1:      mov     ax, dx
        add     ax, cx
        cmp     ax, 256
        ja      vbe_fail
        jcxz    8f
        cmp     bl, 1
        je      5f
        test    bl, 0x80
        jz      2f
        call    vbe_retrace
2:      mov     al, dl                  # the VGA DAC; the scanout's palette snoops these writes
        mov     dx, P_DAC_WI
        out     dx, al
        inc     dx
3:      mov     al, es:[di + 2]
        out     dx, al
        mov     al, es:[di + 1]
        out     dx, al
        mov     al, es:[di]
        out     dx, al
        add     di, 4
        loop    3b
        jmp     8f
5:      push    cx                      # get: from the VGA DAC, which keeps 6 bits; in 8-bit mode the hardware
        mov     cx, 4                   # returns the 8-bit values (H3) - without it, 024Fh
        call    asvga_get
        test    al, 0x20
        jz      4f
        mov     cx, 0x28
        call    asvga_get
        test    al, 4
        jnz     4f
        pop     cx
        jmp     vbe_nothw
4:      pop     cx
        mov     al, dl
        mov     dx, P_DAC_RI
        out     dx, al
        add     dx, 2
6:      in      al, dx
        mov     es:[di + 2], al
        in      al, dx
        mov     es:[di + 1], al
        in      al, dx
        mov     es:[di], al
        mov     byte ptr es:[di + 3], 0
        add     di, 4
        loop    6b
8:      jmp     vbe_ok

# ---------------------------------------------------------------- 4F0Ah: protected-mode interface
vbe_pmi:                                # not provided (M5)
        ret

        .section .rodata
        .p2align 1
vbe_table:
        .word   vbe_info, vbe_modeinfo, vbe_setmode, vbe_getmode, vbe_state, vbe_window
        .word   vbe_scanline, vbe_start, vbe_dacwidth, vbe_palette, vbe_pmi
        .text
