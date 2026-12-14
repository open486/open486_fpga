# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# QEMU support (test scaffolding, harmless on the board): QEMU's PC hands the VGA BIOS over
# its fw_cfg interface (file "vgaroms/vgabios.bin", ports 510h/511h) instead of mapping it at
# C0000h. If C000:0000 holds no ROM and fw_cfg answers "QEMU", copy that file to C0000h.
# On the board 510h/511h are outside the CPU's I/O window and read FFh: nothing happens.

        .set FW_CFG_SEL, 0x510
        .set FW_CFG_DATA, 0x511

qemu_load_vga_rom:
        push    ds
        push    es
        pushad
        mov     ax, 0xC000
        mov     es, ax
        cmp     word ptr es:[0], 0xAA55
        je      9f
        mov     dx, FW_CFG_SEL          # signature
        xor     ax, ax
        out     dx, ax
        inc     dx
        in      al, dx
        cmp     al, 'Q'
        jne     9f
        in      al, dx
        cmp     al, 'E'
        jne     9f
        dec     dx                      # file directory: big-endian count, 64-byte entries
        mov     ax, 0x0019
        out     dx, ax
        inc     dx
        call    fw_be32
        mov     ecx, eax
        jecxz   9f
1:      call    fw_be32                 # size
        mov     ebx, eax
        in      al, dx                  # select (big-endian)
        mov     ah, al
        in      al, dx
        mov     bp, ax
        in      al, dx                  # reserved
        in      al, dx
        lea     si, fw_vga_name         # 56-byte name
        xor     di, di                  # DI = 0: still matching
        push    cx
        mov     cx, 56
2:      in      al, dx
        cmp     di, 0
        jne     3f
        cmp     al, cs:[si]
        je      4f
        mov     di, 1                   # mismatch
        jmp     3f
4:      test    al, al
        jz      5f                      # matched through the terminator
        inc     si
        jmp     3f
5:      mov     di, 2
3:      loop    2b
        pop     cx
        cmp     di, 2
        je      6f
        dec     ecx
        jnz     1b
        jmp     9f
6:      cmp     ebx, 0x10000            # copy the file to C000:0000
        ja      9f
        mov     dx, FW_CFG_SEL
        mov     ax, bp
        out     dx, ax
        inc     dx
        mov     cx, bx
        xor     di, di
        rep insb
9:      popad
        pop     es
        pop     ds
        ret

fw_be32:                                # EAX <- 4 big-endian bytes from DX
        in      al, dx
        shl     eax, 8
        in      al, dx
        shl     eax, 8
        in      al, dx
        shl     eax, 8
        in      al, dx
        ret

        .section .rodata
fw_vga_name: .asciz "vgaroms/vgabios.bin"
        .text
