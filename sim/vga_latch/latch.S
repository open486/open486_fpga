# VGA planar read right after a write to the same address (TASKS #51): the load must reach the VGA (read map,
# latches), not take the stored value from core 2's store-to-load forwarding. Windows' VGA.DRV (safe mode) saves /
# restores the cursor's background through the latches this way.
#   cd sim/pc_soc && make verilator ROM=cpu_smoke ROM_SRC=../vga_latch/latch.S   -> POST 01 = pass, BD = fail
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, 0xA000
        mov     es, ax
        mov     dx, 0x3C4
        mov     ax, 0x0604              # sequencer memory mode: planar (no chain 4), extended memory
        out     dx, ax
        mov     ax, 0x0F02              # map mask: all planes
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0506              # misc: graphics, A0000-AFFFF
        out     dx, ax
        mov     ax, 0x0005              # write mode 0, read mode 0
        out     dx, ax
        mov     ax, 0x0003              # no rotate, replace
        out     dx, ax
        mov     ax, 0x0001              # set / reset off
        out     dx, ax
        mov     ax, 0xFF08              # bit mask: all bits
        out     dx, ax
        mov     dword ptr es:[0x100], 0  # all four planes 0 at 100h-103h
        mov     dx, 0x3C4
        mov     ax, 0x0102              # map mask: plane 0 only
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0104              # read map: plane 1
        out     dx, ax
        xor     bp, bp                  # failures
        # byte: write plane 0, read plane 1 at once
        mov     al, 0x55
        mov     es:[0x100], al
        mov     bl, es:[0x100]
        cmp     bl, 0
        je      1f
        inc     bp
1:      # dword
        mov     eax, 0x5A5A5A5A
        mov     es:[0x100], eax
        mov     ecx, es:[0x100]
        cmp     ecx, 0
        je      2f
        inc     bp
2:      # read map plane 0: the written values are there
        mov     ax, 0x0004
        out     dx, ax
        mov     ecx, es:[0x100]
        cmp     ecx, 0x5A5A5A5A
        je      3f
        add     bp, 4
3:      # rep movsb in write mode 1 (latch copy, the save-under of VGA.DRV): each byte read loads the latches, each
        # write stores them - a dword copy (C10) would store one byte's latches into four
        mov     dx, 0x3C4
        mov     ax, 0x0F02              # map mask: all planes
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0005              # write mode 0
        out     dx, ax
        mov     dx, 0x3C4
        mov     cl, 0
5:      mov     al, 2                   # map mask: plane cl only
        mov     ah, 1
        shl     ah, cl
        out     dx, ax
        mov     al, cl                  # source byte k of plane p: 0x10 * p + k + 1
        shl     al, 4
        inc     al
        mov     es:[0x300], al
        inc     al
        mov     es:[0x301], al
        inc     al
        mov     es:[0x302], al
        inc     al
        mov     es:[0x303], al
        inc     cl
        cmp     cl, 4
        jb      5b
        mov     ax, 0x0F02
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0105              # write mode 1
        out     dx, ax
        push    ds
        mov     ax, 0xA000
        mov     ds, ax
        mov     si, 0x300
        mov     di, 0x400
        mov     cx, 4
        cld
        rep     movsb
        pop     ds
        mov     ax, 0x0005              # write mode 0
        out     dx, ax
        mov     bl, 0                   # check every plane of 400h-403h
6:      mov     al, 4                   # read map: plane bl
        mov     ah, bl
        out     dx, ax
        mov     ecx, es:[0x400]         # destination = source, plane by plane
        mov     eax, es:[0x300]
        cmp     ecx, eax
        je      7f
        or      bp, 8
7:      inc     bl
        cmp     bl, 4
        jb      6b
        mov     ax, bp
        mov     al, 0x01
        test    bp, bp
        jz      4f
        mov     al, 0xBD
4:      out     0x80, al
        mov     ax, bp
        out     0x80, al
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
