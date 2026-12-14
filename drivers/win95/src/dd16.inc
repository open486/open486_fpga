# dd16.inc: the 16-bit half of the DirectDraw driver (docs/DIRECTDRAW.md section 5), included by artysvga.S.
#
# Control (Escape) answers DirectDraw's DCICOMMAND escapes; the shared block (dd_blk, in this data segment: fixed,
# in the shared arena, so one flat address reaches it from every process) holds the DDHALINFO DirectDraw gets and
# the callback tables ARTYDD32.DLL's DriverInit fills in. Layout = dd32/dd32.h's blk_t (checked below).
#
#   Control(lpDevice, wFunction, lpInData, lpOutData):  [bp+16] lpDevice  [bp+14] wFunction
#                                                       [bp+10] lpInData  [bp+6] lpOutData
        .set QUERYESCSUPPORT, 8
        .set DCICOMMAND,      3075
        .set DD_VERSION,      0x0200            # DCICMD.dwVersion of DirectDraw's own commands
        .set DDCREATEDRIVEROBJECT, 10
        .set DDGET32BITDRIVERNAME, 11
        .set DDNEWCALLBACKFNS,     12
        .set DDVERSIONINFO,        13
        .set BLK_MAGIC,   0x31444441            # "ADD1"

        # blk_t offsets (dd32.h)
        .set B_MAGIC, 0
        .set B_LIN, 4
        .set B_FBLIN, 8
        .set B_FBSIZE, 12
        .set B_REGS, 16
        .set B_W, 20
        .set B_H, 24
        .set B_BPP, 28
        .set B_PITCH, 32
        .set B_DLLOK, 36
        .set B_ATT, 40
        .set B_LOG, 56
        .set B_GDINFO, 660                      # (D5) ARTYDD32's GetDriverInfo (DriverInit)
        # DDHALINFO (in dd_hal) and its VIDMEMINFO (at +16) / DDCORECAPS (at +96)
        .set H_SIZE, 0
        .set H_CB, 4
        .set H_SURFCB, 8
        .set H_PALCB, 12
        .set H_PRIMARY, 16
        .set H_DISPW, 24
        .set H_DISPH, 28
        .set H_PITCH, 32
        .set H_PF, 36                           # DDPIXELFORMAT: size, flags, fourcc, bits, R, G, B, A masks
        .set H_OFFALIGN, 68
        .set H_NHEAPS, 88
        .set H_HEAPS, 92
        .set H_CAPS, 96                         # DDCORECAPS.dwSize
        .set H_CAPS1, 100
        .set H_PALCAPS, 120
        .set H_ROPS, 196                        # DDCORECAPS.dwRops[8]
        .set H_VMTOTAL, 156
        .set H_VMFREE, 160
        .set H_STRIDEAL, 192
        .set H_SCAPS, 228
        .set H_SVBCAPS, 268                     # DDCORECAPS.dwSVBCaps (system memory -> video memory blits)
        .set H_SVBROPS, 280                     # DDCORECAPS.dwSVBRops[8]
        .set H_MONFREQ, 412
        .set H_GDINFO, 416                      # GetDriverInfo (32-bit, ARTYDD32's: B_GDINFO)
        .set H_MODEIDX, 420
        .set H_NMODES, 428
        .set H_MODES, 432
        .set H_FLAGS, 436
        .set H_PDEV, 440
        .set H_INST, 444

        .text
# ================================================================ Control (Escape)
EXP_Control_3:
        push    bp
        mov     bp, sp
        push    ds
        push    si
        push    di
        MOV_AX_DGROUP
        mov     ds, ax
        lea     si, msg_ctl             # (log: every escape: function, first word in, DCICMD.dwVersion)
        call    log
        mov     ax, [bp+14]
        call    loghex
        les     bx, dword ptr [bp+10]
        mov     ax, es
        or      ax, bx
        jz      2f
        mov     ax, es:[bx]
        call    loghex
        cmp     word ptr [bp+14], DCICOMMAND
        jne     2f
        mov     ax, es:[bx+12]
        call    loghex
2:      call    lognl
        mov     ax, [bp+14]
        cmp     ax, QUERYESCSUPPORT
        jne     1f
        les     bx, dword ptr [bp+10]
        cmp     word ptr es:[bx], DCICOMMAND
        jne     ctl_fwd
        mov     ax, 0x0100              # DD_HAL_VERSION: DirectDraw takes this as "a HAL is here"
        jmp     ctl_ret
1:      cmp     ax, DCICOMMAND
        jne     ctl_fwd
        les     bx, dword ptr [bp+10]   # DCICMD
        cmp     dword ptr es:[bx+12], DD_VERSION
        jne     ctl_fwd                 # DCI itself: the DIB engine's
        mov     eax, es:[bx]
        push    eax
        lea     si, msg_ddesc
        call    log
        call    loghex
        call    lognl
        pop     eax
        cmp     eax, DDNEWCALLBACKFNS
        je      dd_fns
        cmp     eax, DDVERSIONINFO
        je      dd_ver
        cmp     eax, DDGET32BITDRIVERNAME
        je      dd_name
        cmp     eax, DDCREATEDRIVEROBJECT
        je      dd_create
        xor     ax, ax
        jmp     ctl_ret
ctl_fwd:
        pop     di
        pop     si
        pop     ds
        pop     bp
        JMPIMP  DIBENG, 3
ctl_ret:
        pop     di
        pop     si
        pop     ds
        pop     bp
        retf    14                      # lpDevice 4, wFunction 2, lpIn 4, lpOut 4

# DDNEWCALLBACKFNS: dwParam1 = DDHALDDRAWFNS far * (dwSize, lpSetInfo, lpVidMemAlloc, lpVidMemFree)
dd_fns:
        les     bx, dword ptr es:[bx+4]
        mov     eax, es:[bx+4]
        mov     [dd_setinfo], eax
        mov     ax, 1
        jmp     ctl_ret

# DDVERSIONINFO: out DDVERSIONDATA (dwHALVersion, 2 reserved)
dd_ver:
        les     di, dword ptr [bp+6]
        mov     dword ptr es:[di], 0x0700
        mov     dword ptr es:[di+4], 0
        mov     dword ptr es:[di+8], 0
        mov     ax, 1
        jmp     ctl_ret

# DDGET32BITDRIVERNAME: out DD32BITDRIVERDATA (szName[260], szEntryPoint[64], dwContext)
dd_name:
        call    dd_prep
        les     di, dword ptr [bp+6]
        push    di
        xor     ax, ax
        mov     cx, 328 / 2
        cld
        rep     stosw
        pop     di
        push    di
        lea     si, dd_dllname
1:      lodsb
        stosb
        test    al, al
        jnz     1b
        pop     di
        push    di
        add     di, 260
        lea     si, dd_entry
1:      lodsb
        stosb
        test    al, al
        jnz     1b
        pop     di
        mov     eax, [dd_blk+B_LIN]
        mov     es:[di+324], eax
        mov     ax, 1
        jmp     ctl_ret

# DDCREATEDRIVEROBJECT: DDHALINFO to DirectDraw (SetInfo, not a reset); out: our instance
dd_create:
        cmp     dword ptr [dd_blk+B_DLLOK], 0
        je      1f                      # DriverInit has not run: no callbacks to give
        cmp     dword ptr [dd_setinfo], 0
        je      1f
        call    dd_prep
        mov     dword ptr [dd_blk+B_ATT], 1
        xor     ax, ax
        call    dd_setinfo_call
        les     di, dword ptr [bp+6]
        MOV_AX_DGROUP
        movzx   eax, ax
        mov     es:[di], eax
        mov     ax, 1
        jmp     ctl_ret
1:      lea     si, msg_ddnot
        call    log
        xor     ax, ax
        jmp     ctl_ret

# SetInfo(lpDDHalInfo, reset = AX) after dd_patch. DS = DGROUP on return.
dd_setinfo_call:
        push    ax
        call    dd_patch
        pop     cx                      # reset
        MOV_AX_DGROUP
        push    ax                      # lpDDHalInfo (16:16)
        push    offset dd_hal
        push    cx                      # reset (BOOL)
        call    dword ptr [dd_setinfo]  # (Pascal: it pops its arguments)
        mov     cx, ax                  # its result (BOOL)
        MOV_AX_DGROUP
        mov     ds, ax
        lea     si, msg_ddset
        call    log
        mov     ax, [scr_w]
        call    loghex
        mov     ax, [scr_bpp]
        call    loghex
        mov     ax, cx
        call    loghex
        call    lognl
        ret

# The mode-independent parts of the block and of DDHALINFO (again on every call: cheap, and the selector-based
# pointers stay right).
dd_prep:
        push    eax
        push    edx
        push    cx
        push    di
        push    es
        mov     dword ptr [dd_blk+B_MAGIC], BLK_MAGIC
        push    ds
        CALLIMP KERNEL, 186             # GetSelectorBase(DS) -> DX:AX
        shl     edx, 16
        mov     dx, ax
        mov     [dd_seglin], edx
        add     edx, offset dd_blk
        mov     [dd_blk+B_LIN], edx
        movzx   edx, word ptr [fb_units]
        shl     edx, 16
        mov     [dd_blk+B_FBSIZE], edx
        mov     dword ptr [dd_blk+B_REGS], 0
        cmp     word ptr [reg_sel], 0
        je      1f
        push    word ptr [reg_sel]
        CALLIMP KERNEL, 186
        shl     edx, 16
        mov     dx, ax
        mov     [dd_blk+B_REGS], edx
1:      .ifdef NOLOG
        mov     dword ptr [dd_blk+B_LOG], 0
        .else
        mov     dword ptr [dd_blk+B_LOG], 1
        .endif
        push    ds                      # DDHALINFO: all zero, then the constant fields
        pop     es
        lea     di, dd_hal
        xor     ax, ax
        mov     cx, 460 / 2
        cld
        rep     stosw
        MOV_AX_DGROUP
        mov     dx, ax
        mov     dword ptr [dd_hal+H_SIZE], 460
        mov     word ptr [dd_hal+H_CB], offset dd_blk+528       # the callback tables (16:16)
        mov     [dd_hal+H_CB+2], dx
        mov     word ptr [dd_hal+H_SURFCB], offset dd_blk+576
        mov     [dd_hal+H_SURFCB+2], dx
        mov     word ptr [dd_hal+H_PALCB], offset dd_blk+640
        mov     [dd_hal+H_PALCB+2], dx
        mov     dword ptr [dd_hal+H_OFFALIGN], 16
        mov     dword ptr [dd_hal+H_NHEAPS], 1
        mov     word ptr [dd_hal+H_HEAPS], offset dd_heap
        mov     [dd_hal+H_HEAPS+2], dx
        mov     dword ptr [dd_hal+H_CAPS], 316
        # (D4) blits: B_BLT = what the HAL may use the blitter for (bit 0 fills, bit 1 copies); the caps say so:
        # DDCAPS_BLT + BLTCOLORFILL, and SRCCOPY in dwRops with copies. DD_FAKEBLT (QEMU): the caps without a
        # blitter - ARTYDD32 then fills and copies with the CPU (tests the HAL's Blt path)
        xor     eax, eax
        cmp     byte ptr [blt_ok], 0
        je      1f
        mov     al, 1
        cmp     byte ptr [blt_ver], 3
        jb      1f
        mov     al, 3
        cmp     byte ptr [blt_ver], 6   # (bit 2: copies from system memory - blt2d.v's paged source, version 6)
        jb      1f
        mov     al, 7
1:      mov     [dd_blk+B_BLT], eax
        .ifdef DD_FAKEBLT
        mov     al, 7
        mov     byte ptr [dd_blk+B_BLT], 0x80   # (bit 7: ARTYDD32 does the blits with the CPU, the system-memory
        .endif                                  # ones through the page table, as the blitter would)
        mov     dword ptr [dd_hal+H_CAPS1], 0x00008000          # DDCAPS_PALETTE
        mov     dword ptr [dd_hal+H_ROPS+24], 0                 # dwRops[6]: SRCCOPY (CCh) is bit 12
        mov     dword ptr [dd_hal+H_SVBCAPS], 0
        mov     dword ptr [dd_hal+H_SVBROPS+24], 0
        test    al, 1
        jz      1f
        or      dword ptr [dd_hal+H_CAPS1], 0x040000C0          # DDCAPS_BLT | BLTCOLORFILL | BLTQUEUE (async)
        test    al, 2
        jz      1f
        mov     dword ptr [dd_hal+H_ROPS+24], 0x00001000
        test    al, 4                                           # system memory -> video memory: SRCCOPY
        jz      1f
        or      dword ptr [dd_hal+H_CAPS1], 0x80000000          # DDCAPS_CANBLTSYSMEM
        mov     dword ptr [dd_hal+H_SVBCAPS], 0x00000040        # DDCAPS_BLT
        mov     dword ptr [dd_hal+H_SVBROPS+24], 0x00001000
1:
        mov     dword ptr [dd_hal+H_STRIDEAL], 16
        mov     dword ptr [dd_hal+H_SCAPS], 0x00004374          # PRIMARYSURFACE OFFSCREENPLAIN FLIP FRONTBUFFER
                                                                # BACKBUFFER PALETTE VIDEOMEMORY
        mov     dword ptr [dd_hal+H_MONFREQ], 60
        mov     dword ptr [dd_hal+H_NMODES], 6    # DD_NMODES (checked at the end)
        mov     word ptr [dd_hal+H_MODES], offset dd_modes
        mov     [dd_hal+H_MODES+2], dx
        mov     dword ptr [dd_hal+H_FLAGS], 3                   # ISPRIMARYDISPLAY | MODEXILLEGAL
        mov     eax, [dd_blk+B_GDINFO]                          # (D5) | GETDRIVERINFOSET, with ARTYDD32's entry
        mov     [dd_hal+H_GDINFO], eax
        test    eax, eax
        jz      1f
        or      dword ptr [dd_hal+H_FLAGS], 4
1:      # (D3) DDCAPS_READSCANLINE with the DirectDraw registers: ASVGA 28h bit 3, and the register page mapped
        cmp     word ptr [reg_sel], 0
        je      1f
        push    dx                      # (DX: DGROUP, for H_INST below)
        mov     dx, 0x1CE
        mov     ax, 0x28
        out     dx, ax
        inc     dx
        in      ax, dx
        pop     dx
        test    al, 8
        jz      1f
        or      dword ptr [dd_hal+H_CAPS1], 0x00020000
1:
        mov     eax, [lp_pdev]
        mov     [dd_hal+H_PDEV], eax
        movzx   eax, dx
        mov     [dd_hal+H_INST], eax
        mov     dword ptr [dd_heap], 1                          # VIDMEM_ISLINEAR
        pop     es
        pop     di
        pop     cx
        pop     edx
        pop     eax
        ret

# The current mode into the block and DDHALINFO: the primary, its format, the heap after it, the mode index.
dd_patch:
        push    eax
        push    ebx
        push    ecx
        push    edx
        movzx   eax, word ptr [scr_w]
        mov     [dd_blk+B_W], eax
        mov     [dd_hal+H_DISPW], eax
        movzx   ebx, word ptr [scr_bpp]
        mov     [dd_blk+B_BPP], ebx
        shr     ebx, 3
        imul    eax, ebx                # pitch = width x bytes per pixel
        mov     [dd_blk+B_PITCH], eax
        mov     [dd_hal+H_PITCH], eax
        movzx   edx, word ptr [scr_h]
        mov     [dd_blk+B_H], edx
        mov     [dd_hal+H_DISPH], edx
        imul    eax, edx                # the visible frame's bytes, up to 4 KB
        add     eax, 0xFFF
        and     eax, 0xFFFFF000
        mov     edx, [fb_lin]
        mov     [dd_blk+B_FBLIN], edx
        mov     [dd_hal+H_PRIMARY], edx
        add     eax, edx
        mov     [dd_heap+4], eax        # heap: from there ...
        mov     ebx, edx
        movzx   ecx, word ptr [fb_units]
        shl     ecx, 16
        lea     ebx, [ebx + ecx - 4096 - 1]
        mov     [dd_heap+8], ebx        # ... to the end, less 4 KB (inclusive)
        sub     ebx, eax
        inc     ebx
        mov     [dd_hal+H_VMTOTAL], ebx
        mov     [dd_hal+H_VMFREE], ebx
        mov     dword ptr [dd_hal+H_PF], 32                     # DDPIXELFORMAT
        movzx   eax, word ptr [scr_bpp]
        mov     [dd_hal+H_PF+12], eax
        xor     ebx, ebx                # mode index: 8 bpp 0-2, 16 bpp 3-5; 640 800 1024
        cmp     word ptr [scr_w], 800
        jne     1f
        mov     bl, 1
1:      cmp     word ptr [scr_w], 1024
        jne     1f
        mov     bl, 2
1:      cmp     word ptr [palettized], 0
        je      2f
        mov     dword ptr [dd_hal+H_PF+4], 0x60                 # DDPF_RGB | DDPF_PALETTEINDEXED8
        mov     dword ptr [dd_hal+H_PF+16], 0
        mov     dword ptr [dd_hal+H_PF+20], 0
        mov     dword ptr [dd_hal+H_PF+24], 0
        mov     dword ptr [dd_hal+H_PALCAPS], 0x14              # DDPCAPS_8BIT | PRIMARYSURFACE
        jmp     3f
2:      mov     dword ptr [dd_hal+H_PF+4], 0x40                 # DDPF_RGB, 5-6-5
        mov     dword ptr [dd_hal+H_PF+16], 0xF800
        mov     dword ptr [dd_hal+H_PF+20], 0x07E0
        mov     dword ptr [dd_hal+H_PF+24], 0x001F
        mov     dword ptr [dd_hal+H_PALCAPS], 0
        add     bl, 3
3:      mov     [dd_hal+H_MODEIDX], ebx
        mov     eax, [lp_pdev]
        mov     [dd_hal+H_PDEV], eax
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        ret

# After Enable (EnableDevice) set a mode: DirectDraw gets the new info (a reset) if it is attached.
dd_modeset:
        cmp     dword ptr [dd_blk+B_ATT], 0
        je      1f
        cmp     dword ptr [dd_setinfo], 0
        je      1f
        mov     ax, 1
        call    dd_setinfo_call
1:      ret

        .data
        .balign 16
dd_blk:         .space  704, 0          # blk_t (dd32.h): header, DDHALINFO at +64, callback tables at +528 ..
        .set    dd_hal, dd_blk + 64
dd_heap:        .space  24, 0           # VIDMEM: flags, fpStart, fpEnd, ddsCaps, ddsCapsAlt, lpHeap
dd_modes:                               # DDHALMODEINFO: width, height, pitch, bpp, flags, refresh, R G B A masks
        .long   640, 480, 640, 8
        .word   1, 60
        .long   0, 0, 0, 0
        .long   800, 600, 800, 8
        .word   1, 60
        .long   0, 0, 0, 0
        .long   1024, 768, 1024, 8
        .word   1, 60
        .long   0, 0, 0, 0
        .long   640, 480, 1280, 16
        .word   0, 60
        .long   0xF800, 0x07E0, 0x001F, 0
        .long   800, 600, 1600, 16
        .word   0, 60
        .long   0xF800, 0x07E0, 0x001F, 0
        .long   1024, 768, 2048, 16
        .word   0, 60
        .long   0xF800, 0x07E0, 0x001F, 0
        .set    DD_NMODES, (. - dd_modes) / 36
dd_setinfo:     .long   0               # DirectDraw's SetInfo (16:16, from DDNEWCALLBACKFNS)
dd_seglin:      .long   0               # our data segment's flat address
dd_dllname:     .asciz  "ARTYDD32.DLL"
dd_entry:       .asciz  "DriverInit"
msg_ddesc:      .asciz  "ARTY: DirectDraw escape "
msg_ctl:        .asciz  "ARTY: Control "
msg_ddnot:      .asciz  "ARTY: DDCREATEDRIVEROBJECT before DriverInit\n"
msg_ddset:      .asciz  "ARTY: DirectDraw SetInfo x bpp result "
        .if (dd_heap - dd_blk) != 704          # sizeof(blk_t), dd32.h
        .err
        .endif
        .if DD_NMODES != 6
        .err
        .endif
        .text
