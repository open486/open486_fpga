# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Booting from the CD-ROM drive (docs/SYS_BIOS.md "CD boot"): El Torito 1.0 - the boot record volume descriptor at
# sector 17, the boot catalog's validation entry and initial / default entry - read through the drive's own ATAPI
# interface (PACKET + READ(10) on the primary channel's slave, polled), as an OS driver would. The three kinds:
#   no emulation      the image is loaded where the catalog says; the CD is drive E0h (INT 13h 41h / 42h / 44h / 48h,
#                     2048-byte sectors)
#   floppy emulation  1.2 / 1.44 / 2.88 MB: the image is drive 00h (INT 13h 00h-18h as a floppy, read-only); there is no
#                     real floppy in this PC, so nothing moves to 01h
#   hard disk         the image is drive 80h (its geometry from its partition table), the real disk moves to 81h
# INT 13h 4Bh: AL = 01h the specification packet, 00h the same and the emulation ends (the drives as before the boot).
# Memory at boot: 9000:0000 the boot record and the catalog (2 KB). EBDA E6h-F9h: the boot's state (sys.inc).

        .set CDB_SEG, 0x9000

# ---------------------------------------------------------------- the disc through the drive (ATAPI, polled)
# 512-byte blocks EBX.. of the disc (ECX of them, > 0) -> ES:DI: one READ(10) for the 2048-byte sectors that hold
# them; the blocks before and after are dropped. A command that fails (UNIT ATTENTION after a disc change, not ready)
# is tried 4 times. DS = 40h. CF + AH: failed (80h timeout, 20h the drive refused it). Keeps the other registers.
        .set CDR_TRIES, -2
        .set CDR_KEEP,  -6              # blocks still to store (dword)
        .set CDR_SKIP,  -8              # blocks still to drop before them
        .set CDR_PKT,   -20             # the packet (12 bytes)
cd_rdb:
        pushad
        push    es
        mov     bp, sp                  # [BP] ES, [BP + 2] EDI, + 18 EBX, + 26 ECX, + 30 EAX
        sub     sp, 20
        mov     word ptr [bp + CDR_TRIES], 4
1:      mov     es, [bp]
        mov     di, [bp + 2]
        mov     ebx, [bp + 18]
        mov     ecx, [bp + 26]
        mov     [bp + CDR_KEEP], ecx
        mov     ax, bx
        and     ax, 3
        mov     [bp + CDR_SKIP], ax
        movzx   eax, ax
        add     eax, ecx
        add     eax, 3
        shr     eax, 2                  # sectors
        mov     word ptr [bp + CDR_PKT], 0x0028
        mov     byte ptr [bp + CDR_PKT + 6], 0
        xchg    al, ah
        mov     [bp + CDR_PKT + 7], ax
        mov     byte ptr [bp + CDR_PKT + 9], 0
        mov     word ptr [bp + CDR_PKT + 10], 0
        shr     ebx, 2
        bswap   ebx
        mov     [bp + CDR_PKT + 2], ebx
        call    ide_wait                # (the device selected before)
        mov     ah, 0x80
        jc      7f
        mov     dx, P_IDE + 6           # the slave
        mov     al, 0xB0
        out     dx, al
        call    ide_wait
        mov     ah, 0x80
        jc      7f
        mov     dx, P_IDE + 1           # PIO
        xor     al, al
        out     dx, al
        mov     dx, P_IDE + 4           # byte count limit F800h
        out     dx, al
        inc     dx
        mov     al, 0xF8
        out     dx, al
        mov     dx, P_IDE + 7
        mov     al, 0xA0                # PACKET
        out     dx, al
        call    ide_wait_drq
        jc      7f
        lea     si, [bp + CDR_PKT]
        mov     cx, 6
        mov     dx, P_IDE
2:      mov     ax, ss:[si]
        out     dx, ax
        add     si, 2
        loop    2b
3:      call    ide_wait
        mov     ah, 0x80
        jc      7f
        test    al, 0x08                # DRQ: a block of data
        jz      5f
        mov     dx, P_IDE + 4           # its size
        in      al, dx
        mov     cl, al
        inc     dx
        in      al, dx
        mov     ch, al
        shr     cx, 1                   # (words)
        jz      6f
4:      mov     bx, 256                 # up to the next 512-byte block
        cmp     cx, bx
        jae     41f
        mov     bx, cx
41:     sub     cx, bx
        push    cx
        mov     cx, bx
        mov     dx, P_IDE
        cmp     word ptr [bp + CDR_SKIP], 0
        jne     42f
        cmp     dword ptr [bp + CDR_KEEP], 0
        je      43f
        dec     dword ptr [bp + CDR_KEEP]
        mov     ax, di                  # (ES:DI normalized: a block never wraps)
        shr     ax, 4
        mov     bx, es
        add     bx, ax
        mov     es, bx
        and     di, 0x0F
        rep insw
        jmp     44f
42:     dec     word ptr [bp + CDR_SKIP]
43:     in      ax, dx
        loop    43b
44:     pop     cx
        test    cx, cx
        jnz     4b
        jmp     3b
5:      test    al, 0x01                # the end: ERR = CHECK CONDITION
        jnz     6f
        cmp     dword ptr [bp + CDR_KEEP], 0    # (all there?)
        je      9f
6:      mov     ah, 0x20
7:      dec     word ptr [bp + CDR_TRIES]
        jnz     1b
        mov     [bp + 31], ah
        mov     sp, bp
        pop     es
        popad
        stc
        ret
9:      mov     sp, bp
        pop     es
        popad
        clc
        ret

# ---------------------------------------------------------------- the boot
# Boot from the disc in the drive; returns only if it cannot (the reason said). DS = 40h, FS = EBDA.
cd_boot:
        cmp     byte ptr fs:[E_CD_STAT], 2      # (no drive in this bitstream, or off: not a boot device)
        jb      9f
        lea     si, msg_cdb_nodisc
        je      8f                              # (no CDROMS partition)
        mov     al, fs:[E_CD_CUR]
        cmp     al, 0xFF
        je      8f
        call    cd_ident                        # EDX = the disc's size
        mov     fs:[E_EL_DSZ], edx
        push    CDB_SEG
        pop     es
        mov     ebx, 17 * 4                     # the boot record volume descriptor
        call    cdb_rd4
        jc      8f
        lea     si, msg_cdb_norec
        xor     bx, bx
1:      mov     al, cs:[cdb_brvd + bx]          # 0, "CD001", 1, "EL TORITO SPECIFICATION"
        cmp     al, es:[bx]
        jne     8f
        inc     bx
        cmp     bx, 30
        jb      1b
        mov     ebx, es:[0x47]                  # the catalog
        cmp     ebx, fs:[E_EL_DSZ]
        jae     8f
        shl     ebx, 2
        call    cdb_rd4
        jc      8f
        lea     si, msg_cdb_norec
        cmp     byte ptr es:[0], 1              # the validation entry: header 1, key 55h AAh, words summing to 0
        jne     8f
        cmp     word ptr es:[0x1E], 0xAA55
        jne     8f
        xor     ax, ax
        xor     bx, bx
2:      add     ax, es:[bx]
        add     bx, 2
        cmp     bx, 32
        jb      2b
        test    ax, ax
        jnz     8f
        lea     si, msg_cdb_noent
        cmp     byte ptr es:[0x20], 0x88        # the initial / default entry: bootable
        jne     8f
        mov     al, es:[0x21]                   # media
        and     al, 0x0F
        cmp     al, 4
        ja      8f
        mov     fs:[E_EL_MEDIA], al
        mov     ax, es:[0x22]                   # load segment (0: 07C0h)
        test    ax, ax
        jnz     3f
        mov     ax, 0x07C0
3:      mov     fs:[E_EL_LSEG], ax
        mov     ax, es:[0x26]                   # 512-byte sectors to load (0: 1)
        test    ax, ax
        jnz     4f
        inc     ax
4:      mov     fs:[E_EL_CNT], ax
        mov     eax, es:[0x28]                  # the image's first sector
        cmp     eax, fs:[E_EL_DSZ]
        jae     8f
        mov     fs:[E_EL_LBA], eax
        movzx   bx, byte ptr fs:[E_EL_MEDIA]    # the drive and its geometry
        mov     al, cs:[cdb_drv + bx]
        mov     fs:[E_EL_DRV], al
        dec     bx
        js      6f
        cmp     bx, 3
        je      5f
        mov     word ptr fs:[E_EL_CYL], 80      # a floppy: 80 cylinders, 2 heads
        mov     byte ptr fs:[E_EL_HEAD], 2
        mov     al, cs:[cdb_spt + bx]
        mov     fs:[E_EL_SPT], al
        jmp     6f
5:      mov     ebx, fs:[E_EL_LBA]              # a hard disk: the geometry its partition table was made with
        shl     ebx, 2
        call    cdb_rd4
        jc      8f
        lea     si, msg_cdb_noent
        cmp     word ptr es:[510], 0xAA55
        jne     8f
        mov     bx, 446 - 16
51:     add     bx, 16
        cmp     bx, 510
        jae     8f
        cmp     byte ptr es:[bx + 4], 0         # the first partition
        je      51b
        mov     al, es:[bx + 5]                 # its end: head, sector, cylinder
        inc     al
        jz      8f
        mov     fs:[E_EL_HEAD], al
        mov     al, es:[bx + 6]
        mov     ah, al
        and     al, 0x3F
        jz      8f
        mov     fs:[E_EL_SPT], al
        shr     ah, 6
        mov     al, es:[bx + 7]
        inc     ax
        mov     fs:[E_EL_CYL], ax
6:      mov     es, fs:[E_EL_LSEG]              # the image
        xor     di, di
        mov     ebx, fs:[E_EL_LBA]
        shl     ebx, 2
        movzx   ecx, word ptr fs:[E_EL_CNT]
        lea     si, msg_cdb_read
        call    cd_rdb
        jc      8f
        mov     byte ptr fs:[E_EL_ACT], 3       # booted from the CD, its drive served
        call    el_on
        lea     si, msg_cdb_boot
        call    puts
        call    logo_defer
        mov     dl, fs:[E_EL_DRV]
        push    word ptr fs:[E_EL_LSEG]         # -> load segment : 0
        push    0
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        retf
8:      push    si
        lea     si, msg_cdb
        call    puts
        pop     si
        call    puts
9:      ret
# one 2048-byte sector at block EBX -> CDB_SEG:0 (ES = CDB_SEG). CF: failed (SI = the message)
cdb_rd4:
        xor     di, di
        mov     ecx, 4
        lea     si, msg_cdb_read
        jmp     cd_rdb

# the emulated drive into the machine: a floppy in the equipment word and INT 1Eh's table; a hard disk counted
# (DS = 40h, FS = EBDA)
el_on:  mov     al, fs:[E_EL_MEDIA]
        test    al, al
        jz      9f
        cmp     al, 4
        je      1f
        and     byte ptr ds:[B_EQUIP], 0x3F     # one floppy drive
        or      byte ptr ds:[B_EQUIP], 0x01
        movzx   bx, al
        shl     bx, 1
        mov     ax, cs:[cdb_ptab - 2 + bx]
        jmp     el_v1e
1:      inc     byte ptr ds:[B_HDCOUNT]
9:      ret
# ... and out again (INT 13h 4Bh AL = 00h, INT 19h): the drives as they were (no emulation: E0h stays)
el_off: test    byte ptr fs:[E_EL_ACT], 2
        jz      9f
        mov     al, fs:[E_EL_MEDIA]
        test    al, al
        jz      9f
        and     byte ptr fs:[E_EL_ACT], 0xFD
        cmp     al, 4
        je      1f
        and     byte ptr ds:[B_EQUIP], 0xFE
        cmp     byte ptr fs:[E_FD_STAT], 2      # (our own drive A: is there again)
        jne     2f
        or      byte ptr ds:[B_EQUIP], 0x01
2:      mov     ax, offset floppy_params
el_v1e: push    ds                              # INT 1Eh -> F000:AX
        push    0
        pop     ds
        mov     ds:[0x1E * 4], ax
        mov     word ptr ds:[0x1E * 4 + 2], 0xF000
        pop     ds
        ret
1:      dec     byte ptr ds:[B_HDCOUNT]
9:      ret

# ---------------------------------------------------------------- INT 13h for the CD's drive (disk.S int13)
# 4Bh, any drive: AL = 00h terminate the emulation / 01h status; DS:SI = the specification packet (13h bytes)
el_4b:  test    byte ptr fs:[E_EL_ACT], 1
        jz      hd_bad
        cmp     al, 1
        ja      hd_bad
        mov     es, [bp + F_DS]
        mov     di, [bp + F_SI]
        mov     byte ptr es:[di], 0x13
        mov     cl, fs:[E_EL_MEDIA]
        mov     es:[di + 1], cl
        mov     cl, fs:[E_EL_DRV]
        mov     es:[di + 2], cl
        mov     byte ptr es:[di + 3], 0         # controller 0
        mov     ecx, fs:[E_EL_LBA]
        mov     es:[di + 4], ecx
        mov     word ptr es:[di + 8], 1         # ATAPI: the slave
        mov     word ptr es:[di + 10], 0        # (no user buffer)
        mov     cx, fs:[E_EL_LSEG]
        mov     es:[di + 12], cx
        mov     cx, fs:[E_EL_CNT]
        mov     es:[di + 14], cx
        call    el_chs
        mov     es:[di + 16], ch
        mov     es:[di + 17], cl
        mov     es:[di + 18], dh
        test    al, al
        jnz     hd_ok
        call    el_off
        jmp     hd_ok

# the drive's other functions (AH): the emulated drive read-only, the no-emulation drive through the extensions
el_handler:
        lea     si, el_table
1:      cmp     byte ptr cs:[si], ah
        je      2f
        cmp     byte ptr cs:[si], 0xFF
        je      hd_bad
        add     si, 3
        jmp     1b
2:      jmp     word ptr cs:[si + 1]

el_wp:  mov     ah, 0x03                        # write protected
        jmp     hd_ret
# 02h read / 04h verify (emulation): AL sectors at CH / CL / DH, ES:BX
el_read:
        xor     al, al
        jmp     1f
el_verify:
        mov     al, 1
1:      cmp     byte ptr fs:[E_EL_MEDIA], 0
        je      hd_bad
        push    ax
        call    el_lba
        pop     ax
        jc      hd_range
        movzx   ecx, byte ptr [bp + F_AL]
        test    ecx, ecx
        jz      hd_bad
        push    eax
        call    el_total
        mov     edx, ebx
        add     edx, ecx
        cmp     edx, eax
        pop     eax
        ja      hd_range
        test    al, al
        jnz     hd_ok
        mov     eax, fs:[E_EL_LBA]
        shl     eax, 2
        add     ebx, eax
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        call    cd_rdb
        jnc     hd_ok
        mov     byte ptr [bp + F_AL], 0
        jmp     hd_ret
# 08h parameters (emulation)
el_params:
        cmp     byte ptr fs:[E_EL_MEDIA], 0
        je      hd_bad
        call    el_chs
        mov     [bp + F_CH], ch
        mov     [bp + F_CL], cl
        mov     [bp + F_DH], dh
        mov     byte ptr [bp + F_AL], 0
        mov     al, ds:[B_HDCOUNT]
        mov     [bp + F_DL], al
        mov     al, fs:[E_EL_MEDIA]
        cmp     al, 4
        je      hd_ok
        mov     byte ptr [bp + F_DL], 1         # a floppy: one drive, its type (2 1.2 MB, 4 1.44 MB, 6 2.88 MB),
        shl     al, 1                           # its parameter table
        mov     [bp + F_BL], al
        mov     byte ptr [bp + F_BH], 0
# 18h set the media type (a floppy): ES:DI = the parameter table
el_media:
        movzx   bx, byte ptr fs:[E_EL_MEDIA]
        dec     bx
        cmp     bx, 2
        ja      hd_bad
        shl     bx, 1
        mov     ax, cs:[cdb_ptab + bx]
        mov     [bp + F_DI], ax
        mov     word ptr [bp + F_ES], 0xF000
        jmp     hd_ok
# 15h type: a floppy without change line (01h), else a disk (03h, CX:DX sectors)
el_type:
        mov     ah, 0x01
        mov     al, fs:[E_EL_MEDIA]
        dec     al
        cmp     al, 2
        jbe     1f
        call    el_total
        mov     [bp + F_DX], ax
        shr     eax, 16
        mov     [bp + F_CX], ax
        mov     ah, 0x03
1:      mov     [bp + F_AH], ah
        and     word ptr [bp + F_FL], 0xFFFE
        INT_LEAVE
# 41h (no emulation): extensions, packet access
el_xchk:
        cmp     byte ptr fs:[E_EL_MEDIA], 0
        jne     hd_bad
        jmp     hd_ext_check
# 42h read / 44h verify (no emulation): DS:SI = packet { 10h, 0, count, offset, segment, LBA qword }, 2048-byte sectors
el_xread:
        xor     al, al
        jmp     1f
el_xver:
        mov     al, 1
1:      cmp     byte ptr fs:[E_EL_MEDIA], 0
        jne     hd_bad
        mov     es, [bp + F_DS]
        mov     si, [bp + F_SI]
        mov     ebx, es:[si + 8]
        cmp     dword ptr es:[si + 12], 0
        jne     3f
        movzx   ecx, word ptr es:[si + 2]
        mov     edx, ebx
        add     edx, ecx
        jc      3f
        cmp     edx, fs:[E_EL_DSZ]
        ja      3f
        test    al, al
        jnz     hd_ok
        test    ecx, ecx
        jz      hd_ok
        shl     ebx, 2
        shl     ecx, 2
        mov     di, es:[si + 4]
        push    es
        mov     es, es:[si + 6]
        call    cd_rdb
        pop     es
        jnc     hd_ok
        mov     word ptr es:[si + 2], 0
        jmp     hd_ret
3:      mov     word ptr es:[si + 2], 0
        jmp     hd_range
# 48h parameters (no emulation): removable, no CHS, the disc's sectors of 2048 bytes
el_xparm:
        cmp     byte ptr fs:[E_EL_MEDIA], 0
        jne     hd_bad
        mov     es, [bp + F_DS]
        mov     di, [bp + F_SI]
        cmp     word ptr es:[di], 0x1A
        jb      hd_bad
        mov     word ptr es:[di + 2], 0x0004
        xor     eax, eax
        mov     es:[di + 4], eax
        mov     es:[di + 8], eax
        mov     es:[di + 12], eax
        mov     es:[di + 20], eax
        mov     eax, fs:[E_EL_DSZ]
        mov     es:[di + 16], eax
        mov     word ptr es:[di + 24], 2048
        jmp     hd_xp_end

# CH / CL / DH of the frame -> EBX = the emulated drive's sector (CF: outside it)
el_lba: mov     cx, [bp + F_CX]
        mov     dh, [bp + F_DH]
        movzx   eax, ch
        movzx   ebx, cl
        and     bl, 0xC0
        shl     bx, 2
        or      ax, bx                          # cylinder
        cmp     ax, fs:[E_EL_CYL]
        jae     9f
        movzx   ebx, dh
        cmp     bl, fs:[E_EL_HEAD]
        jae     9f
        movzx   edx, byte ptr fs:[E_EL_HEAD]
        imul    eax, edx
        add     eax, ebx
        movzx   edx, byte ptr fs:[E_EL_SPT]
        imul    eax, edx
        movzx   ebx, cl
        and     bl, 0x3F
        jz      9f
        cmp     bl, fs:[E_EL_SPT]
        ja      9f
        dec     ebx
        add     ebx, eax
        clc
        ret
9:      stc
        ret
# EAX = the drive's sectors: the emulated geometry's, or the disc's (no emulation)
el_total:
        mov     eax, fs:[E_EL_DSZ]
        cmp     byte ptr fs:[E_EL_MEDIA], 0
        je      1f
        push    edx
        movzx   eax, word ptr fs:[E_EL_CYL]
        movzx   edx, byte ptr fs:[E_EL_HEAD]
        imul    eax, edx
        movzx   edx, byte ptr fs:[E_EL_SPT]
        imul    eax, edx
        pop     edx
1:      ret
# CH / CL / DH as INT 13h 08h gives them: the last cylinder (at most 1023), sectors, the last head (no emulation: 0)
el_chs: xor     cx, cx
        xor     dh, dh
        cmp     byte ptr fs:[E_EL_MEDIA], 0
        je      1f
        push    ax
        mov     ax, fs:[E_EL_CYL]
        cmp     ax, 1024
        jbe     2f
        mov     ax, 1024
2:      dec     ax
        mov     ch, al
        shl     ah, 6
        mov     cl, fs:[E_EL_SPT]
        or      cl, ah
        mov     dh, fs:[E_EL_HEAD]
        dec     dh
        pop     ax
1:      ret

        .section .rodata
el_table:
        .byte 0x00
        .word hd_ok
        .byte 0x01
        .word hd_status
        .byte 0x02
        .word el_read
        .byte 0x03
        .word el_wp
        .byte 0x04
        .word el_verify
        .byte 0x05
        .word el_wp
        .byte 0x08
        .word el_params
        .byte 0x0C
        .word hd_ok
        .byte 0x0D
        .word hd_ok
        .byte 0x10
        .word hd_ok
        .byte 0x11
        .word hd_ok
        .byte 0x15
        .word el_type
        .byte 0x16
        .word hd_ok
        .byte 0x17
        .word hd_ok
        .byte 0x18
        .word el_media
        .byte 0x41
        .word el_xchk
        .byte 0x42
        .word el_xread
        .byte 0x43
        .word el_wp
        .byte 0x44
        .word el_xver
        .byte 0x47
        .word hd_ok
        .byte 0x48
        .word el_xparm
        .byte 0xFF
cdb_brvd: .byte 0
        .ascii "CD001"
        .byte 1
        .ascii "EL TORITO SPECIFICATION"
cdb_drv:  .byte 0xE0, 0x00, 0x00, 0x00, 0x80    # by media: none, 1.2 / 1.44 / 2.88 MB, hard disk
cdb_spt:  .byte 15, 18, 36
        .p2align 1
cdb_ptab: .word cdb_p12, floppy_params, cdb_p288        # INT 1Eh tables
cdb_p12:  .byte 0xAF, 0x02, 0x25, 0x02, 0x0F, 0x1B, 0xFF, 0x54, 0xF6, 0x0F, 0x08
cdb_p288: .byte 0xAF, 0x02, 0x25, 0x02, 0x24, 0x1B, 0xFF, 0x6C, 0xF6, 0x0F, 0x08
msg_cdb:        .asciz "Not booting from the CD-ROM: "
msg_cdb_nodisc: .asciz "no disc\n"
msg_cdb_read:   .asciz "read error\n"
msg_cdb_norec:  .asciz "not a bootable disc\n"
msg_cdb_noent:  .asciz "no usable boot image\n"
msg_cdb_boot:   .asciz "Booting from CD-ROM...\n"
        .text
