# Arty 7 SVGA w HW Acceleration: Windows 95 display minidriver for the ASVGA linear-framebuffer modes.
#
# A DIB Engine minidriver: Windows' DIB engine (DIBENG.DLL) draws everything into the
# linear framebuffer; this driver sets the mode through the ASVGA registers
# (I/O 0x1CE/0x1CF), maps the framebuffer (physical 0xE0000000), handles the
# palette and describes the screen to GDI.
#
# Modes: 640x480, 800x600, 1024x768 at 8 bpp (256-colour palette, 8-bit DAC) or 16 bpp
# (RGB 5-6-5); 96 dpi. The mode comes from the Display settings (via the VDD); anything
# else falls back to 640x480x16. Resolution changes need a restart (no ReEnable).
#
# Built with GNU as and tools/mkne.py (see ne.inc). Calling convention: Windows PASCAL far
# (arguments pushed left to right, callee pops them; far pointers pushed segment first).
# Every exported function that needs our data loads DS itself.
#
# Full-screen DOS programs: see "screen switching" (INT 2Fh 4001h/4002h) and the mini-VDD,
# artyvdd.S.
#
# Log: text written to I/O port 0xE9 (QEMU -debugcon; ignored on the board).

        .intel_syntax noprefix
        # debug log on port 0xE9 (QEMU -debugcon). NOLOG builds leave it out: on the board each
        # OUT can stall the CPU while the UART catches up, which changes the timing of Disable
        .macro  OUT_E9
        .ifndef NOLOG
        out     0xE9, al
        .endif
        .endm
        .code16
        .include "ne.inc"

        .set KERNEL, 1                  # import module indices (order of --import)
        .set DIBENG, 2

        .set ASVGA_INDEX, 0x01CE
        .set ASVGA_DATA,  0x01CF
        .set DAC_WINDEX,  0x03C8
        .set DAC_DATA,    0x03C9
        .set FB_PHYS_HI,  0xE000        # framebuffer physical address, high word
        .set FB_SIZE_HI,  0x0020        # mapped size if the hardware does not say: 2 MB (1024 x 768 x 2 = 1.5 MB)
        # (D4) in the DirectDraw block shared with ARTYDD32 (dd16.inc, dd32/dd32.h blk_t): the blitter lock word,
        # and what the HAL may use the blitter for (bit 0 fills, bit 1 copies; 0 once acceleration is off)
        .set B_LOCK, 524
        .set B_BLT,  656
        # the blitter's registers: memory mapped at E0FFF000h (Windows traps ring-3 I/O to its ports 2A0h-2BFh).
        # (Defined here, before map_regs: GNU as in Intel syntax reads a symbol defined further down as a MEMORY
        #  operand - "mov cx, BLT_REGS_LO" loaded the word at DS:F000h, DPMI mapped a random address, the ID read
        #  failed and every acceleration stayed off on the board until 23 Nov 2026)
        .set BLT_REGS_HI, 0xE0FF
        .set BLT_REGS_LO, 0xF000

        .set VDD_ID, 10
        .set VDD_GET_DISPLAY_CONFIG, 0x85
        .set DISPLAYINFO_SIZE, 50

        # DIBENGINE (PDevice) fields
        .set deFlags, 28
        .set deBeginAccess, 36
        .set deEndAccess, 40
        # deFlags bits
        .set MINIDRIVER, 0x0001
        .set PALETTIZED, 0x0002
        .set BUSY,       0x0010
        .set FIVE6FIVE,  0x0040
        .set VRAM,       0x8000
        .set CURSOREXCLUDE, 0x0008
        # colour table entry flags (RGBQUAD reserved byte)
        .set MAPTOWHITE, 0x01
        .set NONSTATIC,  0x80

        .text

# ================================================================ helpers (near, DS = DGROUP)

# log: print the NUL-terminated string at DS:SI to port 0xE9 (preserves registers)
log:
        push    ax
        push    si
1:      lodsb
        test    al, al
        jz      2f
        OUT_E9
        jmp     1b
2:      pop     si
        pop     ax
        ret

# loghex: print AX as 4 hex digits and a space
loghex:
        push    ax
        push    bx
        push    cx
        mov     bx, ax
        mov     cx, 4
1:      rol     bx, 4
        mov     al, bl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      OUT_E9
        loop    1b
        mov     al, ' '
        OUT_E9
        pop     cx
        pop     bx
        pop     ax
        ret

# (#41 debug, CURLOG) acceleration going off: 'X' + site + status read (EAX) + polls left (ECX; 0: timed out)
        .macro  BLTFAIL site
        .ifdef CURLOG
        push    eax
        push    eax
        mov     al, 'X'
        out     0xE9, al
        mov     al, \site
        out     0xE9, al
        pop     eax
        push    eax
        shr     eax, 16
        call    loghex
        pop     eax
        call    loghex
        push    ecx
        shr     ecx, 16
        mov     ax, cx
        call    loghex
        pop     ecx
        mov     ax, cx
        call    loghex
        call    lognl
        pop     eax
        .endif
        .endm

lognl:
        push    si
        lea     si, msg_nl
        call    log
        pop     si
        ret

        .ifdef CLKLOG
# (CLKLOG debug, taskbar clock) clk_in: CF set when AX (a bottom y) is in the bottom 40 lines. DS = DGROUP.
clk_in:
        push    bx
        mov     bx, [scr_h]
        sub     bx, 40
        cmp     ax, bx
        jl      1f
        pop     bx
        stc
        ret
1:      pop     bx
        clc
        ret
# clk_dec: 'e' + AH (ExtTextOut's decision letter) when this call was logged
clk_dec:
        cmp     byte ptr [clk_f], 0
        je      1f
        push    ax
        mov     al, 'e'
        out     0xE9, al
        mov     al, ah
        out     0xE9, al
        call    lognl
        pop     ax
1:      ret
        .endif

        .ifdef MODMAP
# ================================================================ (MODMAP) module map on port E9, at Enable and Disable
# For the board's sampling profiler (debug_monitor PROFILE, tools/profile.py): where Windows put the code. For each
# module in mm_names that is loaded, every segment of its in-memory module table (the NE header copy; ne_cseg at
# 1Ch, ne_segtab at 22h, 10-byte entries ending in the segment's handle) as
#   "MM <module> <seg> <flags> <base> <limit>\n" (hex; base 0 / limit 0 = not loaded; flags bit 0 = data)
# and the driver's own CS / DS as "MM SELF ...". Raw OUT E9 (works in NOLOG builds). KERNEL.47 GetModuleHandle,
# KERNEL.186 GetSelectorBase, KERNEL.188 GetSelectorLimit (Pascal: AX BX CX DX ES clobbered).
mm_chr: out     0xE9, al                # paced (~200 us a character): the UART (115200 baud, shared with the
        push    cx                      # profiler's samples) never backs up - a held E9 write lost bytes (#40)
        mov     cx, 4000
1:      loop    1b
        pop     cx
        ret
mm_str: push    ax                      # DS:SI
        push    si
1:      lodsb
        test    al, al
        jz      2f
        call    mm_chr
        jmp     1b
2:      pop     si
        pop     ax
        ret
mm_hex: push    ax                      # AX, 4 digits
        push    cx
        push    dx
        mov     dx, ax
        mov     cx, 4
1:      rol     dx, 4
        mov     al, dl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      call    mm_chr
        loop    1b
        pop     dx
        pop     cx
        pop     ax
        ret
mm_sp:  push    ax
        mov     al, ' '
        call    mm_chr
        pop     ax
        ret
# the selector AX: " base limit" (8 hex digits each)
mm_sel: push    bx
        push    cx
        push    dx
        push    es
        mov     bx, ax
        push    bx
        CALLIMP KERNEL, 186             # GetSelectorBase -> DX:AX
        call    mm_sp
        xchg    ax, dx
        call    mm_hex
        xchg    ax, dx
        call    mm_hex
        push    bx
        CALLIMP KERNEL, 188             # GetSelectorLimit -> DX:AX
        call    mm_sp
        xchg    ax, dx
        call    mm_hex
        xchg    ax, dx
        call    mm_hex
        pop     es
        pop     dx
        pop     cx
        pop     bx
        ret
modmap:
        cmp     byte ptr [mm_done], 0
        jne     9f
        mov     byte ptr [mm_done], 1
        pusha
        push    es
        lea     si, mm_self
        call    mm_str
        mov     ax, cs
        call    mm_hex
        call    mm_sel
        call    mm_sp
        mov     ax, ds
        call    mm_hex
        call    mm_sel
        mov     al, 10
        call    mm_chr
        lea     si, mm_names
1:      cmp     byte ptr [si], 0
        je      8f
        push    ds                      # GetModuleHandle(name)
        push    si
        CALLIMP KERNEL, 47
        test    ax, ax
        jz      7f
        mov     es, ax
        cmp     word ptr es:[0], 0x454E # "NE"
        jne     7f
        mov     cx, es:[0x1C]           # segments
        mov     di, es:[0x22]           # segment table
        mov     dx, 1                   # segment number
2:      jcxz    7f
        push    si
        lea     si, mm_mm
        call    mm_str
        pop     si
        call    mm_str                  # the module name
        call    mm_sp
        mov     ax, dx
        call    mm_hex
        call    mm_sp
        mov     ax, es:[di+4]           # flags
        call    mm_hex
        mov     ax, es:[di+8]           # handle
        test    ax, ax
        jz      3f
        or      ax, 1                   # handle -> selector
        push    es
        push    cx
        push    dx
        call    mm_sel
        pop     dx
        pop     cx
        pop     es
3:      mov     al, 10
        call    mm_chr
        add     di, 10
        inc     dx
        dec     cx
        jmp     2b
7:      lodsb                           # the next name
        test    al, al
        jnz     7b
        jmp     1b
8:      pop     es
        popa
9:      ret
        .endif

        .ifdef PGTEST
# (PGTEST, QEMU) ARTYVDD's page call on our own pt_buf: "PG <AX> <PTE> <linear>" on port E9, and the marker
# 5AA5C33Ch at pt_buf + 2040, so the PTE can be checked against physical memory (QEMU monitor xp)
pgtest: pushad
        push    es
        mov     dword ptr [pt_buf+2040], 0x5AA5C33C
        push    ds
        CALLIMP KERNEL, 186
        shl     edx, 16
        mov     dx, ax
        add     edx, offset pt_buf
        mov     [pt_lin], edx
        mov     ecx, edx
        shr     ecx, 12
        mov     esi, edx
        mov     edx, 1
        mov     ax, 2
        call    dword ptr [vxd_api]
        mov     ebx, [pt_buf]
        mov     edx, [pt_lin]
        push    ax
        mov     al, 'P'
        out     0xE9, al
        mov     al, 'G'
        out     0xE9, al
        mov     al, ' '
        out     0xE9, al
        pop     ax
        call    pg_hex16
        mov     eax, ebx
        call    pg_hex32
        mov     eax, edx
        call    pg_hex32
        mov     al, 10
        out     0xE9, al
        pop     es
        popad
        ret
pg_hex32:
        push    eax
        shr     eax, 16
        call    pg_hex16
        pop     eax
pg_hex16:
        push    cx
        push    dx
        mov     dx, ax
        mov     cx, 4
1:      rol     dx, 4
        mov     al, dl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      out     0xE9, al
        loop    1b
        mov     al, ' '
        out     0xE9, al
        pop     dx
        pop     cx
        ret
        .endif

# cur_keep: SetCursor's shape ([bp+6]: CURSORINFO header, AND mask, XOR image) copied to cur_buf (cur_kept 1), or
# NULL remembered (cur_kept 2); a shape too large for the buffer is not kept (0). DS = DGROUP. (#41: Windows does not
# send the shape again after a resolution change - the cursor stayed invisible until it changed shape)
cur_keep:
        pushad
        push    es
        push    fs
        lfs     si, [bp+6]
        mov     ax, fs
        or      ax, si
        jnz     1f
        mov     byte ptr [cur_kept], 2
        jmp     9f
1:      mov     byte ptr [cur_kept], 0
        movzx   eax, word ptr fs:[si+8]         # AND mask: width bytes x height
        movzx   ecx, word ptr fs:[si+6]
        imul    eax, ecx
        movzx   edx, word ptr fs:[si+4]         # XOR image: ((width x bits + 15) / 16) x 2 bytes a row
        movzx   ebx, byte ptr fs:[si+11]
        imul    edx, ebx
        add     edx, 15
        shr     edx, 4
        shl     edx, 1
        imul    edx, ecx
        add     eax, edx
        add     eax, 12
        cmp     eax, 4108
        ja      9f
        mov     ecx, eax
        push    ds
        pop     es
        lea     di, cur_buf
        cmp     di, si                          # (the replay: the buffer itself)
        jne     2f
        mov     ax, fs
        mov     bx, ds
        cmp     ax, bx
        je      3f
2:      cld
        push    ds
        push    fs
        pop     ds
        rep movsb
        pop     ds
3:      mov     byte ptr [cur_kept], 1
9:      pop     fs
        pop     es
        popad
        ret

# asvga_set: ASVGA register BX <- AX
asvga_set:
        push    dx
        push    ax
        mov     dx, ASVGA_INDEX
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, ASVGA_DATA
        out     dx, ax
        pop     dx
        ret

# asvga_get: AX <- ASVGA register BX
asvga_get:
        push    dx
        mov     dx, ASVGA_INDEX
        mov     ax, bx
        out     dx, ax
        mov     dx, ASVGA_DATA
        in      ax, dx
        pop     dx
        ret

# mode_ok: CF clear if (AX x BX, CL bpp) is one of our modes
mode_ok:
        cmp     cl, 8
        je      1f
        cmp     cl, 16
        jne     9f
1:      cmp     ax, 640
        jne     2f
        cmp     bx, 480
        je      8f
2:      cmp     ax, 800
        jne     3f
        cmp     bx, 600
        je      8f
3:      cmp     ax, 1024
        jne     9f
        cmp     bx, 768
        je      8f
9:      stc
        ret
8:      clc
        ret

# read_config: the Display settings (from the VDD) -> scr_w, scr_h, scr_bpp
read_config:
        pushad
        push    es
        mov     ax, [vdd_entry]
        or      ax, [vdd_entry+2]
        jz      7f
        push    ds
        pop     es
        movzx   ebx, word ptr [vm_handle]
        mov     eax, VDD_GET_DISPLAY_CONFIG
        mov     ecx, DISPLAYINFO_SIZE
        lea     di, dispinfo
        movzx   edi, di
        call    dword ptr [vdd_entry]
        test    eax, eax
        jnz     7f
        mov     ax, [dispinfo+24]       # diXRes
        mov     bx, [dispinfo+26]       # diYRes
        mov     cl, [dispinfo+31]       # diBpp
        lea     si, msg_config
        call    log
        call    loghex
        xchg    ax, bx
        call    loghex
        xchg    ax, bx
        push    ax
        movzx   ax, cl
        call    loghex
        pop     ax
        call    lognl
        call    mode_ok
        jc      7f
        mov     [scr_w], ax
        mov     [scr_h], bx
        movzx   cx, cl
        mov     [scr_bpp], cx
        jmp     8f
7:      lea     si, msg_default
        call    log
        mov     word ptr [scr_w], 640
        mov     word ptr [scr_h], 480
        mov     word ptr [scr_bpp], 16
8:      xor     ax, ax                  # palettized iff 8 bpp
        cmp     word ptr [scr_bpp], 8
        jne     9f
        inc     ax
9:      mov     [palettized], ax
        pop     es
        popad
        ret

# vxd_call: ARTYVDD's API, function AX (0: our ASVGA mode is off / changing, 1: it is on).
# Without ARTYVDD (or an older one) nothing happens. Preserves registers.
vxd_call:
        pusha
        push    es
        mov     bx, [vxd_api]
        or      bx, [vxd_api+2]
        jz      9f
        call    dword ptr [vxd_api]
9:      pop     es
        popa
        ret

# set_mode: program scr_w x scr_h x scr_bpp with the linear framebuffer. CF set if no ASVGA.
set_mode:
        push    ax
        push    bx
        xor     ax, ax                  # ARTYVDD: our mode is changing, hands off
        call    vxd_call
        xor     bx, bx                  # ID
        call    asvga_get
        cmp     ax, 0xB0C0
        jb      9f
        cmp     ax, 0xB0C6
        ja      9f
        mov     bx, 4                   # disable while programming
        xor     ax, ax
        call    asvga_set
        mov     bx, 1
        mov     ax, [scr_w]
        call    asvga_set
        mov     bx, 2
        mov     ax, [scr_h]
        call    asvga_set
        mov     bx, 3
        mov     ax, [scr_bpp]
        call    asvga_set
        mov     bx, 6                   # virtual width / height
        mov     ax, [scr_w]
        call    asvga_set
        mov     bx, 7
        mov     ax, [scr_h]
        call    asvga_set
        mov     bx, 5                   # bank, x/y offset
        xor     ax, ax
        call    asvga_set
        mov     bx, 8
        call    asvga_set
        mov     bx, 9
        call    asvga_set
        mov     bx, 4                   # enabled + linear framebuffer (+ 8-bit DAC)
        mov     ax, 0x41
        cmp     word ptr [palettized], 0
        je      1f
        or      ax, 0x20
1:      call    asvga_set
        mov     ax, 1                   # ARTYVDD: our mode is on (it keeps it on)
        call    vxd_call
        clc
        jmp     8f
9:      stc
8:      pop     bx
        pop     ax
        ret

# map_regs: map the blitter's register page (E0FFF000h, 4 KB) -> [reg_sel], and find the blitter there (ID 2D42h
# in the high word of the first register) -> [blt_ok]. No blitter, or a mapping failure: blt_ok stays 0.
map_regs:
        .ifdef TXTWHY
        push    ax
        mov     al, 'R'
        out     0xE9, al
        pop     ax
        .endif
        push    eax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        push    es
        cmp     word ptr [reg_sel], 0
        jne     5f
        mov     ax, 0x0800              # DPMI: physical address mapping
        mov     bx, BLT_REGS_HI
        mov     cx, BLT_REGS_LO
        xor     si, si
        mov     di, 0x1000
        int     0x31
        jc      9f
        .ifdef TXTWHY                   # ('L' + the linear address DPMI gave)
        push    eax
        mov     al, 'L'
        out     0xE9, al
        mov     ax, bx
        shl     eax, 16
        mov     ax, cx
        call    why_hex32
        pop     eax
        .endif
        mov     dx, cx                  # (BX:CX = linear)
        mov     si, bx
        mov     ax, 0x0000              # DPMI: allocate one descriptor
        mov     cx, 1
        int     0x31
        jc      9f
        mov     [reg_sel], ax
        mov     bx, ax
        mov     ax, 0x0007              # DPMI: set segment base
        mov     cx, si
        int     0x31
        jc      9f
        mov     ax, 0x0008              # DPMI: set segment limit (4 KB - 1)
        xor     cx, cx
        mov     dx, 0x0FFF
        int     0x31
        jc      9f
5:      mov     es, [reg_sel]
        mov     eax, es:[BR_CMD]
        mov     [blt_ver], ah           # (the version byte: 3 = the copy engine too)
        .ifdef TXTWHY                   # (diagnostic: 'V' + the register as 8 hex digits)
        push    eax
        mov     al, 'V'
        out     0xE9, al
        pop     eax
        call    why_hex32
        push    eax                     # (' ' + all 8 registers, then 'F' + VRAM's last dword page for comparison)
        push    ebx
        xor     ebx, ebx
3:      mov     al, ' '
        out     0xE9, al
        mov     eax, es:[bx]
        call    why_hex32
        add     bx, 4
        cmp     bx, 0x20
        jb      3b
        push    es
        mov     es, [fb_sel]
        mov     al, 'F'
        out     0xE9, al
        mov     ebx, 0x1FF000
        mov     eax, es:[ebx]
        call    why_hex32
        mov     al, ' '
        out     0xE9, al
        mov     eax, es:[ebx+4]
        call    why_hex32
        pop     es
        mov     al, 'G'                 # (a fresh selector: base = the linear, again)
        out     0xE9, al
        mov     eax, es:[BR_CMD]
        call    why_hex32
        pop     ebx
        pop     eax
        .endif
        shr     eax, 16
        .ifdef BLT_FAKE                 # (debug, QEMU: pretend the blitter is there, with the copy engine)
        mov     ax, 0x2D42
        mov     byte ptr [blt_ver], 4
        .endif
        cmp     ax, 0x2D42
        jne     9f
        .ifdef NOACCEL                  # (debug: never use the blitter - the DIB engine draws everything, software cursor)
        jmp     9f
        .endif
        mov     byte ptr [blt_ok], 1
        lea     si, msg_blt
        call    log
        cmp     byte ptr [blt_ver], 5   # mono expansion (text): version 5 and up
        jb      9f
        mov     byte ptr [txt_mode], 1
9:
        .ifdef TXTWHY                   # ('t' + txt_mode, 'k' + blt_ok when map_regs ends)
        push    ax
        mov     al, 't'
        out     0xE9, al
        mov     al, [txt_mode]
        add     al, '0'
        out     0xE9, al
        mov     al, 'k'
        out     0xE9, al
        mov     al, [blt_ok]
        add     al, '0'
        out     0xE9, al
        pop     ax
        .endif
        .ifdef BLT_SOFT                 # (debug, QEMU: text through DIB_ExtTextOutExt, drawn by txt_soft)
        mov     byte ptr [txt_mode], 2
        .endif
        pop     es
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     eax
        ret

# map_fb: map the framebuffer and allocate a selector for it -> [fb_sel]. CF on error.
map_fb:
        push    ax
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        cmp     word ptr [fb_sel], 0
        jne     8f
        # (D3 H3) the video memory ASVGA reports (index 10, 64 KB units = the mapping's high word): core 3 255 (the
        # 16 MB window less its last 64 KB, which holds the blitter's register page), core 2 32; at most 255, 0 = 2 MB
        mov     dx, 0x1CE
        mov     ax, 10
        out     dx, ax
        inc     dx
        in      ax, dx
        test    ax, ax
        jnz     1f
        mov     ax, FB_SIZE_HI
1:      cmp     ax, 255
        jbe     1f
        mov     ax, 255
1:      mov     [fb_units], ax
        mov     ax, 0x0800              # DPMI: physical address mapping
        mov     bx, FB_PHYS_HI
        xor     cx, cx
        mov     si, [fb_units]
        xor     di, di
        .ifdef TXTWHY                   # ('<' + SI:DI BX:CX going in)
        push    eax
        mov     al, '<'
        out     0xE9, al
        mov     ax, si
        shl     eax, 16
        mov     ax, di
        call    why_hex32
        mov     ax, bx
        shl     eax, 16
        mov     ax, cx
        call    why_hex32
        pop     eax
        .endif
        int     0x31
        .ifdef TXTWHY                   # ('M' + flags, BX:CX, SI:DI as DPMI returned them)
        pushf
        push    eax
        pushf
        mov     al, 'M'
        out     0xE9, al
        pop     ax
        call    why_hex32
        mov     ax, bx
        shl     eax, 16
        mov     ax, cx
        call    why_hex32
        mov     ax, si
        shl     eax, 16
        mov     ax, di
        call    why_hex32
        pop     eax
        popf
        .endif
        jc      9f
        mov     [fb_lin], cx
        mov     [fb_lin+2], bx
        mov     ax, 0x0000              # DPMI: allocate one descriptor
        mov     cx, 1
        int     0x31
        jc      9f
        mov     [fb_sel], ax
        mov     bx, ax
        mov     ax, 0x0007              # DPMI: set segment base
        mov     cx, [fb_lin+2]
        mov     dx, [fb_lin]
        int     0x31
        jc      9f
        .ifdef TXTWHY                   # ('S' + the selector's base read back: DPMI 0006h)
        push    eax
        push    cx
        push    dx
        mov     ax, 0x0006
        int     0x31
        mov     al, 'S'
        out     0xE9, al
        mov     ax, cx
        shl     eax, 16
        mov     ax, dx
        call    why_hex32
        pop     dx
        pop     cx
        pop     eax
        .endif
        mov     ax, 0x0008              # DPMI: set segment limit (the mapping - 1, page granular)
        mov     cx, [fb_units]
        dec     cx
        mov     dx, 0xFFFF
        int     0x31
        jc      9f
8:      clc
        jmp     7f
9:      stc
7:      pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

# set_dac: load DAC entries [AX, AX + CX) from the colour table (RGBQUADs at lp_ctab)
set_dac:
        push    ax
        push    cx
        push    dx
        push    si
        push    es
        jcxz    9f
        les     si, dword ptr [lp_ctab]
        mov     dx, ax
        shl     dx, 2
        add     si, dx
        mov     dx, DAC_WINDEX
        out     dx, al
        inc     dx
1:      mov     al, es:[si+2]           # red
        out     dx, al
        mov     al, es:[si+1]           # green
        out     dx, al
        mov     al, es:[si]             # blue
        out     dx, al
        add     si, 4
        loop    1b
9:      pop     es
        pop     si
        pop     dx
        pop     cx
        pop     ax
        ret

# ================================================================ DLL entry

        .globl  DriverInit
DriverInit:                             # DS = DGROUP (set by the loader)
        push    si
        push    di
        push    es
        lea     si, msg_init
        call    log
        mov     ax, 0x1684              # VDD API entry point
        mov     bx, VDD_ID
        xor     di, di
        mov     es, di
        int     0x2F
        mov     [vdd_entry], di
        mov     [vdd_entry+2], es
        mov     ax, 0x1683              # current VM handle
        int     0x2F
        mov     [vm_handle], bx
        mov     ax, 0x1684              # ARTYVDD's API (by name: it has no device ID)
        xor     bx, bx
        push    ds
        pop     es
        lea     di, str_vxd
        int     0x2F
        mov     ax, es                  # not found: 0:0, or ES:DI unchanged (no lookup by name)
        or      ax, di
        jz      1f
        mov     ax, ds
        mov     bx, es
        cmp     ax, bx
        jne     2f
        lea     ax, str_vxd
        cmp     ax, di
        je      1f
2:      mov     [vxd_api], di
        mov     [vxd_api+2], es
1:
        pop     es
        pop     di
        pop     si
        mov     ax, 1
        retf

# ================================================================ BitBlt: solid fills on the screen by the blitter
# BitBlt(lpDestDev, DestX, DestY, lpSrcDev, SrcX, SrcY, xExt, yExt, Rop3, lpPBrush, lpDrawMode)
#   [bp+34] lpDestDev  [bp+32] DestX  [bp+30] DestY  [bp+26] lpSrcDev  [bp+24] SrcX  [bp+22] SrcY
#   [bp+20] xExt  [bp+18] yExt  [bp+14] Rop3  [bp+10] lpPBrush  [bp+6] lpDrawMode
# The blitter (blt2d.v, ports 2A0h-2BFh, docs/ACCEL_2D.md) does PATCOPY with a solid colour brush, BLACKNESS and
# WHITENESS onto the screen; everything else - and any machine without the blitter - goes to the DIB engine.
# Synchronous: the blitter is idle again before we return. The software cursor is excluded around the fill.
# BR_STATUS: EAX = the blitter's ID / STATUS, read as two words. Not one dword: core 2 (C7 store-to-load forwarding)
# hands a dword load of the address just written by a dword store the stored value, without reading the register -
# the CMD just written (e.g. 00000005) instead of 2D42xxxx, and acceleration went off (#41: after that every cursor
# was the DIB engine's). A load of another size is not forwarded. ES = reg_sel.
        .macro  BR_STATUS
        mov     ax, es:[BR_CMD+2]
        shl     eax, 16
        mov     ax, es:[BR_CMD]
        .endm
        .macro  BLT_DROP                # (D4) release the blitter lock (blt_grab)
        mov     word ptr [dd_blk+B_LOCK], 0
        .endm

        .set BR_CMD, 0x00               # CMD (write) / ID + STATUS (read)
        .set BR_DST, 0x04
        .set BR_SRC, 0x08
        .set BR_PITCH, 0x0C
        .set BR_SIZE, 0x10
        .set BR_COLOR, 0x14
        .set BR_BG, 0x18
        .set COLORSOLID, 0x01           # DIB engine brush flag: a solid (undithered) colour
EXP_BitBlt_1:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        pushad
        MOV_AX_DGROUP
        mov     ds, ax
        .ifdef OPSTAT
        inc     word ptr [fw_cnt+2*1]   # BitBlt calls
        .endif
        .ifdef CLKLOG                   # ('B' rop, x, y, w, h, dest device seg:off, source seg, screen PDevice seg:off)
        mov     ax, [bp+30]
        add     ax, [bp+18]
        call    clk_in
        jnc     97f
        mov     al, 'B'
        out     0xE9, al
        mov     ax, [bp+16]
        call    loghex
        mov     ax, [bp+32]
        call    loghex
        mov     ax, [bp+30]
        call    loghex
        mov     ax, [bp+20]
        call    loghex
        mov     ax, [bp+18]
        call    loghex
        mov     ax, [bp+36]
        call    loghex
        mov     ax, [bp+34]
        call    loghex
        mov     ax, [bp+28]
        call    loghex
        mov     ax, [lp_pdev+2]
        call    loghex
        mov     ax, [lp_pdev]
        call    loghex
        call    lognl
97:
        .endif
        mov     ax, [bp+34]             # the destination is the screen PDevice, and the screen is ours
        cmp     ax, [lp_pdev]
        jne     bb_fwd
        mov     ax, [bp+36]
        cmp     ax, [lp_pdev+2]
        jne     bb_fwd
        mov     ax, [bp+16]             # Rop3, high word: the ROP index
        .ifndef NOLOG
        cmp     ax, 0x00F0              # (log the first brushes of screen PATCOPYs: the layout check)
        jne     1f
        cmp     byte ptr [bb_logn], 0
        je      1f
        dec     byte ptr [bb_logn]
        les     bx, [bp+10]
        lea     si, msg_brush
        call    log
        mov     ax, es:[bx]
        call    loghex
        mov     ax, es:[bx+2]
        call    loghex
        mov     ax, es:[bx+4]
        call    loghex
        mov     ax, es:[bx+6]
        call    loghex
        mov     ax, es:[bx+8]
        call    loghex
        call    lognl
        .ifdef BLT_PROBE                # (debug: the cursor-exclusion calls the accelerated path makes)
        lea     si, msg_pb1
        call    log
        push    word ptr [bp+36]
        push    word ptr [bp+34]
        push    word ptr [bp+32]
        push    word ptr [bp+30]
        mov     ax, [bp+32]
        add     ax, [bp+20]
        dec     ax
        push    ax
        mov     ax, [bp+30]
        add     ax, [bp+18]
        dec     ax
        push    ax
        push    CURSOREXCLUDE
        call    dword ptr [p_begin_access]
        lea     si, msg_pb2
        call    log
        push    word ptr [bp+36]
        push    word ptr [bp+34]
        push    CURSOREXCLUDE
        call    dword ptr [p_end_access]
        lea     si, msg_pb3
        call    log
        .endif
        mov     ax, [bp+16]
1:
        .endif
        cmp     byte ptr [blt_ok], 0
        je      bb_fwd
        les     bx, dword ptr [lp_pdev]
        test    word ptr es:[bx+deFlags], BUSY
        jnz     bb_fwd
        xor     edi, edi                # EDI: the colour
        cmp     ax, 0x0000              # BLACKNESS
        je      2f
        dec     di                      # WHITENESS: all ones (16 bpp white; 8 bpp: index 255, white)
        cmp     ax, 0x00FF
        je      2f
        cmp     ax, 0x00CC              # SRCCOPY: screen to screen (the copy engine)
        je      bb_copy
        cmp     ax, 0x00F0              # PATCOPY: a solid colour brush
        jne     bb_fwd
        les     bx, [bp+10]
        mov     cx, es
        test    cx, cx
        jz      bb_fwd
        test    byte ptr es:[bx], COLORSOLID
        jz      bb_fwd
        cmp     word ptr [scr_bpp], 16  # (8 bpp: the brush's colour encoding is not checked yet - DIB engine)
        jne     bb_fwd
        call    brush_pix               # the brush colour (COLORREF) -> the pixel the DIB engine draws for it
2:      mov     cx, [bp+20]             # extents positive, inside the screen
        test    cx, cx
        jle     bb_fwd
        mov     dx, [bp+18]
        test    dx, dx
        jle     bb_fwd
        mov     ax, [bp+32]
        test    ax, ax
        js      bb_fwd
        add     ax, cx
        cmp     ax, [scr_w]
        ja      bb_fwd
        mov     ax, [bp+30]
        test    ax, ax
        js      bb_fwd
        add     ax, dx
        cmp     ax, [scr_h]
        ja      bb_fwd
        # exclude the cursor from the rectangle - only the DIB engine's software cursor needs it: with the hardware
        # cursor there is nothing to exclude, and the two far calls cost more than a small fill (CrystalMark 2D
        # Square: 55 accelerated vs 64 with the DIB engine drawing, 2 Dec 2026)
        cmp     byte ptr [hw_cur], 0
        jne     81f
        push    word ptr [bp+36]
        push    word ptr [bp+34]
        push    word ptr [bp+32]
        push    word ptr [bp+30]
        mov     ax, [bp+32]
        add     ax, [bp+20]
        dec     ax
        push    ax
        mov     ax, [bp+30]
        add     ax, [bp+18]
        dec     ax
        push    ax
        push    CURSOREXCLUDE
        call    dword ptr [p_begin_access]
81:
        # the registers through their memory mapping (reg_sel): DST = y * pitch + x * bytes per pixel; PITCH;
        # SIZE; COLOR; CMD (fill, 16 bpp?) - memory writes, in order (the CPU's write queue keeps them in order)
        mov     es, [reg_sel]
        call    blt_grab
        movzx   ebx, word ptr [scr_w]
        movzx   eax, word ptr [bp+32]
        cmp     word ptr [scr_bpp], 16
        jne     3f
        shl     ebx, 1
        shl     eax, 1
3:      movzx   ecx, word ptr [bp+30]
        imul    ecx, ebx
        add     eax, ecx
        mov     es:[BR_DST], eax
        mov     es:[BR_PITCH], ebx
        mov     ax, [bp+18]
        shl     eax, 16
        mov     ax, [bp+20]
        mov     es:[BR_SIZE], eax
        movzx   eax, di
        mov     es:[BR_COLOR], eax
        mov     eax, 1
        cmp     word ptr [scr_bpp], 16
        jne     4f
        or      al, 4
4:      mov     es:[BR_CMD], eax
        BLT_DROP
        mov     ecx, 0x00400000         # wait until done - at most ~4M polls, and only while the reads carry the
5:                                      # blitter's ID: otherwise acceleration goes off and the DIB engine draws
        .ifdef BLT_FAKE                 # (debug, QEMU: pretend a blitter that is idle at once)
        mov     eax, 0x2D420200
        .else
        BR_STATUS
        .endif
        mov     ebx, eax
        shr     ebx, 16
        cmp     bx, 0x2D42
        jne     7f
        test    al, 1
        jz      6f
        dec     ecx
        jnz     5b
7:      BLTFAIL 'F'
        mov     byte ptr [blt_ok], 0
        mov     dword ptr [dd_blk+B_BLT], 0     # (the DirectDraw HAL's blits too)
        mov     es:[BR_COLOR], eax      # marks for BLTSTAT.COM: COLOR = the last status read, BG = DEAD
        mov     dword ptr es:[BR_BG], 0xDEAD
6:      cmp     byte ptr [hw_cur], 0    # (no exclusion with the hardware cursor: above)
        jne     82f
        push    word ptr [bp+36]        # DIB_EndAccess(lpDevice, CURSOREXCLUDE)
        push    word ptr [bp+34]
        push    CURSOREXCLUDE
        call    dword ptr [p_end_access]
82:
        cmp     byte ptr [blt_ok], 0
        je      bb_fwd
        .ifdef BLT_FAKE
        lea     si, msg_fk
        call    log
        .endif
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    32
# SRCCOPY, screen to screen: the source is the screen PDevice too; both rectangles inside the screen. The cursor is
# excluded from the whole screen meanwhile (the rectangles may be anywhere).
bb_copy:
        cmp     byte ptr [blt_ver], 3   # (the copy engine: version 3 and up)
        jb      bb_fwd
        mov     ax, [bp+26]
        cmp     ax, [lp_pdev]
        jne     bb_mem
        mov     ax, [bp+28]
        cmp     ax, [lp_pdev+2]
        jne     bb_mem
        mov     cx, [bp+20]             # extents positive
        test    cx, cx
        jle     bb_fwd
        mov     dx, [bp+18]
        test    dx, dx
        jle     bb_fwd
        mov     ax, [bp+32]             # destination inside the screen
        test    ax, ax
        js      bb_fwd
        add     ax, cx
        cmp     ax, [scr_w]
        ja      bb_fwd
        mov     ax, [bp+30]
        test    ax, ax
        js      bb_fwd
        add     ax, dx
        cmp     ax, [scr_h]
        ja      bb_fwd
        mov     ax, [bp+24]             # source inside the screen
        test    ax, ax
        js      bb_fwd
        add     ax, cx
        cmp     ax, [scr_w]
        ja      bb_fwd
        mov     ax, [bp+22]
        test    ax, ax
        js      bb_fwd
        add     ax, dx
        cmp     ax, [scr_h]
        ja      bb_fwd
        cmp     byte ptr [hw_cur], 0    # (the software cursor only, as for fills)
        jne     83f
        push    word ptr [bp+36]        # DIB_BeginAccess(lpDevice, 0, 0, w - 1, h - 1, CURSOREXCLUDE)
        push    word ptr [bp+34]
        push    0
        push    0
        mov     ax, [scr_w]
        dec     ax
        push    ax
        mov     ax, [scr_h]
        dec     ax
        push    ax
        push    CURSOREXCLUDE
        call    dword ptr [p_begin_access]
83:
        mov     es, [reg_sel]
        call    blt_grab
        movzx   ebx, word ptr [scr_w]   # EBX = pitch
        movzx   eax, word ptr [bp+32]   # DST = y * pitch + x * bytes per pixel
        movzx   esi, word ptr [bp+24]   # SRC likewise
        cmp     word ptr [scr_bpp], 16
        jne     1f
        shl     ebx, 1
        shl     eax, 1
        shl     esi, 1
1:      movzx   ecx, word ptr [bp+30]
        imul    ecx, ebx
        add     eax, ecx
        mov     es:[BR_DST], eax
        movzx   ecx, word ptr [bp+22]
        imul    ecx, ebx
        add     esi, ecx
        mov     es:[BR_SRC], esi
        mov     eax, ebx                # PITCH: source and destination both the screen's
        shl     eax, 16
        mov     ax, bx
        mov     es:[BR_PITCH], eax
        mov     ax, [bp+18]
        shl     eax, 16
        mov     ax, [bp+20]
        mov     es:[BR_SIZE], eax
        mov     eax, 2                  # CMD: copy
        cmp     word ptr [scr_bpp], 16
        jne     2f
        or      al, 4
2:      mov     es:[BR_CMD], eax
        BLT_DROP
        mov     ecx, 0x00400000         # wait until done (as for fills: give up -> acceleration off)
3:
        .ifdef BLT_FAKE
        mov     eax, 0x2D420400
        .else
        BR_STATUS
        .endif
        mov     ebx, eax
        shr     ebx, 16
        cmp     bx, 0x2D42
        jne     4f
        test    al, 1
        jz      5f
        dec     ecx
        jnz     3b
4:      BLTFAIL 'C'
        mov     byte ptr [blt_ok], 0
        mov     dword ptr [dd_blk+B_BLT], 0     # (the DirectDraw HAL's blits too)
        mov     es:[BR_COLOR], eax
        mov     dword ptr es:[BR_BG], 0xDEAD
5:      cmp     byte ptr [hw_cur], 0
        jne     84f
        push    word ptr [bp+36]        # DIB_EndAccess(lpDevice, CURSOREXCLUDE)
        push    word ptr [bp+34]
        push    CURSOREXCLUDE
        call    dword ptr [p_end_access]
84:     cmp     byte ptr [blt_ok], 0
        je      bb_fwd
        .ifdef BLT_FAKE
        lea     si, msg_fkc
        call    log
        .endif
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    32
bb_fwd: popad
        pop     es
        pop     ds
        pop     bp
        JMPIMP  DIBENG, 1

# ---- SRCCOPY from a memory bitmap (DIB engine DIBENGINE, 16 bpp, top-down) to the screen: the blitter reads it from
# system RAM through a page table (blitter version 6, CMD bit 4: blt2d.v "paged source"). ARTYVDD (API AX = 2,
# _CopyPageTable) gives the physical pages of the source rows; all present, at most 512 of them (2 MB), else the DIB
# engine as before. Needs the hardware cursor (no exclusion). CrystalMark 2D Square / Image draw off-screen and
# copy it to the screen this way (24 Nov 2026).
        .set deWidth, 2
        .set deHeight, 4
        .set deBitsPixel, 9
        .set deDeltaScan, 14
        .set deBitsOffset, 22
        .set deBitsSelector, 26
bb_mem:
        .ifdef OPSTAT
        inc     word ptr [op_cnt+14]    # memory -> screen copies asked for
        .endif
        .ifdef NOMEMBLT                 # (test build: memory -> screen copies by the DIB engine, not the blitter)
        jmp     bm_rej1
        .endif
        cmp     byte ptr [blt_ver], 6
        jb      bm_rej1
        cmp     byte ptr [hw_cur], 0
        je      bm_rej1
        cmp     word ptr [scr_bpp], 16
        jne     bm_rej1
        mov     ax, [vxd_api]
        or      ax, [vxd_api+2]
        jz      bm_rej1
        les     bx, [bp+26]             # the source: a 16 bpp DIB engine bitmap, top-down
        mov     ax, es
        test    ax, ax
        jz      bm_rej1
        cmp     byte ptr es:[bx+deBitsPixel], 16
        jne     bm_rej1
        mov     eax, es:[bx+deDeltaScan]
        test    eax, eax
        jle     bm_rej1
        cmp     eax, 0xFFFF
        ja      bm_rej1
        mov     [bm_delta], eax
        mov     cx, [bp+20]             # extents positive; the destination inside the screen; the source inside
        test    cx, cx                  # the bitmap
        jle     bm_rej2
        mov     dx, [bp+18]
        test    dx, dx
        jle     bm_rej2
        mov     ax, [bp+32]
        test    ax, ax
        js      bm_rej2
        add     ax, cx
        cmp     ax, [scr_w]
        ja      bm_rej2
        mov     ax, [bp+30]
        test    ax, ax
        js      bm_rej2
        add     ax, dx
        cmp     ax, [scr_h]
        ja      bm_rej2
        mov     ax, [bp+24]
        test    ax, ax
        js      bm_rej2
        add     ax, cx
        cmp     ax, es:[bx+deWidth]
        ja      bm_rej2
        mov     ax, [bp+22]
        test    ax, ax
        js      bm_rej2
        add     ax, dx
        cmp     ax, es:[bx+deHeight]
        ja      bm_rej2
        mov     eax, es:[bx+deBitsOffset]
        mov     [bm_lin], eax
        push    word ptr es:[bx+deBitsSelector]
        CALLIMP KERNEL, 186             # GetSelectorBase -> DX:AX
        shl     edx, 16
        mov     dx, ax
        add     [bm_lin], edx           # the bits' linear address
        cmp     dword ptr [pt_lin], 0   # the page buffer's linear address (once)
        jne     1f
        push    ds
        CALLIMP KERNEL, 186
        shl     edx, 16
        mov     dx, ax
        add     edx, offset pt_buf
        mov     [pt_lin], edx
1:      movzx   eax, word ptr [bp+22]   # start = bits + y * delta + x * 2
        imul    eax, [bm_delta]
        movzx   ecx, word ptr [bp+24]
        lea     eax, [eax+ecx*2]
        add     eax, [bm_lin]
        mov     [bm_start], eax
        movzx   ecx, word ptr [bp+18]   # end = start + (h - 1) * delta + w * 2 - 1
        dec     ecx
        imul    ecx, [bm_delta]
        movzx   edx, word ptr [bp+20]
        lea     ecx, [ecx+edx*2-1]
        add     ecx, eax
        shr     eax, 12                 # pages
        shr     ecx, 12
        sub     ecx, eax
        inc     ecx
        cmp     ecx, 512
        ja      bm_rej3
        mov     edx, ecx                # ARTYVDD: the PTEs of ECX pages from page EAX into pt_buf
        mov     ecx, eax
        mov     esi, [pt_lin]
        push    edx
        mov     ax, 2
        call    dword ptr [vxd_api]
        pop     edx
        cmp     ax, 1
        jne     bm_rej4
        mov     es, [reg_sel]           # the page table into the blitter's buffer
        call    blt_grab
        xor     bx, bx
        lea     si, pt_buf
2:      mov     eax, [si]
        and     eax, 0xFFFFF000
        mov     es:[bx+BR_MONO], eax
        add     bx, 4
        add     si, 4
        dec     edx
        jnz     2b
        movzx   ebx, word ptr [scr_w]   # DST = y * pitch + x * 2
        shl     ebx, 1
        movzx   eax, word ptr [bp+32]
        shl     eax, 1
        movzx   ecx, word ptr [bp+30]
        imul    ecx, ebx
        add     eax, ecx
        mov     es:[BR_DST], eax
        mov     eax, [bm_start]         # SRC: the offset in the first page
        and     eax, 0x0FFF
        mov     es:[BR_SRC], eax
        mov     eax, [bm_delta]         # PITCH: source (high), screen
        shl     eax, 16
        mov     ax, bx
        mov     es:[BR_PITCH], eax
        mov     ax, [bp+18]
        shl     eax, 16
        mov     ax, [bp+20]
        mov     es:[BR_SIZE], eax
        mov     eax, 0x16               # CMD: copy, 16 bpp, paged source
        call    blt_run
        jc      bb_fwd                  # (the blitter stopped answering: acceleration is off now)
        .ifdef OPSTAT
        inc     word ptr [op_cnt+24]    # done
        .endif
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    32
bm_rej1:                                # (OPSTAT: no blitter 6 / cursor / bpp / VxD / not a 16 bpp top-down bitmap)
        .ifdef OPSTAT
        inc     word ptr [op_cnt+16]
        .endif
        jmp     bb_fwd
bm_rej2:                                # (outside the screen or the bitmap)
        .ifdef OPSTAT
        inc     word ptr [op_cnt+18]
        .endif
        jmp     bb_fwd
bm_rej3:                                # (more than 512 pages)
        .ifdef OPSTAT
        inc     word ptr [op_cnt+20]
        .endif
        jmp     bb_fwd
bm_rej4:                                # (a page not present)
        .ifdef OPSTAT
        inc     word ptr [op_cnt+22]
        .endif
        jmp     bb_fwd

# ================================================================ text: mono -> colour expansion (blitter version 5)
# ExtTextOut on the screen goes to the DIB engine's DIB_ExtTextOutExt (ordinal 403) with our two callbacks: the
# engine does the fonts, the layout and the clipping, builds the string as a 1-bpp bitmap in RAM and calls
#   DrawTextBitmap(lpDestDev, lpMonoBuffer, Flags, BgColor, FgColor, x, y, WidthBytes, Height, lpClipRect)
#   DrawOpaqueRect(lpDestDev, BgColor, x, y, xExt, yExt)
# (Win95 DDK, DrawTextBitmapProc / DrawOpaqueRectProc; colours are physical). The bitmap goes into the blitter's
# 2 KB bit buffer (E0FFF800h) a band of rows at a time and the blitter expands it (CMD 3: transparent / opaque), the
# rectangle is a blitter fill. Synchronous like BitBlt. Only with the hardware cursor (nothing to exclude); other
# devices, a busy screen, no blitter: the plain DIB_ExtTextOut. If the blitter stops answering mid-call, txt_soft
# draws the rest (and acceleration goes off). BLT_SOFT builds (QEMU) draw everything with txt_soft.
        .set BR_MONO, 0x800             # the bit buffer on the register page
        .set TRANSPARENT, 1             # DrawTextBitmap's Flags bit 0: transparent - only the 1 bits are drawn; clear:
                                        # opaque, the 0 bits in BgColor (DIB_ExtTextOutExt passes 1 for icon labels and
                                        # 0 for ETO_OPAQUE text such as the taskbar clock, whose cell it leaves to us).
                                        # It was tested as == 2 (opaque), so text never painted its background: the
                                        # clock's new digits over the old ones (board log, 2 Dec 2026)
# ExtTextOut(lpDestDev, wDestXOrg, wDestYOrg, lpClipRect, lpString, wCount, lpFontInfo, lpDrawMode, lpTextXForm,
#            lpCharWidths, lpOpaqueRect, wOptions)   [bp+42] lpDestDev ... [bp+6] wOptions (40 bytes)
EXP_ExtTextOut_14:
        push    bp
        mov     bp, sp
        push    ds
        push    bx
        MOV_AX_DGROUP
        mov     ds, ax
        .ifdef CLKLOG                   # ('E' x, y, count, options, dest seg:off [, opaque rect l t r b])
        mov     byte ptr [clk_f], 0
        mov     ax, [bp+38]
        add     ax, 8
        call    clk_in
        jnc     97f
        mov     byte ptr [clk_f], 1
        mov     al, 'E'
        out     0xE9, al
        mov     ax, [bp+40]
        call    loghex
        mov     ax, [bp+38]
        call    loghex
        mov     ax, [bp+28]
        call    loghex
        mov     ax, [bp+6]
        call    loghex
        mov     ax, [bp+44]
        call    loghex
        mov     ax, [bp+42]
        call    loghex
        push    es
        les     bx, [bp+8]
        mov     ax, es
        or      ax, bx
        jz      96f
        mov     ax, es:[bx]
        call    loghex
        mov     ax, es:[bx+2]
        call    loghex
        mov     ax, es:[bx+4]
        call    loghex
        mov     ax, es:[bx+6]
        call    loghex
96:     pop     es
        call    lognl
97:
        .endif
        mov     al, [txt_mode]
        cmp     al, 0
        mov     ah, 'm'
        je      eto_why
        cmp     al, 2
        je      1f
        cmp     byte ptr [blt_ok], 0
        mov     ah, 'b'
        je      eto_why
        cmp     byte ptr [hw_cur], 0
        mov     ah, 'c'
        je      eto_why
1:      mov     ax, [bp+42]             # the screen
        cmp     ax, [lp_pdev]
        mov     ah, 'd'
        jne     eto_why
        mov     ax, [bp+44]
        cmp     ax, [lp_pdev+2]
        mov     ah, 'd'
        jne     eto_why
        les     bx, dword ptr [lp_pdev]
        test    word ptr es:[bx+deFlags], BUSY
        mov     ah, 'B'
        jnz     eto_why
        .ifdef TXTWHY
        mov     ah, 'T'
        call    eto_note
        .endif
        .ifdef CLKLOG
        mov     ah, 'T'
        call    clk_dec
        .endif
        pop     bx
        pop     ds
        pop     bp
        pop     bx                      # return address
        pop     cx
        MOV_AX_DGROUP
        mov     es, ax
        push    dword ptr es:[p_dtb]    # + lpDrawTextBitmap, lpDrawRect
        push    dword ptr es:[p_dor]
        push    cx
        push    bx
        JMPIMP  DIBENG, 403
eto_why:
        .ifdef CLKLOG
        call    clk_dec
        .endif
        .ifdef TXTWHY
        call    eto_note
        .endif
        jmp     eto_fwd
        .ifdef TXTWHY
# (TXTWHY) EAX as 8 hex digits on port E9
why_hex32:
        push    eax
        push    cx
        push    edx
        mov     edx, eax
        mov     cx, 8
1:      rol     edx, 4
        mov     al, dl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      out     0xE9, al
        loop    1b
        pop     edx
        pop     cx
        pop     eax
        ret
# (TXTWHY diagnostic) the first 40 ExtTextOut decisions as one letter each on port E9 (AH)
eto_note:                               # (a letter when it changes from the last call's, and every 256th call)
        inc     byte ptr [e_logn]
        jz      2f
        cmp     ah, [e_last]
        je      1f
2:      mov     [e_last], ah
        push    ax
        mov     al, ah
        out     0xE9, al
        pop     ax
1:      ret
        .endif
eto_fwd:
        pop     bx
        pop     ds
        pop     bp
        JMPIMP  DIBENG, 14

# txt_hw: ZF clear when the blitter draws (else txt_soft). DS = DGROUP.
txt_hw:
        cmp     byte ptr [txt_mode], 1
        jne     1f
        cmp     byte ptr [blt_ok], 0    # (ZF set: no blitter any more)
        ret
1:      push    ax                      # (ZF set)
        xor     ax, ax
        pop     ax
        ret

# (D4) The blitter is shared with the DirectDraw HAL (ARTYDD32, on game threads, without the Win16 lock): whoever
# writes its registers holds the lock word in the shared block (B_LOCK, taken with XCHG) from before the first
# register / bit-buffer write to just after the CMD write, and waits for the blitter to be idle once it has the
# lock - a HAL blit may still be running. GDI then waits for its own operation as before; the HAL does not wait
# (its blits run on). The HAL holds the lock only for its register writes and never waits while holding it, so the
# spin is short; after ~4M tries (a thread that died holding it) GDI takes it anyway. blt_grab: ES = reg_sel.
blt_grab:
        push    eax
        push    ebx
        push    ecx
        mov     ecx, 0x00400000
1:      mov     ax, 1
        xchg    ax, word ptr [dd_blk+B_LOCK]
        test    ax, ax
        jz      2f
        dec     ecx
        jnz     1b
2:      mov     ecx, 0x00400000         # idle (or the ID gone: the caller's own wait switches acceleration off)
3:      BR_STATUS
        mov     ebx, eax
        shr     ebx, 16
        cmp     bx, 0x2D42
        jne     4f
        test    al, 1
        jz      4f
        dec     ecx
        jnz     3b
4:      pop     ecx
        pop     ebx
        pop     eax
        ret

# blt_run: CMD = EAX (the other registers written), then wait until the blitter is idle. ES = reg_sel. CF: it did
# not finish, or reads lost its ID: acceleration off (blt_ok = 0; marks for BLTSTAT.COM as in BitBlt).
blt_run:
        push    eax
        push    ebx
        push    ecx
        mov     es:[BR_CMD], eax
        BLT_DROP
        mov     ecx, 0x00400000
1:      BR_STATUS
        mov     ebx, eax
        shr     ebx, 16
        cmp     bx, 0x2D42
        jne     2f
        test    al, 1                   # (CF = 0)
        jz      3f
        dec     ecx
        jnz     1b
2:      BLTFAIL 'R'
        mov     byte ptr [blt_ok], 0
        mov     dword ptr [dd_blk+B_BLT], 0     # (the DirectDraw HAL's blits too)
        mov     es:[BR_COLOR], eax
        mov     dword ptr es:[BR_BG], 0xDEAD
        stc
3:      pop     ecx
        pop     ebx
        pop     eax
        ret

# DrawTextBitmap: [bp+32] lpDestDev, [bp+28] lpMonoBuffer, [bp+26] Flags, [bp+22] BgColor, [bp+18] FgColor,
# [bp+16] x, [bp+14] y, [bp+12] WidthBytes, [bp+10] Height, [bp+6] lpClipRect (30 bytes). Returns TRUE.
txt_bitmap:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        pushad
        cld
        MOV_AX_DGROUP
        mov     ds, ax
        .ifndef NOLOG                   # (log the first calls; CLKLOG: those in the bottom 40 lines)
        .ifdef CLKLOG
        mov     ax, [bp+14]
        add     ax, [bp+10]
        call    clk_in
        jnc     1f
        .else
        cmp     byte ptr [t_logn], 0
        je      1f
        dec     byte ptr [t_logn]
        .endif
        lea     si, msg_txt
        call    log
        mov     ax, [bp+26]
        call    loghex
        mov     ax, [bp+20]
        call    loghex
        mov     ax, [bp+18]
        call    loghex
        mov     ax, [bp+24]
        call    loghex
        mov     ax, [bp+22]
        call    loghex
        mov     ax, [bp+16]
        call    loghex
        mov     ax, [bp+14]
        call    loghex
        mov     ax, [bp+12]
        call    loghex
        mov     ax, [bp+10]
        call    loghex
        les     bx, [bp+6]
        mov     ax, es
        or      ax, bx
        jz      2f
        mov     ax, es:[bx]
        call    loghex
        mov     ax, es:[bx+2]
        call    loghex
        mov     ax, es:[bx+4]
        call    loghex
        mov     ax, es:[bx+6]
        call    loghex
2:      call    lognl
1:
        .endif
        # the visible rectangle: the bitmap (x, y, WidthBytes * 8, Height) & the clip rectangle & the screen
        movsx   eax, word ptr [bp+16]   # EAX, ECX: left, top; EBX, EDX: right, bottom (exclusive)
        movzx   ebx, word ptr [bp+12]
        shl     ebx, 3
        add     ebx, eax
        movsx   ecx, word ptr [bp+14]
        movzx   edx, word ptr [bp+10]
        add     edx, ecx
        les     di, [bp+6]
        mov     si, es
        or      si, di
        jz      1f
        movsx   esi, word ptr es:[di]
        cmp     eax, esi
        jge     2f
        mov     eax, esi
2:      movsx   esi, word ptr es:[di+2]
        cmp     ecx, esi
        jge     3f
        mov     ecx, esi
3:      movsx   esi, word ptr es:[di+4]
        cmp     ebx, esi
        jle     4f
        mov     ebx, esi
4:      movsx   esi, word ptr es:[di+6]
        cmp     edx, esi
        jle     1f
        mov     edx, esi
1:      call    clip_screen
        jge     tb_done
        mov     [t_x0], ax              # the destination's first pixel; its bit in the bitmap's rows
        sub     bx, ax
        mov     [t_w], bx
        mov     [t_y0], cx
        sub     dx, cx
        mov     [t_h], dx
        sub     ax, [bp+16]
        mov     [t_sx], ax
        sub     cx, [bp+14]
        mov     [t_sy], cx
        mov     cx, [bp+12]
        mov     [t_wb], cx
        mov     ax, 2048                # rows per band: as many as fit in the bit buffer
        xor     dx, dx
        div     cx
        test    ax, ax
        jz      tb_done                 # (rows over 2 KB: not drawn - 16384 pixels wide)
        mov     [t_nb], ax
        mov     eax, [bp+18]
        mov     [t_fg], eax
        mov     eax, [bp+22]
        mov     [t_bg], eax
        mov     al, 3                   # CMD: expand, 16 bpp, opaque
        cmp     word ptr [scr_bpp], 16
        jne     1f
        or      al, 4
1:      test    byte ptr [bp+26], TRANSPARENT
        jnz     2f
        or      al, 8
2:      mov     [t_cmd], al
tb_band:
        cmp     word ptr [t_h], 0
        je      tb_done
        mov     cx, [t_nb]              # this band: t_n rows
        cmp     cx, [t_h]
        jbe     1f
        mov     cx, [t_h]
1:      mov     [t_n], cx
        mov     ax, [t_sy]              # its bits: the whole rows, into the buffer
        mul     word ptr [t_wb]
        add     ax, [bp+28]
        mov     si, ax
        mov     ax, [t_n]
        mul     word ptr [t_wb]
        mov     cx, ax
        call    txt_hw
        jz      2f
        mov     es, [reg_sel]
        call    blt_grab
        mov     di, BR_MONO
        jmp     3f
2:      push    ds
        pop     es
        lea     di, soft_buf
3:      push    ds
        mov     ds, [bp+30]
        mov     dx, cx
        shr     cx, 2
        rep     movsd
        mov     cx, dx
        and     cx, 3
        rep     movsb
        pop     ds
        call    t_dst                   # [s_dst], [s_pitch]
        call    txt_hw
        jz      5f
        mov     eax, [s_dst]
        mov     es:[BR_DST], eax
        movzx   eax, word ptr [t_sx]
        mov     es:[BR_SRC], eax
        movzx   eax, word ptr [t_wb]
        shl     eax, 16
        mov     ax, [s_pitch]
        mov     es:[BR_PITCH], eax
        mov     ax, [t_n]
        shl     eax, 16
        mov     ax, [t_w]
        mov     es:[BR_SIZE], eax
        mov     eax, [t_fg]
        mov     es:[BR_COLOR], eax
        mov     eax, [t_bg]
        mov     es:[BR_BG], eax
        movzx   eax, byte ptr [t_cmd]
        call    blt_run
        jnc     6f
        jmp     tb_band                 # (the blitter stopped: this band again, in software)
5:      call    txt_soft                # (software only: txt_hw answers as above, the lock was not taken)
6:      mov     ax, [t_n]
        add     [t_y0], ax
        add     [t_sy], ax
        sub     [t_h], ax
        jmp     tb_band
tb_done:
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    30

# DrawOpaqueRect: [bp+18] lpDestDev, [bp+14] BgColor, [bp+12] x, [bp+10] y, [bp+8] xExt, [bp+6] yExt (16 bytes)
txt_rect:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        pushad
        cld
        MOV_AX_DGROUP
        mov     ds, ax
        .ifndef NOLOG
        .ifdef CLKLOG
        mov     ax, [bp+10]
        add     ax, [bp+6]
        call    clk_in
        jnc     1f
        .else
        cmp     byte ptr [t_logr], 0
        je      1f
        dec     byte ptr [t_logr]
        .endif
        lea     si, msg_trect
        call    log
        mov     ax, [bp+16]
        call    loghex
        mov     ax, [bp+14]
        call    loghex
        mov     ax, [bp+12]
        call    loghex
        mov     ax, [bp+10]
        call    loghex
        mov     ax, [bp+8]
        call    loghex
        mov     ax, [bp+6]
        call    loghex
        call    lognl
1:
        .endif
        movsx   eax, word ptr [bp+12]
        movsx   ebx, word ptr [bp+8]
        add     ebx, eax
        movsx   ecx, word ptr [bp+10]
        movsx   edx, word ptr [bp+6]
        add     edx, ecx
        call    clip_screen
        jge     tr_done
        mov     [t_x0], ax
        sub     bx, ax
        mov     [t_w], bx
        mov     [t_y0], cx
        sub     dx, cx
        mov     [t_n], dx
        mov     eax, [bp+14]
        mov     [t_bg], eax
        mov     byte ptr [t_cmd], 0x0B  # (txt_soft: "opaque, no bits" = a fill with BG)
        mov     word ptr [t_wb], 0
        mov     word ptr [t_sx], 0
        call    t_dst
1:      call    txt_hw
        jz      2f
        mov     es, [reg_sel]
        call    blt_grab
        mov     eax, [s_dst]
        mov     es:[BR_DST], eax
        mov     eax, [s_pitch]
        mov     es:[BR_PITCH], eax
        mov     ax, [t_n]
        shl     eax, 16
        mov     ax, [t_w]
        mov     es:[BR_SIZE], eax
        mov     eax, [t_bg]
        mov     es:[BR_COLOR], eax
        mov     eax, 1                  # CMD: fill
        cmp     word ptr [scr_bpp], 16
        jne     3f
        or      al, 4
3:      call    blt_run
        jc      1b
        jmp     tr_done
2:      mov     eax, [t_bg]             # (any bits: opaque with FG = BG)
        mov     [t_fg], eax
        or      byte ptr [t_cmd], 4
        cmp     word ptr [scr_bpp], 16
        je      4f
        and     byte ptr [t_cmd], 0xFB
4:      call    txt_soft
tr_done:
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    16

# ================================================================ Output: rectangles by the blitter
# Output(lpDestDev, wStyle, wCount, lpPoints, lpPPen, lpPBrush, lpDrawMode, lpClipRect)
#   [bp+30] lpDestDev  [bp+28] wStyle  [bp+26] wCount  [bp+22] lpPoints  [bp+18] lpPPen  [bp+14] lpPBrush
#   [bp+10] lpDrawMode  [bp+6] lpClipRect   (28 bytes)
# GDIINFO advertises PC_RECTANGLE, so GDI sends a Rectangle() as one OS_RECTANGLE (before: one OS_SCANLINES call per
# row - 46k Output calls in CrystalMark 2D, 24 Nov 2026). Done by the blitter on the screen (16 bpp, blitter +
# hardware cursor, not BUSY, R2_COPYPEN): points[0] = (l, t), points[1] = (r, b); the interior [l, r-1) x [t, b-1)
# (GDI's rule: with a null pen the figure is a pixel smaller) in the brush colour (a solid colour brush; a hollow
# or no brush: none), then a 1-pixel border on columns l, r-1 and rows t, b-1 in the pen colour (a solid cosmetic
# pen: its physical colour; a null pen: none). Clipped to lpClipRect and the screen. Anything else goes to the DIB
# engine, which returns -1 for OS_RECTANGLE: GDI then draws it as before.
        .set OS_RECTANGLE, 6
        .set R2_COPYPEN, 13
        .set PS_NULL, 5
        .set BS_HOLLOW, 1
EXP_Output_8:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        pushad
        MOV_AX_DGROUP
        mov     ds, ax
        .ifdef OPSTAT
        inc     word ptr [op_cnt]       # calls
        mov     bx, [bp+28]             # style histogram (0-95)
        cmp     bx, 96
        jae     1f
        shl     bx, 1
        inc     word ptr [op_hist+bx]
1:      cmp     word ptr [bp+28], OS_RECTANGLE
        jne     2f
        inc     word ptr [op_cnt+2]     # rectangles
        cmp     byte ptr [op_ns], 8     # the first 8 rectangles are sampled
        jae     2f
        call    op_sample
2:
        .endif
        cmp     word ptr [bp+28], OS_RECTANGLE
        jne     op_fwd
        mov     si, 4                   # SI: the reject counter (OPSTAT), +2 per check
        mov     ax, [bp+30]             # the screen
        cmp     ax, [lp_pdev]
        jne     op_rej
        mov     ax, [bp+32]
        cmp     ax, [lp_pdev+2]
        jne     op_rej
        add     si, 2                   # 6: no blitter / software cursor / not 16 bpp / busy
        cmp     byte ptr [blt_ok], 0
        je      op_rej
        cmp     byte ptr [hw_cur], 0
        je      op_rej
        cmp     word ptr [scr_bpp], 16
        jne     op_rej
        les     bx, dword ptr [lp_pdev]
        test    word ptr es:[bx+deFlags], BUSY
        jnz     op_rej
        add     si, 2                   # 8: raster op
        les     bx, [bp+10]
        mov     ax, es
        test    ax, ax
        jz      op_rej
        cmp     word ptr es:[bx], R2_COPYPEN
        jne     op_rej
        add     si, 2                   # 10: the brush
        mov     byte ptr [of_hasb], 0
        les     bx, [bp+14]
        mov     ax, es
        test    ax, ax
        jz      3f
        cmp     word ptr es:[bx+2], BS_HOLLOW
        je      3f
        cmp     word ptr es:[bx+2], 0   # BS_SOLID, a solid colour
        jne     op_rej
        test    byte ptr es:[bx], COLORSOLID
        jz      op_rej
        call    brush_pix               # (as BitBlt)
        mov     [of_bc], di
        mov     byte ptr [of_hasb], 1
3:      add     si, 2                   # 12: the pen
        mov     byte ptr [of_hasp], 0
        les     bx, [bp+18]
        mov     ax, es
        test    ax, ax
        jz      4f
        cmp     word ptr es:[bx], PS_NULL
        je      4f
        cmp     word ptr es:[bx], 0     # PS_SOLID (cosmetic: GDI simulates wide / styled borders itself)
        jne     op_rej
        mov     ax, es:[bx+8]           # the physical colour
        mov     [of_pc], ax
        mov     byte ptr [of_hasp], 1
4:      les     bx, [bp+6]              # the clip rectangle (none: the screen)
        mov     ax, es
        test    ax, ax
        jnz     5f
        mov     dword ptr [of_cl], 0
        mov     dword ptr [of_ct], 0
        movzx   eax, word ptr [scr_w]
        mov     [of_cr], eax
        movzx   eax, word ptr [scr_h]
        mov     [of_cb], eax
        jmp     6f
5:      movsx   eax, word ptr es:[bx]
        mov     [of_cl], eax
        movsx   eax, word ptr es:[bx+2]
        mov     [of_ct], eax
        movsx   eax, word ptr es:[bx+4]
        mov     [of_cr], eax
        movsx   eax, word ptr es:[bx+6]
        mov     [of_cb], eax
6:      les     bx, [bp+22]             # the corners, normalized
        movsx   eax, word ptr es:[bx]
        movsx   ecx, word ptr es:[bx+2]
        movsx   esi, word ptr es:[bx+4]
        movsx   edi, word ptr es:[bx+6]
        cmp     eax, esi
        jle     7f
        xchg    eax, esi
7:      cmp     ecx, edi
        jle     7f
        xchg    ecx, edi
7:      mov     [of_l], eax
        mov     [of_t], ecx
        mov     [of_r], esi
        mov     [of_b], edi
        cmp     byte ptr [of_hasb], 0   # the interior
        je      8f
        mov     eax, [of_l]
        mov     ecx, [of_t]
        movzx   esi, byte ptr [of_hasp] # (inside a border)
        add     eax, esi
        add     ecx, esi
        mov     ebx, [of_r]
        dec     ebx
        mov     edx, [of_b]
        dec     edx
        movzx   edi, word ptr [of_bc]
        call    of_fill
        jc      op_fwd
8:      cmp     byte ptr [of_hasp], 0   # the border
        je      op_ok
        movzx   edi, word ptr [of_pc]
        mov     eax, [of_l]             # top row
        mov     ecx, [of_t]
        mov     ebx, [of_r]
        lea     edx, [ecx+1]
        call    of_fill
        jc      op_fwd
        mov     eax, [of_l]             # bottom row
        mov     edx, [of_b]
        lea     ecx, [edx-1]
        mov     ebx, [of_r]
        call    of_fill
        jc      op_fwd
        mov     eax, [of_l]             # left column
        lea     ebx, [eax+1]
        mov     ecx, [of_t]
        inc     ecx
        mov     edx, [of_b]
        dec     edx
        call    of_fill
        jc      op_fwd
        mov     ebx, [of_r]             # right column
        lea     eax, [ebx-1]
        mov     ecx, [of_t]
        inc     ecx
        mov     edx, [of_b]
        dec     edx
        call    of_fill
        jc      op_fwd
op_ok:
        .ifdef OPSTAT
        inc     word ptr [op_cnt+40]    # drawn
        .endif
        popad
        mov     ax, 1
        pop     es
        pop     ds
        pop     bp
        retf    28
op_rej:
        .ifdef OPSTAT
        inc     word ptr [op_cnt+si]
        .endif
op_fwd:
        popad
        pop     es
        pop     ds
        pop     bp
        JMPIMP  DIBENG, 8

# of_fill: the rectangle EAX, ECX - EBX, EDX (exclusive) in colour EDI, clipped to [of_cl..of_cb] and the screen;
# by the blitter (CF: it stopped answering). DS = DGROUP.
of_fill:
        cmp     eax, [of_cl]
        jge     1f
        mov     eax, [of_cl]
1:      cmp     ecx, [of_ct]
        jge     1f
        mov     ecx, [of_ct]
1:      cmp     ebx, [of_cr]
        jle     1f
        mov     ebx, [of_cr]
1:      cmp     edx, [of_cb]
        jle     1f
        mov     edx, [of_cb]
1:      call    clip_screen
        jl      2f
        clc                             # empty
        ret
2:      mov     [t_x0], ax
        sub     bx, ax
        mov     [t_w], bx
        mov     [t_y0], cx
        sub     dx, cx
        mov     [t_n], dx
        call    t_dst
        push    es
        mov     es, [reg_sel]
        call    blt_grab
        mov     eax, [s_dst]
        mov     es:[BR_DST], eax
        mov     eax, [s_pitch]
        mov     es:[BR_PITCH], eax
        mov     ax, [t_n]
        shl     eax, 16
        mov     ax, [t_w]
        mov     es:[BR_SIZE], eax
        mov     es:[BR_COLOR], edi
        mov     eax, 5                  # CMD: fill, 16 bpp
        call    blt_run                 # (CF from it)
        pop     es
        ret

        .ifdef OPSTAT
# (OPSTAT) samples of Output calls (one every 2048; a ring of 8): style, wCount, up to 8 points, pen (16 bytes),
# brush (16), DRAWMODE (4), clip (8) = 76 bytes; the style histogram (op_hist), counters (op_cnt) and the cursor
# events (cur_ev) are printed at Disable (op_dump). [bp] = Output's frame.
op_sample:
        push    ax
        push    cx
        push    si
        push    di
        push    es
        push    ds
        mov     al, [op_ns]
        inc     byte ptr [op_ns]
        and     al, 7
        mov     ah, 76
        mul     ah
        lea     di, op_samp
        add     di, ax
        push    ds
        pop     es                      # ES:DI = the slot
        cld
        mov     ax, [bp+28]
        stosw
        mov     ax, [bp+26]
        stosw
        lds     si, [bp+22]             # points (8)
        mov     cx, 16
        call    op_cp
        lds     si, [bp+18]             # pen
        mov     cx, 8
        call    op_cp
        lds     si, [bp+14]             # brush
        mov     cx, 8
        call    op_cp
        lds     si, [bp+10]             # drawmode
        mov     cx, 2
        call    op_cp
        lds     si, [bp+6]              # clip
        mov     cx, 4
        call    op_cp
        pop     ds
        pop     es
        pop     di
        pop     si
        pop     cx
        pop     ax
        ret
op_cp:  mov     ax, ds                  # CX words from DS:SI (a null pointer: zeros)
        test    ax, ax
        jnz     1f
        xor     ax, ax
        rep stosw
        ret
1:      rep movsw
        ret
op_words:                               # CX words at DS:DI, then a newline
1:      mov     ax, [di]
        call    mm_hex
        call    mm_sp
        add     di, 2
        loop    1b
        mov     al, 10
        jmp     mm_chr
op_dump:
        pusha
        lea     si, op_hdr              # "OP" calls, rejects 1-13, filled, outlines
        call    mm_str
        lea     di, op_cnt
        mov     cx, 22
        call    op_words
        lea     si, op_hhdr             # "OH" the style histogram
        call    mm_str
        lea     di, op_hist
        mov     cx, 96
        call    op_words
        lea     si, op_fhdr             # "OF" forwarded export calls, ordinals 0-31
        call    mm_str
        lea     di, fw_cnt
        mov     cx, 32
        call    op_words
        lea     si, op_chdr             # "OC" cursor events
        call    mm_str
        lea     di, cur_ev
        mov     cx, 8
        call    op_words
        lea     di, op_samp
        mov     dx, 8
2:      lea     si, op_shdr
        call    mm_str
        mov     cx, 38
        call    op_words
        dec     dx
        jnz     2b
        popa
        ret
        .endif

# clip_screen: the rectangle EAX, ECX (left, top) - EBX, EDX (right, bottom, exclusive) clipped to the screen; then
# "jge" (signed compare flags) when it is empty
clip_screen:
        push    esi
        test    eax, eax
        jns     1f
        xor     eax, eax
1:      test    ecx, ecx
        jns     2f
        xor     ecx, ecx
2:      movzx   esi, word ptr [scr_w]
        cmp     ebx, esi
        jle     3f
        mov     ebx, esi
3:      movzx   esi, word ptr [scr_h]
        cmp     edx, esi
        jle     4f
        mov     edx, esi
4:      pop     esi
        cmp     ecx, edx
        jge     5f
        cmp     eax, ebx
5:      ret

# t_dst: [s_dst] = t_y0 * pitch + t_x0 * bytes per pixel, [s_pitch] = the screen's pitch
t_dst:
        push    eax
        push    ebx
        push    ecx
        movzx   ebx, word ptr [scr_w]
        movzx   eax, word ptr [t_x0]
        cmp     word ptr [scr_bpp], 16
        jne     1f
        shl     ebx, 1
        shl     eax, 1
1:      movzx   ecx, word ptr [t_y0]
        imul    ecx, ebx
        add     eax, ecx
        mov     [s_dst], eax
        mov     [s_pitch], ebx
        pop     ecx
        pop     ebx
        pop     eax
        ret

# brush_pix: DI := the 16-bit pixel for the solid brush at ES:BX (its colour, a COLORREF 00BBGGRRh, at +4), as the
# DIB engine makes it (DIB_ColorInfo on the screen device). Our own 5-6-5 truncation did not match the DIB engine's
# conversion: text backgrounds, icons and controls the DIB engine drew came out a shade darker than the same colour
# filled by the blitter (6 Dec 2026). Preserves the other registers.
brush_pix:
        push    eax
        push    ebx
        push    ecx
        push    edx
        push    esi
        push    es
        push    word ptr [lp_pdev+2]    # DIB_ColorInfo(lpDestDev, dwColorIn, lpPColor): the physical colour into
        push    word ptr [lp_pdev]      # pix_tmp
        movzx   ax, byte ptr es:[bx+6]
        push    ax
        push    word ptr es:[bx+4]
        push    ds
        push    offset pix_tmp
        call    dword ptr [p_color_info]
        mov     di, [pix_tmp]
        pop     es
        pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        ret

# txt_soft: what the blitter's expand does, by the CPU - t_n rows of t_w pixels at [s_dst] (pitch [s_pitch]) from
# the bits in soft_buf (the first pixel at bit t_sx, rows t_wb bytes apart; bit 7 of a byte first): a 1 bit is t_fg,
# a 0 bit t_bg when opaque (t_cmd bit 3), else left alone. t_cmd bit 2: 16 bpp.
txt_soft:
        pushad
        push    es
        mov     es, [fb_sel]
        mov     edi, [s_dst]
        movzx   esi, word ptr [t_sx]
        mov     dx, [t_n]
        test    dx, dx
        jz      9f
1:      push    edi
        push    esi
        mov     bp, [t_w]
2:      mov     ebx, esi
        shr     ebx, 3
        movzx   eax, byte ptr [soft_buf+bx]
        mov     ecx, esi
        and     cl, 7
        xor     cl, 7
        bt      eax, ecx
        jc      3f
        test    byte ptr [t_cmd], 8
        jz      5f
        mov     eax, [t_bg]
        jmp     4f
3:      mov     eax, [t_fg]
        .ifdef TXT_MARK                 # (debug, QEMU: text drawn by txt_soft shows in a colour of its own)
        cmp     eax, [t_bg]             # (not txt_rect's fills: FG = BG)
        je      4f
        mov     eax, 0xF800F800
        .endif
4:      test    byte ptr [t_cmd], 4
        jnz     6f
        mov     es:[edi], al
        jmp     5f
6:      mov     es:[edi], ax
5:      inc     esi
        inc     edi
        test    byte ptr [t_cmd], 4
        jz      7f
        inc     edi
7:      dec     bp
        jnz     2b
        pop     esi
        pop     edi
        movzx   eax, word ptr [t_wb]
        shl     eax, 3
        add     esi, eax
        add     edi, [s_pitch]
        dec     dx
        jnz     1b
9:      pop     es
        popad
        ret

        .include "dd16.inc"

# ================================================================ forwarded to the DIB engine

        .macro  FWD name, ord
EXP_\name\()_\ord:
        .ifdef OPSTAT                   # (count the calls per export: fw_cnt[ord])
        push    ds
        push    ax
        MOV_AX_DGROUP
        mov     ds, ax
        inc     word ptr [fw_cnt+2*\ord]
        pop     ax
        pop     ds
        .endif
        JMPIMP  DIBENG, \ord
        .endm

        FWD     ColorInfo, 2
        FWD     EnumDFonts, 6
        FWD     Pixel, 9
        FWD     StrBlt, 11
        FWD     ScanLR, 12
        FWD     DeviceMode, 13
        FWD     GetCharWidth, 15
        FWD     DeviceBitmap, 16
        FWD     FastBorder, 17
        FWD     SetAttribute, 18
        FWD     CreateDIBitmap, 20
        FWD     DibToDevice, 21
        FWD     StretchBlt, 27
        FWD     StretchDIBits, 28
        FWD     SelectBitmap, 29
        FWD     BitmapBits, 30
        FWD     Inquire, 101

# Functions whose DIB engine "Ext" version takes our PDevice (a far pointer) as an extra
# last argument: re-push the caller's return address after appending lpDevice.
        .macro  EXT name, ord, extord
EXP_\name\()_\ord:
        pop     bx                      # return offset
        pop     cx                      # return segment
        MOV_AX_DGROUP
        mov     es, ax
        push    word ptr es:[lp_pdev+2]
        push    word ptr es:[lp_pdev]
        push    cx
        push    bx
        JMPIMP  DIBENG, \extord
        .endm

        EXT     EnumObj, 7, 402
        EXT     RealizeObject, 10, 400
        EXT     GetPalette, 23, 406
        EXT     SetPaletteTranslate, 24, 407
        EXT     GetPaletteTranslate, 25, 408
        EXT     UpdateColors, 26, 404
        EXT     CheckCursor, 104, 104

# ================================================================ the mouse cursor
# With the hardware cursor (blitter version 4: svga_scanout overlays a 32x32 mono AND / XOR cursor, registers on the
# blitter's page - docs/ACCEL_2D.md) SetCursor loads it and MoveCursor positions it; the DIB engine then draws no
# cursor at all (no save-under, nothing to exclude around drawing). Other shapes, or no hardware cursor: the DIB
# engine's software cursor, as before.
        .set CR_EN,  0x40               # cursor registers on the blitter page
        .set CR_POS, 0x44
        .set CR_IMG, 0x100
cur_fwd_move:                           # (the DIB engine's MoveCursorExt(x, y, lpDevice))
        pop     bx
        pop     cx
        MOV_AX_DGROUP
        mov     es, ax
        push    word ptr es:[lp_pdev+2]
        push    word ptr es:[lp_pdev]
        push    cx
        push    bx
        JMPIMP  DIBENG, 103

# SetCursor(lpCursorShape)   [bp+6] lpCursorShape (NULL: hide)
# CURSORSHAPE: +0 csHotX, +2 csHotY, +4 csWidth, +6 csHeight, +8 csWidthBytes, +10 csColor, +11 csBitsPixel; then the
# AND mask, then the XOR mask (rows of csWidthBytes, top row first, pixel 0 in the top bit of the first byte)
EXP_SetCursor_102:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        push    fs
        pushad
        MOV_AX_DGROUP
        mov     ds, ax
        call    cur_keep                # (#41) a copy of the shape for a replay after a resolution change
        .ifdef CURLOG                   # (#41 debug: 'S' + pointer selector, offset, hot spot, width, height, color / bpp)
        mov     al, 'S'
        out     0xE9, al
        mov     ax, [bp+8]
        call    loghex
        mov     ax, [bp+6]
        call    loghex
        lfs     si, [bp+6]
        mov     ax, fs
        or      ax, si
        jz      1f
        mov     ax, fs:[si]
        call    loghex
        mov     ax, fs:[si+4]
        call    loghex
        mov     ax, fs:[si+6]
        call    loghex
        mov     ax, fs:[si+10]
        call    loghex
1:      call    lognl
        .endif
        .ifdef OPSTAT
        inc     word ptr [cur_ev]       # SetCursor calls (+2: of them NULL)
        mov     ax, [bp+6]
        or      ax, [bp+8]
        jnz     1f
        inc     word ptr [cur_ev+2]
1:
        .endif
        cmp     byte ptr [blt_ok], 0        # (no blitter, or it was switched off since: the DIB engine's
        je      sc_nohw                     #  cursor - and the hardware one off, if it was in use)
        cmp     byte ptr [blt_ver], 4
        jb      sc_nohw
        mov     es, [reg_sel]
        lfs     si, [bp+6]
        mov     ax, fs
        or      ax, si
        jz      sc_hide
        .ifndef NOLOG                           # (log the shape header)
        push    si
        lea     si, msg_cur
        call    log
        pop     si
        mov     ax, fs:[si+4]
        call    loghex
        mov     ax, fs:[si+6]
        call    loghex
        mov     ax, fs:[si+8]
        call    loghex
        mov     ax, fs:[si+10]
        call    loghex
        call    lognl
        .endif
        cmp     word ptr fs:[si+4], 32          # 32 x 32, 4 bytes a row, 1 bit per pixel
        jne     sc_soft_hw
        cmp     word ptr fs:[si+6], 32
        jne     sc_soft_hw
        cmp     word ptr fs:[si+8], 4
        jne     sc_soft_hw
        mov     al, fs:[si+11]                  # the XOR image: 1, 8 or 16 bits per pixel (Windows gives it in the
        cmp     al, 1                           # screen's format); colours other than black / white -> software
        je      3f
        cmp     al, 8
        je      3f
        cmp     al, 16
        jne     sc_soft_hw
3:      mov     [cur_bpp], al
        cmp     byte ptr [hw_cur], 0            # the DIB engine drew it so far: take its cursor away
        jne     1f
        push    0
        push    0
        push    word ptr [lp_pdev+2]
        push    word ptr [lp_pdev]
        CALLIMP DIBENG, 102
        mov     es, [reg_sel]                   # (the DIB engine keeps DS / SI / DI / BP, not ES: the image went
        lfs     si, [bp+6]                      #  elsewhere and the hardware cursor stayed off after every software
1:      mov     ax, fs:[si]                     #  one - the hourglass - #41)
        mov     [cur_hx], ax
        mov     ax, fs:[si+2]
        mov     [cur_hy], ax
        xor     bx, bx                          # 32 AND rows (1 bit a pixel): pixel 0 to bit 31 (bswap)
2:      mov     eax, fs:[si+bx+12]
        bswap   eax
        mov     es:[bx+CR_IMG], eax
        add     bx, 4
        cmp     bx, 128
        jb      2b
        lea     di, [si+12+128]                 # FS:DI = the XOR image
        mov     word ptr [cur_cv], 0            # colour codes: value 0 is code 0 (no change)
        mov     byte ptr [cur_cn], 1
        xor     bx, bx                          # BX = row * 4
4:      cmp     byte ptr [cur_bpp], 1
        jne     5f
        mov     eax, fs:[di]                    # 1 bpp: code 1 where set (white)
        bswap   eax
        add     di, 4
        xor     edx, edx
        mov     word ptr [cur_cv+2], 0xFFFF
        mov     byte ptr [cur_cn], 2
        jmp     8f
5:      xor     eax, eax                        # 8 / 16 bpp: 32 pixels -> 2-bit codes (EAX bit 0s, EDX bit 1s)
        xor     edx, edx
        mov     byte ptr [cur_px], 32
6:      shl     eax, 1
        shl     edx, 1
        cmp     byte ptr [cur_bpp], 8
        jne     7f
        movzx   cx, byte ptr fs:[di]
        inc     di
        jmp     9f
7:      mov     cx, fs:[di]
        add     di, 2
9:      call    cur_code
        jc      sc_soft_hw                      # more than 4 colours: the software cursor
        test    cl, 1
        jz      10f
        or      al, 1
10:     test    cl, 2
        jz      11f
        or      dl, 1
11:     dec     byte ptr [cur_px]
        jnz     6b
8:      mov     es:[bx+CR_IMG+128], eax
        mov     es:[bx+CR_IMG+256], edx
        add     bx, 4
        cmp     bx, 128
        jb      4b
        xor     bx, bx                          # the colours: 16 bpp 5-6-5 -> 24-bit as the scanout expands it;
12:     mov     cx, [cur_cv+bx]                 # 8 / 1 bpp: only black (0) and white (all ones)
        cmp     byte ptr [cur_bpp], 16
        je      13f
        xor     eax, eax
        test    cx, cx
        jz      14f
        cmp     byte ptr [cur_bpp], 1
        je      15f
        cmp     cx, 0xFF
        jne     sc_soft_hw
15:     mov     eax, 0xFFFFFF
        jmp     14f
13:     movzx   eax, cx                         # R: (r5 << 3) | (r5 >> 2)
        shr     ax, 11
        mov     dx, ax
        shl     ax, 3
        shr     dx, 2
        or      ax, dx
        shl     eax, 8
        mov     dx, cx                          # G: (g6 << 2) | (g6 >> 4)
        shr     dx, 5
        and     dx, 63
        push    dx
        shl     dx, 2
        or      al, dl
        pop     dx
        shr     dx, 4
        or      al, dl
        shl     eax, 8
        mov     dx, cx                          # B: (b5 << 3) | (b5 >> 2)
        and     dx, 31
        push    dx
        shl     dx, 3
        or      al, dl
        pop     dx
        shr     dx, 2
        or      al, dl
14:     push    bx
        shl     bx, 1                           # (colour register k at 50h + 4k; BX = 2k here)
        mov     es:[bx+0x50], eax
        pop     bx
        add     bx, 2
        movzx   cx, byte ptr [cur_cn]
        shl     cx, 1
        cmp     bx, cx
        jb      12b
        mov     byte ptr [hw_cur], 1
        .ifndef NOLOG
        lea     si, msg_curhw
        call    log
        .endif
        call    cur_place
        mov     dword ptr es:[CR_EN], 1
        mov     byte ptr [cur_on], 1
        jmp     sc_ret
sc_hide:
        mov     dword ptr es:[CR_EN], 0
        mov     byte ptr [cur_on], 0
        cmp     byte ptr [hw_cur], 0
        jne     sc_ret
        jmp     sc_soft                         # (the DIB engine's cursor is the one shown: hide that)
sc_nohw:
        cmp     byte ptr [hw_cur], 0
        je      sc_soft
        cmp     word ptr [reg_sel], 0
        je      sc_soft
        mov     es, [reg_sel]
sc_soft_hw:                                     # a shape the hardware cannot show: the DIB engine's cursor
        .ifndef NOLOG
        lea     si, msg_cursw
        call    log
        .endif
        mov     dword ptr es:[CR_EN], 0
        cmp     byte ptr [hw_cur], 0
        je      1f
        mov     byte ptr [hw_cur], 0
        push    word ptr [cur_mx]               # the DIB engine's cursor has not seen the moves made while the
        push    word ptr [cur_my]               # hardware drew it: give it the position first, else it draws the
        push    word ptr [lp_pdev+2]            # new shape where the mouse was before (a stuck cursor left on the
        push    word ptr [lp_pdev]              # screen, re-drawn over windows - board, 23 Nov 2026)
        CALLIMP DIBENG, 103
1:
sc_soft:                                        # the DIB engine's SetCursorExt(lpShape, lpDevice), then (a shape)
        push    word ptr [bp+8]                 # its MoveCursorExt to where the mouse is: its own position can be
        push    word ptr [bp+6]                 # from the mode before a ReEnable (outside a smaller screen) and
        push    word ptr [lp_pdev+2]            # it ignores moves while it has no shape, so the shape was not
        push    word ptr [lp_pdev]              # drawn until the mouse moved (#41: no cursor for ~10 s - the
        CALLIMP DIBENG, 102                     # animated hourglass - after a change to a smaller resolution)
        mov     ax, [bp+6]
        or      ax, [bp+8]
        jz      sc_ret
        push    word ptr [cur_mx]
        push    word ptr [cur_my]
        push    word ptr [lp_pdev+2]
        push    word ptr [lp_pdev]
        CALLIMP DIBENG, 103
        jmp     sc_ret
sc_ret: popad
        pop     fs
        pop     es
        pop     ds
        pop     bp
        retf    4

# cur_code: CX = an XOR pixel value -> CL = its colour code (0-3), adding it to cur_cv; CF = no code left
cur_code:
        push    bx
        push    si
        xor     si, si
        movzx   bx, byte ptr [cur_cn]
        shl     bx, 1
1:      cmp     si, bx
        jae     2f
        cmp     cx, [cur_cv+si]
        je      3f
        add     si, 2
        jmp     1b
2:      cmp     si, 8
        jae     4f
        mov     [cur_cv+si], cx
        inc     byte ptr [cur_cn]
3:      mov     cx, si
        shr     cx, 1
        clc
        pop     si
        pop     bx
        ret
4:      stc
        pop     si
        pop     bx
        ret

# cur_place: write the hardware cursor's top-left corner (the mouse position less the hotspot). DS = DGROUP,
# ES = reg_sel.
cur_place:
        push    eax
        mov     ax, [cur_my]
        sub     ax, [cur_hy]
        shl     eax, 16
        mov     ax, [cur_mx]
        sub     ax, [cur_hx]
        mov     es:[CR_POS], eax
        pop     eax
        ret

# MoveCursor(wAbsX, wAbsY)   [bp+8] x  [bp+6] y   (called at interrupt time: short)
EXP_MoveCursor_103:
        push    bp
        mov     bp, sp
        push    ds
        push    es
        push    ax
        MOV_AX_DGROUP
        mov     ds, ax
        .ifdef OPSTAT
        inc     word ptr [cur_ev+4]     # MoveCursor calls
        .endif
        mov     ax, [bp+8]
        mov     [cur_mx], ax
        mov     ax, [bp+6]
        mov     [cur_my], ax
        .ifdef CURLOG                   # (#41 debug: 'M' + x, y)
        mov     al, 'M'
        out     0xE9, al
        mov     ax, [cur_mx]
        call    loghex
        mov     ax, [cur_my]
        call    loghex
        mov     al, 10
        out     0xE9, al
        .endif
        cmp     byte ptr [hw_cur], 0
        je      1f
        mov     es, [reg_sel]
        call    cur_place
        pop     ax
        pop     es
        pop     ds
        pop     bp
        retf    4
1:      pop     ax
        pop     es
        pop     ds
        pop     bp
        jmp     cur_fwd_move

# DibBlt: DIB_DibBltExt's extra argument is a WORD, "palettized".
EXP_DibBlt_19:
        .ifdef OPSTAT
        push    ds
        push    ax
        MOV_AX_DGROUP
        mov     ds, ax
        inc     word ptr [fw_cnt+2*19]
        pop     ax
        pop     ds
        .endif
        pop     bx
        pop     cx
        MOV_AX_DGROUP
        mov     es, ax
        push    word ptr es:[palettized]
        push    cx
        push    bx
        JMPIMP  DIBENG, 401

# ================================================================ SetPalette(wStart, wCount, lpPalette)
#   [bp+12] wStart  [bp+10] wCount  [bp+6] lpPalette
EXP_SetPalette_22:
        push    bp
        mov     bp, sp
        push    ds
        MOV_AX_DGROUP
        mov     ds, ax
        push    word ptr [bp+12]        # DIB_SetPaletteExt(wStart, wCount, lpPalette, lpDevice)
        push    word ptr [bp+10]
        push    word ptr [bp+8]
        push    word ptr [bp+6]
        push    word ptr [lp_pdev+2]
        push    word ptr [lp_pdev]
        CALLIMP DIBENG, 405
        les     bx, dword ptr [lp_pdev] # then the hardware, unless the screen is away
        test    word ptr es:[bx+deFlags], BUSY
        jnz     1f
        mov     ax, [bp+12]
        mov     cx, [bp+10]
        call    set_dac
1:      xor     ax, ax
        pop     ds
        pop     bp
        retf    8

# ================================================================ Enable
# UINT Enable(LPVOID lpDevice, UINT style, LPSTR lpDeviceType, LPSTR lpOutputFile, LPVOID lpStuff)
#   [bp+20] lpDevice  [bp+18] style  [bp+14] lpDeviceType  [bp+10] lpOutputFile  [bp+6] lpStuff
EXP_Enable_5:
        push    bp
        mov     bp, sp
        push    ds
        push    si
        push    di
        MOV_AX_DGROUP
        mov     ds, ax

        lea     si, msg_enable
        call    log
        mov     ax, [bp+18]
        call    loghex
        call    lognl

        test    byte ptr [bp+18], 1
        jz      1f
        call    read_config             # GDIINFO is asked for first: read the settings now
        .ifdef FORCE_BPP                # (debug, QEMU: this colour depth whatever the settings say)
        mov     word ptr [scr_bpp], FORCE_BPP
        mov     word ptr [palettized], FORCE_BPP / 8 & 1
        .endif
1:
        # let the DIB engine do its part first (same arguments)
        push    word ptr [bp+22]
        push    word ptr [bp+20]
        push    word ptr [bp+18]
        push    word ptr [bp+16]
        push    word ptr [bp+14]
        push    word ptr [bp+12]
        push    word ptr [bp+10]
        push    word ptr [bp+8]
        push    word ptr [bp+6]
        CALLIMP DIBENG, 5

        test    byte ptr [bp+18], 1
        jnz     enable_inquire
        jmp     enable_device

        # ---- InquireInfo: complete the GDIINFO the DIB engine started
enable_inquire:
        les     di, dword ptr [bp+20]
        mov     ax, es:[di+26]          # dpDEVICEsize: the DIB engine's PDevice size
        mov     [pdev_size], ax
        add     word ptr es:[di+26], 40 + 1024  # + our BITMAPINFOHEADER + a 256-entry colour table: always, so a
                                        # PDevice made at 16 bpp also holds an 8 bpp one (ReEnable changes depth)
        mov     word ptr es:[di+0], 0x0400      # dpVersion
        mov     word ptr es:[di+2], 1           # dpTechnology: DT_RASDISPLAY
        mov     word ptr es:[di+4], 208         # dpHorzSize (mm)
        mov     word ptr es:[di+6], 156         # dpVertSize (mm)
        mov     ax, [scr_w]
        mov     es:[di+8], ax                   # dpHorzRes
        mov     es:[di+52], ax                  # dpMLoVpt.x
        mov     es:[di+60], ax                  # dpMHiVpt.x
        mov     bx, [scr_h]
        mov     es:[di+10], bx                  # dpVertRes
        neg     bx
        mov     es:[di+54], bx                  # dpMLoVpt.y
        mov     es:[di+62], bx                  # dpMHiVpt.y
        mov     cx, [scr_bpp]
        mov     es:[di+12], cx                  # dpBitsPixel
        mov     word ptr es:[di+14], 1          # dpPlanes
        mov     word ptr es:[di+16], -1         # dpNumBrushes
        mov     word ptr es:[di+20], 0          # dpCapsFE
        mov     word ptr es:[di+22], 0          # dpNumFonts
        mov     word ptr es:[di+48], 2080       # dpMLoWin
        mov     word ptr es:[di+50], 1560
        mov     word ptr es:[di+56], 20800      # dpMHiWin
        mov     word ptr es:[di+58], 15600
        mov     word ptr es:[di+64], 325        # dpELoWin
        mov     word ptr es:[di+66], 325
        xor     dx, dx                          # dpELoVpt = x / 5
        mov     bx, 5
        push    ax
        div     bx
        mov     es:[di+68], ax
        neg     ax
        mov     es:[di+70], ax
        pop     ax
        mov     word ptr es:[di+72], 1625       # dpEHiWin
        mov     word ptr es:[di+74], 1625
        xor     dx, dx                          # dpEHiVpt = dpTwpVpt = x / 10
        mov     bx, 10
        div     bx
        mov     es:[di+76], ax
        mov     es:[di+84], ax
        neg     ax
        mov     es:[di+78], ax
        mov     es:[di+86], ax
        mov     word ptr es:[di+80], 2340       # dpTwpWin
        mov     word ptr es:[di+82], 2340
        mov     word ptr es:[di+88], 96         # dpLogPixelsX
        mov     word ptr es:[di+90], 96         # dpLogPixelsY
        mov     word ptr es:[di+92], 4          # dpDCManage: DC_IgnoreDFNP
        # dpCaps1 |= C1_BYTE_PACKED | C1_COLORCURSOR | C1_REINIT_ABLE. Without
        # C1_REINIT_ABLE Windows 95 still tries a resolution change on the fly and then
        # reports "cannot implement"; with it, it calls ReEnable.
        or      word ptr es:[di+94], 0x0C80
        or      word ptr es:[di+32], 0x0002     # dpPolygonals |= PC_RECTANGLE: Rectangle() comes as one OS_RECTANGLE
        cmp     word ptr [palettized], 0
        je      2f
        mov     word ptr es:[di+18], 16         # dpNumPens
        mov     word ptr es:[di+24], 20         # dpNumColors: static colours
        mov     word ptr es:[di+104], 256       # dpNumPalReg
        mov     word ptr es:[di+106], 20        # dpPalReserved
        mov     word ptr es:[di+108], 24        # dpColorRes (8-bit DAC)
        or      word ptr es:[di+38], 0x0340     # dpRaster |= RC_DIBTODEV | RC_PALETTE | RC_SAVEBITMAP
        jmp     3f
2:      mov     word ptr es:[di+18], -1         # dpNumPens
        mov     word ptr es:[di+24], -1         # dpNumColors
        mov     word ptr es:[di+104], 0         # dpNumPalReg
        mov     word ptr es:[di+106], 0         # dpPalReserved
        mov     word ptr es:[di+108], 0         # dpColorRes
        or      word ptr es:[di+38], 0x0200     # dpRaster |= RC_DIBTODEV
3:      lea     si, msg_inquire
        call    log
        mov     ax, [scr_w]
        call    loghex
        mov     ax, [scr_h]
        call    loghex
        mov     ax, [scr_bpp]
        call    loghex
        call    lognl
        mov     ax, 110                 # sizeof(GDIINFO)
        jmp     enable_done

enable_device:
        # ---- create the screen PDevice
        mov     ax, [bp+20]
        mov     [lp_pdev], ax
        mov     ax, [bp+22]
        mov     [lp_pdev+2], ax

        call    set_mode
        jnc     1f
        jmp     enable_noasvga
1:      call    map_fb
        jnc     2f
        jmp     enable_nomap
2:      call    map_regs                # the 2D blitter (optional)
        cmp     byte ptr [reenabling], 0
        jne     2f
        mov     ax, 0x4000              # tell the VDD to stop trapping video I/O
        int     0x2F
        call    hook_2f                 # screen switch notifications (full-screen DOS)
        .ifdef MODMAP
        call    modmap
        .endif
        .ifdef PGTEST
        call    pgtest
        .endif
2:

        # BITMAPINFOHEADER (+ colour table) just past the DIB engine's PDevice
        les     di, dword ptr [bp+20]
        add     di, [pdev_size]
        push    di
        mov     word ptr es:[di+0], 40          # biSize
        mov     word ptr es:[di+2], 0
        mov     ax, [scr_w]
        mov     es:[di+4], ax                   # biWidth
        mov     word ptr es:[di+6], 0
        mov     ax, [scr_h]
        mov     es:[di+8], ax                   # biHeight
        mov     word ptr es:[di+10], 0
        mov     word ptr es:[di+12], 1          # biPlanes
        mov     ax, [scr_bpp]
        mov     es:[di+14], ax                  # biBitCount
        xor     ax, ax
        mov     cx, 12                  # biCompression .. biClrImportant: 24 bytes of zero
        add     di, 16
        rep     stosw
        cmp     word ptr [palettized], 0
        je      3f
        # 8 bpp: the default colour table (10 + 10 static colours, the rest free)
        mov     [lp_ctab], di
        mov     [lp_ctab+2], es
        cmp     byte ptr [keep_pal], 0
        jne     3f                      # re-enable from 8 bpp: keep the current palette
        lea     si, static_lo
        mov     cx, 10 * 2
        rep     movsw
        mov     cx, 236
4:      mov     word ptr es:[di], 0
        mov     word ptr es:[di+2], NONSTATIC << 8
        add     di, 4
        loop    4b
        lea     si, static_hi
        mov     cx, 10 * 2
        rep     movsw
3:      pop     di

        # CreateDIBPDevice(lpInfo, lpDevice, lpBits, wFlags) -> EAX
        mov     ax, MINIDRIVER | VRAM | FIVE6FIVE
        cmp     word ptr [palettized], 0
        je      5f
        mov     ax, MINIDRIVER | VRAM | PALETTIZED
5:      push    es
        push    di
        push    word ptr [bp+22]
        push    word ptr [bp+20]
        push    word ptr [fb_sel]
        push    0
        push    ax
        CALLIMP DIBENG, 300
        test    eax, eax
        jnz     6f
        jmp     enable_nopdev
6:
        # cursor exclusion callbacks
        les     di, dword ptr [bp+20]
        mov     ax, [p_begin_access]
        mov     es:[di+deBeginAccess], ax
        mov     ax, [p_begin_access+2]
        mov     es:[di+deBeginAccess+2], ax
        mov     ax, [p_end_access]
        mov     es:[di+deEndAccess], ax
        mov     ax, [p_end_access+2]
        mov     es:[di+deEndAccess+2], ax

        cmp     word ptr [palettized], 0
        je      7f
        push    0                       # DIB_SetPaletteTranslateExt(NULL, lpDevice)
        push    0
        push    word ptr [bp+22]
        push    word ptr [bp+20]
        CALLIMP DIBENG, 407
        xor     ax, ax                  # the whole palette into the DAC
        mov     cx, 256
        call    set_dac
7:
        call    dd_modeset              # DirectDraw: the new mode (if it is attached)
        lea     si, msg_enabled
        call    log
        mov     ax, [scr_w]
        call    loghex
        mov     ax, [scr_h]
        call    loghex
        mov     ax, [scr_bpp]
        call    loghex
        mov     ax, [fb_sel]
        call    loghex
        call    lognl
        mov     ax, 1
        jmp     enable_done

enable_noasvga:
        lea     si, msg_noasvga
        jmp     enable_fail
enable_nomap:
        lea     si, msg_nomap
        jmp     enable_fail
enable_nopdev:
        lea     si, msg_nopdev
enable_fail:
        call    log
        xor     ax, ax
enable_done:
        pop     di
        pop     si
        pop     ds
        pop     bp
        retf    18

# ================================================================ Disable(lpDevice)
EXP_Disable_4:
        push    bp
        mov     bp, sp
        push    ds
        push    si
        MOV_AX_DGROUP
        mov     ds, ax
        lea     si, msg_disable
        call    log
        .ifdef MODMAP
        mov     byte ptr [mm_done], 0   # the map again: the segments loaded since Enable
        call    modmap
        .endif
        .ifdef OPSTAT
        call    op_dump
        .endif
        les     bx, dword ptr [bp+6]
        or      word ptr es:[bx+deFlags], BUSY
        call    unhook_2f
        xor     ax, ax                  # ARTYVDD: our mode goes off for good
        call    vxd_call
        mov     bx, 4                   # ASVGA off
        xor     ax, ax
        call    asvga_set
        lea     si, msg_4007
        call    log
        mov     ax, 0x4007              # VDD: trap video I/O again
        int     0x2F
        push    ds                      # (the log needs our DS back)
        MOV_AX_DGROUP
        mov     ds, ax
        lea     si, msg_4007_done
        call    log
        pop     ds
        # No INT 10h mode set here. With it (tried again 15 Nov 2026), "Restart in MS-DOS
        # mode" stalled in Windows' exit with no video signal, like the Restart hang.
        # Without it the VxD restores the splash screen's mode: DOSSTART.BAT runs
        # "mode co80" for MS-DOS mode instead (docs/KNOWN_ISSUES.md).
        mov     ax, 1
        pop     si
        pop     ds
        pop     bp
        retf    4

# ================================================================ ReEnable(lpDevice, lpGDIInfo)
# Display Properties and DirectDraw change the mode on the fly through this, resolution and
# colour depth (the PDevice is always sized for 8 bpp's colour table). The new settings are
# already in the registry: read them, rebuild the screen PDevice in place with the cursor kept
# off it, then fill in lpGDIInfo. If the new mode cannot be set, the old one comes back and the
# result is 0.
#   [bp+10] lpDevice  [bp+6] lpGDIInfo
EXP_ReEnable_31:
        push    bp
        mov     bp, sp
        push    ds
        push    si
        MOV_AX_DGROUP
        mov     ds, ax
        push    word ptr [scr_w]        # [bp-6]  the current mode, to go back to
        push    word ptr [scr_h]        # [bp-8]
        push    word ptr [scr_bpp]      # [bp-10]
        push    word ptr [palettized]   # [bp-12]
        lea     si, msg_reenable
        call    log
        call    read_config
        mov     al, byte ptr [palettized]       # 8 bpp to 8 bpp keeps the palette; into 8 bpp from 16 the
        and     al, byte ptr [bp-12]            # default colour table is set up as at the first Enable
        mov     [keep_pal], al
        mov     byte ptr [reenabling], 1
        call    reenable_device
        test    ax, ax
        jz      6f
        push    word ptr [bp+8]         # Enable(lpGDIInfo, InquireInfo, NULL, NULL, NULL)
        push    word ptr [bp+6]
        push    1
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0
        push    cs
        call    EXP_Enable_5
        .ifdef OPSTAT
        inc     word ptr [cur_ev+6]     # ReEnables; the cursor state after it
        mov     al, [cur_on]
        mov     ah, [hw_cur]
        mov     [cur_ev+8], ax
        .endif
        cmp     byte ptr [cur_kept], 1  # (#41) the cursor again in the new mode: the last shape through our own
        jne     8f                      # SetCursor - the hardware one, or the DIB engine's (its PDevice is new and
        push    ds                      # has lost it); a hidden cursor stays hidden
        push    offset cur_buf
        push    cs
        call    EXP_SetCursor_102
8:      .ifdef CURLOG
        mov     al, 'E'                 # (#41 debug: ReEnable done + cur_kept / hw_cur, cur_mx, cur_my)
        out     0xE9, al
        mov     al, [cur_kept]
        mov     ah, [hw_cur]
        call    loghex
        mov     ax, [cur_mx]
        call    loghex
        mov     ax, [cur_my]
        call    loghex
        call    lognl
        .endif
        mov     ax, 1
        jmp     9f
6:      lea     si, msg_reenfail        # back to the old mode
        call    log
        call    restore_mode
        mov     al, byte ptr [palettized]       # (the old mode's palette: kept only if both were 8 bpp)
        and     al, byte ptr [keep_pal]
        mov     [keep_pal], al
        call    reenable_device
        xor     ax, ax
9:      mov     byte ptr [reenabling], 0
        mov     byte ptr [keep_pal], 0
        add     sp, 8
        pop     si
        pop     ds
        pop     bp
        retf    8

restore_mode:                           # the saved mode from ReEnable's frame
        mov     ax, [bp-6]
        mov     [scr_w], ax
        mov     ax, [bp-8]
        mov     [scr_h], ax
        mov     ax, [bp-10]
        mov     [scr_bpp], ax
        mov     ax, [bp-12]
        mov     [palettized], ax
        ret

# Enable(lpDevice, EnableDevice) inside DIB_BeginAccess / DIB_EndAccess (cursor excluded).
# Uses ReEnable's frame. -> AX
reenable_device:
        push    word ptr [bp+12]        # DIB_BeginAccess(lpDevice, 0, 0, x - 1, y - 1, CURSOREXCLUDE)
        push    word ptr [bp+10]
        push    0
        push    0
        mov     ax, [scr_w]
        dec     ax
        push    ax
        mov     ax, [scr_h]
        dec     ax
        push    ax
        push    CURSOREXCLUDE
        call    dword ptr [p_begin_access]
        push    word ptr [bp+12]        # Enable(lpDevice, EnableDevice, NULL, NULL, NULL)
        push    word ptr [bp+10]
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0
        push    cs
        call    EXP_Enable_5
        push    ax
        push    word ptr [bp+12]        # DIB_EndAccess(lpDevice, CURSOREXCLUDE)
        push    word ptr [bp+10]
        push    CURSOREXCLUDE
        call    dword ptr [p_end_access]
        pop     ax
        ret

# ================================================================ GetDriverResourceID(wResID, lpResType)
EXP_GetDriverResourceID_450:
        push    bp
        mov     bp, sp
        mov     ax, [bp+10]             # same ID: 96 dpi resources
        xor     dx, dx
        pop     bp
        retf    6

# ================================================================ UserRepaintDisable(BOOL)
# USER turns its repaint requests off and on with this. A repaint wanted while they are
# off (screen switch back from a full-screen DOS program) is done when they come back on.
EXP_UserRepaintDisable_500:
        push    bp
        mov     bp, sp
        push    ds
        MOV_AX_DGROUP
        mov     ds, ax
        mov     ax, [bp+6]
        mov     [repaint_off], al
        test    ax, ax
        jnz     1f
        cmp     byte ptr [repaint_pending], 0
        je      1f
        call    repaint
1:      pop     ds
        pop     bp
        retf    2

# ================================================================ screen switching
# When a DOS program takes the whole screen (a full-screen MS-DOS Prompt, or a DOS game
# setting a graphics mode from a window), the VDD sends INT 2Fh AX=4001h to the system VM
# before it switches the screen away from Windows and AX=4002h after it gave it back. The
# mini-VDD (ARTYVDD.VXD) switches the ASVGA mode off and on again around this; here we
# stop the DIB engine drawing to the screen while it is away (PDevice BUSY), and when it
# is back reload the palette, let it draw again and have USER repaint everything
# (USER.275, RepaintScreen: the DOS program overwrote video memory). Same scheme as the
# Windows 3.x / 95 DDK display drivers.

# hook_2f: install the INT 2Fh handler (once) and find RepaintScreen. DS = DGROUP.
hook_2f:
        cmp     byte ptr [int2f_hooked], 0
        jne     9f
        pusha
        push    es
        push    ds                      # GetModuleHandle("USER")
        lea     ax, str_user
        push    ax
        CALLIMP KERNEL, 47
        push    ax                      # GetProcAddress(hUser, MAKEINTRESOURCE(275))
        push    0
        push    275
        CALLIMP KERNEL, 50
        mov     [repaint_fn], ax
        mov     [repaint_fn+2], dx
        mov     ax, 0x352F              # old vector
        int     0x21
        mov     [old_int2f], bx
        mov     [old_int2f+2], es
        push    ds
        push    cs
        pop     ds
        lea     dx, int2f_hook
        mov     ax, 0x252F
        int     0x21
        pop     ds
        mov     byte ptr [int2f_hooked], 1
        lea     si, msg_hooked
        call    log
        mov     ax, [repaint_fn+2]
        call    loghex
        mov     ax, [repaint_fn]
        call    loghex
        call    lognl
        pop     es
        popa
9:      ret

# unhook_2f: put the old INT 2Fh vector back. DS = DGROUP.
unhook_2f:
        cmp     byte ptr [int2f_hooked], 0
        je      9f
        push    ax
        push    dx
        push    ds
        mov     ax, 0x252F
        lds     dx, dword ptr [old_int2f]
        int     0x21
        pop     ds
        pop     dx
        pop     ax
        mov     byte ptr [int2f_hooked], 0
9:      ret

int2f_hook:
        cmp     ax, 0x4001
        je      1f
        cmp     ax, 0x4002
        je      1f
        sub     sp, 4                   # chain: return into the old handler
        push    bp
        mov     bp, sp
        push    ds
        push    ax
        MOV_AX_DGROUP
        mov     ds, ax
        mov     ax, [old_int2f]
        mov     [bp+2], ax
        mov     ax, [old_int2f+2]
        mov     [bp+4], ax
        pop     ax
        pop     ds
        pop     bp
        retf
1:      push    ds
        pushad
        push    es
        mov     bp, sp
        and     word ptr [bp+2+32+2+4], 0xFFFE  # clear CF in the caller's flags
        mov     bx, ax
        MOV_AX_DGROUP
        mov     ds, ax
        cmp     bx, 0x4001
        jne     2f
        call    screen_away
        jmp     3f
2:      call    screen_back
3:      pop     es
        popad
        pop     ds
        iret

screen_away:
        lea     si, msg_away
        call    log
        les     bx, dword ptr [lp_pdev]
        mov     ax, es
        or      ax, bx
        jz      9f
        or      word ptr es:[bx+deFlags], BUSY
9:      ret

screen_back:
        lea     si, msg_back
        call    log
        les     bx, dword ptr [lp_pdev]
        mov     ax, es
        or      ax, bx
        jz      9f
        mov     bx, 4                   # ASVGA still off? Set the mode.
        call    asvga_get
        test    al, 1
        jnz     4f
        call    set_mode
        jmp     1f
4:      mov     ax, 1                   # (already on: the mini-VDD restored it) ARTYVDD:
        call    vxd_call                # our mode is on again
1:      cmp     word ptr [palettized], 0
        je      2f
        xor     ax, ax                  # the palette, which the DOS program changed
        mov     cx, 256
        call    set_dac
2:      les     bx, dword ptr [lp_pdev]
        and     word ptr es:[bx+deFlags], ~BUSY
        call    repaint
9:      ret

# repaint: have USER repaint the screen, now or when it allows repaints again.
repaint:
        mov     byte ptr [repaint_pending], 1
        cmp     byte ptr [repaint_off], 0
        jne     9f
        mov     ax, [repaint_fn]
        or      ax, [repaint_fn+2]
        jz      9f
        mov     byte ptr [repaint_pending], 0
        lea     si, msg_repaint
        call    log
        call    dword ptr [repaint_fn]
9:      ret

# ================================================================ ValidateMode(DISPVALMODE FAR *)
#   DISPVALMODE: dvmSize, dvmBpp, dvmXRes, dvmYRes
EXP_ValidateMode_700:
        push    bp
        mov     bp, sp
        push    ds
        push    si
        MOV_AX_DGROUP
        mov     ds, ax
        les     si, dword ptr [bp+6]
        mov     ax, es:[si+4]
        mov     bx, es:[si+6]
        mov     cx, es:[si+2]
        push    si
        lea     si, msg_validate
        call    log
        pop     si
        call    loghex
        xchg    ax, bx
        call    loghex
        xchg    ax, bx
        push    ax
        mov     ax, cx
        call    loghex
        pop     ax
        call    lognl
        call    mode_ok
        mov     ax, 0                   # VALMODE_YES
        jnc     1f
        mov     ax, 1                   # VALMODE_NO_WRONGDRV
1:      pop     si
        pop     ds
        pop     bp
        retf    4

# ================================================================ data
        .data
lp_pdev:        .long   0               # the screen PDevice (DIBENGINE)
lp_ctab:        .long   0               # its colour table (8 bpp)
pdev_size:      .word   48              # DIB engine PDevice size (from GDIINFO)
fb_sel:         .word   0
reg_sel:        .word   0               # the blitter's registers (map_regs)
fb_lin:         .long   0
fb_units:       .word   FB_SIZE_HI      # video memory mapped, 64 KB units (map_fb)
scr_w:          .word   640
scr_h:          .word   480
scr_bpp:        .word   16
palettized:     .word   0
blt_ok:         .byte   0               # the 2D blitter is there (map_regs)
blt_ver:        .byte   0               # its version: 2 fill, 3 fill + copy, 4 + hardware cursor, 5 + mono expand
e_logn:         .byte   0               # (TXTWHY) ExtTextOut calls (mod 256)
e_last:         .byte   0               # (TXTWHY) the last letter sent
txt_mode:       .byte   0               # text (ExtTextOut): 0 the DIB engine, 1 the blitter, 2 txt_soft (BLT_SOFT)
t_cmd:          .byte   0               # text: the blitter command (3 expand, 4 16 bpp, 8 opaque)
        .ifndef TLOGN
        .set    TLOGN, 12
        .endif
t_logn:         .byte   TLOGN           # DrawTextBitmap / DrawOpaqueRect calls still to log
t_logr:         .byte   TLOGN / 2
        .ifdef CLKLOG
clk_f:          .byte   0               # (CLKLOG) this ExtTextOut call is being logged
        .endif
t_x0:           .word   0               # the visible part: its first pixel, width, rows left
t_y0:           .word   0
t_w:            .word   0
t_h:            .word   0
t_sx:           .word   0               # the first pixel's bit in a bitmap row
t_sy:           .word   0               # the next bitmap row to draw
t_wb:           .word   0               # bitmap row length (bytes)
t_nb:           .word   0               # rows per band
t_n:            .word   0               # rows in this band
t_fg:           .long   0
t_bg:           .long   0
s_dst:          .long   0               # this band's first destination byte, the screen pitch
s_pitch:        .long   0
p_dtb:          FARPTR_CODE txt_bitmap  # the DIB_ExtTextOutExt callbacks
p_dor:          FARPTR_CODE txt_rect
soft_buf:       .fill   2048, 1, 0      # txt_soft's bit buffer (the blitter's, in RAM)
bm_delta:       .long   0               # BitBlt from a memory bitmap: its scan delta, bits, first byte
bm_lin:         .long   0
bm_start:       .long   0
pt_lin:         .long   0               # pt_buf's linear address (for ARTYVDD)
pt_buf:         .space  2048            # page-table entries from ARTYVDD (512)
of_l:           .long   0               # Output: the rectangle, the clip, colours
of_t:           .long   0
of_r:           .long   0
of_b:           .long   0
of_cl:          .long   0
of_ct:          .long   0
of_cr:          .long   0
of_cb:          .long   0
of_bc:          .word   0
of_pc:          .word   0
of_hasb:        .byte   0
of_hasp:        .byte   0
        .ifdef OPSTAT
op_cnt:         .space  44              # Output: calls, rectangles (+2), rejects (+4 device, +6 blitter/cursor/bpp/busy, +8 ROP, +10 brush, +12 pen), drawn (+40)
op_ns:          .byte   0
op_samp:        .space  608
op_hist:        .space  192
cur_ev:         .space  16              # cursor: SetCursor shape / NULL, MoveCursor, ReEnable, CR_EN after ReEnable
op_hdr:         .asciz  "OP "
op_hhdr:        .asciz  "OH "
op_chdr:        .asciz  "OC "
op_fhdr:        .asciz  "OF "
fw_cnt:         .space  204             # forwarded export calls by ordinal (0-101)
op_shdr:        .asciz  "OS "
        .endif              # Output: the hollow brush for an outline (DIB engine brush header)
cur_kept:       .byte   0               # (#41) 0 none, 1 a shape in cur_buf, 2 hidden (NULL)
cur_buf:        .space  4108
cur_on:         .byte   0               # the hardware cursor is enabled (CR_EN = 1)
hw_cur:         .byte   0               # the hardware cursor is the one shown (SetCursor)
cur_bpp:        .byte   0               # the XOR image's bits per pixel (SetCursor)
cur_cn:         .byte   0               # colour codes in use
cur_px:         .byte   0               # pixel counter
cur_cv:         .word   0, 0, 0, 0      # the XOR value of each colour code
cur_hx:         .word   0               # its hotspot
cur_hy:         .word   0
cur_mx:         .word   0               # the mouse position (MoveCursor)
cur_my:         .word   0
bb_logn:        .byte   16              # screen PATCOPY brushes still to log
reenabling:     .byte   0               # inside ReEnable: keep the I/O trap state
keep_pal:       .byte   0               # inside ReEnable from 8 bpp to 8 bpp: keep the colour table
vdd_entry:      .long   0
vxd_api:        .long   0               # ARTYVDD's API entry (vxd_call), 0 if none
str_vxd:        .ascii  "ARTYVDD "      # (8 characters, for INT 2Fh 1684h by name)
old_int2f:      .long   0               # INT 2Fh handler before ours
repaint_fn:     .long   0               # USER.275 RepaintScreen
int2f_hooked:   .byte   0
        .ifdef MODMAP
mm_done:        .byte   0
mm_self:        .asciz  "MM SELF CS "
mm_mm:          .asciz  "MM "
mm_names:       .asciz  "KERNEL"
                .asciz  "USER"
                .asciz  "GDI"
                .asciz  "DIBENG"
                .asciz  "DISPLAY"
                .asciz  "ARTYSVGA"
                .asciz  "MMSYSTEM"
                .asciz  "SYSTEM"
                .asciz  "KEYBOARD"
                .asciz  "MOUSE"
                .asciz  "SOUND"
                .asciz  "COMM"
                .asciz  "SHELL"
                .asciz  "VER"
                .asciz  "COMMCTRL"
                .asciz  "TOOLHELP"
                .byte   0
        .endif
repaint_off:    .byte   0               # UserRepaintDisable(TRUE) in effect
repaint_pending: .byte  0
str_user:       .asciz  "USER"
vm_handle:      .word   0
dispinfo:       .fill   DISPLAYINFO_SIZE, 1, 0
p_begin_access: FARPTR_IMP DIBENG, 105
p_end_access:   FARPTR_IMP DIBENG, 106
p_color_info:   FARPTR_IMP DIBENG, 2
pix_tmp:        .long   0               # brush_pix: DIB_ColorInfo's physical colour

# Windows' 20 static colours (RGBQUAD: blue, green, red, flags)
static_lo:
        .byte   0x00, 0x00, 0x00, 0                     # 0 black
        .byte   0x00, 0x00, 0x80, 0                     # 1 dark red
        .byte   0x00, 0x80, 0x00, 0                     # 2 dark green
        .byte   0x00, 0x80, 0x80, 0                     # 3 dark yellow
        .byte   0x80, 0x00, 0x00, 0                     # 4 dark blue
        .byte   0x80, 0x00, 0x80, 0                     # 5 dark magenta
        .byte   0x80, 0x80, 0x00, 0                     # 6 dark cyan
        .byte   0xC0, 0xC0, 0xC0, MAPTOWHITE            # 7 light grey
        .byte   0xC0, 0xDC, 0xC0, MAPTOWHITE | NONSTATIC # 8 money green
        .byte   0xF0, 0xCA, 0xA6, MAPTOWHITE | NONSTATIC # 9 sky blue
static_hi:
        .byte   0xF0, 0xFB, 0xFF, MAPTOWHITE | NONSTATIC # 246 cream
        .byte   0xA4, 0xA0, 0xA0, MAPTOWHITE | NONSTATIC # 247 medium grey
        .byte   0x80, 0x80, 0x80, MAPTOWHITE            # 248 dark grey
        .byte   0x00, 0x00, 0xFF, 0                     # 249 red
        .byte   0x00, 0xFF, 0x00, MAPTOWHITE            # 250 green
        .byte   0x00, 0xFF, 0xFF, MAPTOWHITE            # 251 yellow
        .byte   0xFF, 0x00, 0x00, 0                     # 252 blue
        .byte   0xFF, 0x00, 0xFF, 0                     # 253 magenta
        .byte   0xFF, 0xFF, 0x00, MAPTOWHITE            # 254 cyan
        .byte   0xFF, 0xFF, 0xFF, MAPTOWHITE            # 255 white

msg_init:       .asciz  "ARTY: DriverInit\n"
msg_blt:        .asciz  "ARTY: 2D blitter found\n"
msg_brush:      .asciz  "ARTY: PATCOPY brush "
msg_pb1:        .asciz  "ARTY: probe BeginAccess... "
msg_pb2:        .asciz  "returned; EndAccess... "
msg_pb3:        .asciz  "returned\n"
msg_fk:         .asciz  "ARTY: accelerated fill done\n"
msg_fkc:        .asciz  "ARTY: accelerated copy done\n"
msg_txt:        .asciz  "ARTY: text bitmap flags fg bg x y wb h clip "
msg_trect:      .asciz  "ARTY: text rect bg x y w h "
msg_cur:        .asciz  "ARTY: SetCursor w h wbytes color/bpp "
msg_curhw:      .asciz  "ARTY: cursor -> hardware\n"
msg_cursw:      .asciz  "ARTY: cursor -> software (shape)\n"
msg_enable:     .asciz  "ARTY: Enable style "
msg_config:     .asciz  "ARTY: settings x y bpp "
msg_default:    .asciz  "ARTY: using 640x480x16\n"
msg_inquire:    .asciz  "ARTY: GDIINFO for "
msg_enabled:    .asciz  "ARTY: enabled x y bpp selector "
msg_noasvga:    .asciz  "ARTY: no ASVGA hardware\n"
msg_nomap:      .asciz  "ARTY: framebuffer mapping failed\n"
msg_nopdev:     .asciz  "ARTY: CreateDIBPDevice failed\n"
msg_disable:    .asciz  "ARTY: Disable\n"
msg_4007:       .asciz  "ARTY: INT 2F 4007\n"
msg_4007_done:  .asciz  "ARTY: INT 2F 4007 returned\n"
msg_reenable:   .asciz  "ARTY: ReEnable\n"
msg_reenfail:   .asciz  "ARTY: ReEnable failed, old mode back\n"
msg_validate:   .asciz  "ARTY: ValidateMode x y bpp "
msg_hooked:     .asciz  "ARTY: INT 2Fh hooked, RepaintScreen "
msg_away:       .asciz  "ARTY: screen switch away (INT 2F 4001)\n"
msg_back:       .asciz  "ARTY: screen switch back (INT 2F 4002)\n"
msg_repaint:    .asciz  "ARTY: RepaintScreen\n"
msg_nl:         .asciz  "\n"
