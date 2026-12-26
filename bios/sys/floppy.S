# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Floppy drive A: from images (docs/FLOPPY.md; the hardware: hw/rtl/port/ide_sd.v, FLOPPY). The *.IMG / *.IMA files in the
# CDROMS partition's root directory are listed with the discs (cd.S: cd_dir, cd_walk), sorted by name, up to 32; the table's
# second half (slots 32-63 of the drive's disc table) keeps each one's name, geometry and extents. The hardware knows which
# image is in the drive and moves single card blocks; INT 13h drive 00h here turns cylinder / head / sector into the image's
# block and that into the card's. The disc menu (Ctrl+Alt+Scroll Lock) changes the image at any time: "changed" (06h) once.
# A drive exists only when the card has images. No floppy controller: programs that use the ports 3F0h-3F7h find nothing.
#
# A slot: dwords 0-15 the name; 16 { bit 26 write protected (the file is read-only), 25 name cut, 24 cannot be used, bits 3-0
# extents }; 17 its 512-byte blocks; 18 { sectors, heads, cylinders (word) }; 19-22 the extents' first image blocks (8
# words); 23-30 their first card blocks; 31 why it cannot be used (L_FL).
# The choice: CMOS 4Dh bit 0 (an image chosen), 44h-45h the CRC-16 of its name's first 32 bytes; a type 4 flash record.

# ---------------------------------------------------------------- POST
# EAX = the drive's status (8898h): is the hardware there (FS = EBDA)
fd_init0:
        mov     word ptr fs:[E_FD_STAT], 0      # (and E_FD_N)
        mov     byte ptr fs:[E_FD_CUR], 0xFF
        mov     byte ptr fs:[E_FD_BAD], 0
        mov     word ptr fs:[E_FD_TOT], 0
        mov     byte ptr fs:[E_CD_LB], 0
        test    eax, 0x02000000
        jz      1f
        mov     byte ptr fs:[E_FD_STAT], 1
1:      ret

# CD_NEW (a floppy image), first cluster EBX, size EAX into its own sorted list: cd_insert with the list's bounds swapped
fd_insert:
        push    cx
        mov     cl, fs:[E_CD_N]
        mov     ch, fs:[E_CD_MAX]
        push    cx
        push    word ptr fs:[E_CD_TOT]
        mov     cl, fs:[E_FD_N]
        add     cl, FD_BASE
        mov     fs:[E_CD_N], cl
        mov     byte ptr fs:[E_CD_MAX], FD_BASE + FD_MAX
        mov     cx, fs:[E_FD_TOT]
        mov     fs:[E_CD_TOT], cx
        mov     byte ptr fs:[E_CD_LB], FD_BASE
        call    cd_insert
        mov     cl, fs:[E_CD_N]
        sub     cl, FD_BASE
        mov     fs:[E_FD_N], cl
        mov     cx, fs:[E_CD_TOT]
        mov     fs:[E_FD_TOT], cx
        mov     byte ptr fs:[E_CD_LB], 0
        pop     word ptr fs:[E_CD_TOT]
        pop     cx
        mov     fs:[E_CD_N], cl
        mov     fs:[E_CD_MAX], ch
        pop     cx
        ret

# the images' geometry (from the file's size) and their files for the FAT walk (after cd_prep; GS = CD_LSEG)
fd_prep:
        movzx   cx, byte ptr fs:[E_FD_N]
        test    cx, cx
        jz      9f
        mov     bx, FD_BASE << L_SHIFT
1:      push    cx
        xor     eax, eax
        mov     gs:[bx + L_FL], al
        mov     gs:[bx + L_WN], ax
        mov     gs:[bx + L_CNT], ax
        mov     gs:[bx + L_SEC], eax
        mov     ax, fs:[E_CD_WN]
        mov     gs:[bx + L_W0], ax
        mov     eax, gs:[bx + L_SIZE]
        mov     edx, eax
        shr     eax, 9
        mov     gs:[bx + L_IMG], eax
        lea     si, fd_sizes
        test    dx, 511
        jnz     3f
2:      cmp     word ptr cs:[si], 0
        je      3f
        cmp     ax, cs:[si]
        je      4f
        add     si, 6
        jmp     2b
3:      or      byte ptr gs:[bx + L_FL], 0x04   # not a floppy disk's size
        jmp     5f
4:      test    eax, 0xFFFF0000
        jnz     3b
        mov     eax, cs:[si + 2]
        mov     gs:[bx + L_SEC], eax
        mov     eax, gs:[bx + L_CLUS]
        xor     edi, edi
        mov     si, 0xFFFF
        call    cd_wadd
        jnc     5f
        or      byte ptr gs:[bx + L_FL], 0x01
5:      pop     cx
        add     bx, 1 << L_SHIFT
        dec     cx
        jnz     1b
9:      ret

# after the walk: the images' extents and the table's second half into the drive (FS = EBDA, GS = CD_LSEG)
fd_put: cmp     byte ptr fs:[E_FD_STAT], 0
        je      9f
        push    es
        mov     di, FD_XT
        xor     eax, eax
        mov     cx, FD_MAX * 16
1:      mov     gs:[di], eax
        add     di, 4
        loop    1b
        cmp     byte ptr fs:[E_FD_N], 0         # (nothing found, or nothing walked)
        je      4f
        push    CD_TSEG                 # the extents as found (each image's own in order)
        pop     es
        xor     si, si
        mov     cx, fs:[E_CD_NT]
        test    cx, cx
        jz      4f
2:      movzx   bx, byte ptr es:[si + 3]
        cmp     bl, FD_BASE
        jb      3f
        shl     bx, L_SHIFT
        mov     di, gs:[bx + L_CNT]
        cmp     di, FD_XMAX
        jb      21f
        or      byte ptr gs:[bx + L_FL], 0x01   # too fragmented
        jmp     3f
21:     inc     word ptr gs:[bx + L_CNT]
        sub     bx, FD_BASE << L_SHIFT
        shr     bx, 1                           # (64 bytes each)
        add     bx, FD_XT
        shl     di, 1
        mov     ax, es:[si]
        mov     gs:[bx + di], ax
        shl     di, 1
        mov     eax, es:[si + 4]
        mov     gs:[bx + di + 16], eax
3:      add     si, 8
        dec     cx
        jnz     2b
4:      mov     dx, P_CD
        mov     eax, 0x10000 + FD_SLOT * 32
        out     dx, eax
        add     dx, 4
        push    CD_WSEG
        pop     es
        mov     bx, FD_BASE << L_SHIFT
        mov     bp, FD_XT
        xor     cl, cl
5:      cmp     cl, fs:[E_FD_N]
        jae     8f
        cmp     word ptr gs:[bx + L_WN], 0      # the walk's flags
        je      51f
        mov     si, gs:[bx + L_W0]
        shl     si, W_SHIFT
        mov     al, es:[si + W_FL]
        and     al, 0x03
        or      gs:[bx + L_FL], al
51:     xor     si, si                          # the name
52:     mov     eax, gs:[bx + si]
        out     dx, eax
        add     si, 4
        cmp     si, CD_NAMEL
        jb      52b
        movzx   eax, word ptr gs:[bx + L_CNT]
        cmp     byte ptr gs:[bx + L_FL], 0
        je      53f
        mov     eax, 0x01000000
        inc     byte ptr fs:[E_FD_BAD]
53:     cmp     byte ptr gs:[bx + L_CUT], 0
        je      54f
        or      eax, 0x02000000
54:     cmp     byte ptr gs:[bx + L_KIND], 3    # (a read-only file)
        jne     55f
        or      eax, 0x04000000
55:     out     dx, eax
        mov     eax, gs:[bx + L_IMG]
        out     dx, eax
        mov     eax, gs:[bx + L_SEC]
        out     dx, eax
        mov     si, 12                          # the extents
56:     mov     eax, gs:[bp]
        add     bp, 4
        out     dx, eax
        dec     si
        jnz     56b
        add     bp, 16
        movzx   eax, byte ptr gs:[bx + L_FL]
        out     dx, eax
        jmp     7f
8:      xor     eax, eax                        # an empty slot
        mov     si, 32
81:     out     dx, eax
        dec     si
        jnz     81b
7:      add     bx, 1 << L_SHIFT
        inc     cl
        cmp     cl, FD_MAX
        jb      5b
        pop     es
        cmp     byte ptr fs:[E_FD_N], 0
        je      9f
        mov     byte ptr fs:[E_FD_STAT], 2      # there is a drive
9:      ret

# the drive locked by an earlier POST (cd_relock): its images counted from the table (EAX = the status)
fd_relock:
        call    fd_init0
        cmp     byte ptr fs:[E_FD_STAT], 0
        je      9f
        pushad
        xor     cx, cx
1:      movzx   eax, cl
        shl     eax, 5
        add     eax, 0x10000 + FD_SLOT * 32
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        in      eax, dx
        test    eax, eax
        jz      2f
        inc     cx
        cmp     cl, FD_MAX
        jb      1b
2:      mov     fs:[E_FD_N], cl
        mov     fs:[E_FD_TOT], cx
        test    cx, cx
        jz      3f
        mov     byte ptr fs:[E_FD_STAT], 2
3:      call    fd_status
        shr     eax, 16
        mov     fs:[E_FD_CUR], al
        popad
9:      ret

# the drive into the equipment word, CMOS 10h / 14h and the BDA, or out of them (DS = 40h, FS = EBDA)
fd_equip:
        push    es
        pushad
        mov     cx, 0x0000                      # CMOS 10h, 14h bit 0
        and     byte ptr ds:[B_EQUIP], 0x3E
        mov     byte ptr ds:[B_FDMEDIA], 0
        cmp     byte ptr fs:[E_FD_STAT], 2
        jne     1f
        mov     cx, 0x0140                      # a 1.44 MB drive A:
        or      byte ptr ds:[B_EQUIP], 0x01
        mov     byte ptr ds:[B_FDMEDIA], 0x17
1:      mov     al, 0x10
        mov     ah, cl
        call    cmos_write
        mov     al, 0x14
        call    cmos_read
        and     al, 0x3E
        or      al, ch
        mov     ah, al
        mov     al, 0x14
        call    cmos_write
        xor     dx, dx                          # 2Eh-2Fh: the sum of 10h-2Dh
        mov     bl, 0x10
2:      mov     al, bl
        call    cmos_read
        movzx   ax, al
        add     dx, ax
        inc     bl
        cmp     bl, 0x2E
        jb      2b
        mov     ah, dh
        mov     al, 0x2E
        call    cmos_write
        mov     ah, dl
        mov     al, 0x2F
        call    cmos_write
        popad
        pop     es
        ret

# the image Setup or the menu chose last (CMOS 4Dh bit 0, 44h-45h) into the drive, if the card has it
fd_load:
        cmp     byte ptr fs:[E_FD_STAT], 2
        jne     9f
        test    byte ptr fs:[E_SETTINGS + 13], 0x01
        jz      9f
        xor     cx, cx
1:      cmp     cl, fs:[E_FD_N]
        jae     9f
        mov     al, cl
        add     al, FD_SLOT
        call    cd_ident
        jc      2f
        cmp     ax, fs:[E_SETTINGS + 4]
        jne     2f
        mov     fs:[E_FD_CUR], cl
        movzx   eax, cl
        shl     eax, 8
        or      al, 0x10
        jmp     fd_cmd
2:      inc     cl
        jmp     1b
9:      ret

# the port: EAX = the command register (bit 0 read, 1 write, 2 clear "changed", 3 take out, 4 insert slot bits 15-8)
fd_cmd: push    dx
        push    eax
        mov     dx, P_CD
        mov     eax, FDR_CMD
        out     dx, eax
        pop     eax
        add     dx, 4
        out     dx, eax
        pop     dx
        ret
# EAX = the status: { busy, error, changed, a disk in, 0, slot (FFh none), 4644h }
fd_status:
        push    dx
        mov     dx, P_CD
        mov     eax, FDR_BLK
        out     dx, eax
        add     dx, 4
        in      eax, dx
        pop     dx
        ret

# a disk the menu changed before the boot becomes the choice (as cd_poll_save: E_FD_CUR, CMOS, a type 4 flash record).
# CF = it changed
fd_poll_save:
        pushad
        push    ds
        push    fs
        EBDA_SEG fs
        push    fs
        pop     ds
        cmp     byte ptr ds:[E_FD_STAT], 2
        jne     8f
        call    fd_status
        shr     eax, 16
        cmp     al, ds:[E_FD_CUR]
        je      8f
        mov     ds:[E_FD_CUR], al
        inc     al                              # (none: 0)
        call    fd_choose
        mov     al, ds:[E_SETTINGS + 2]
        call    settings_store
        call    nv_present
        jc      2f
        call    nv_save_fd
2:      stc
        jmp     9f
8:      clc
9:      pop     fs
        pop     ds
        popad
        ret
# the choice AL (0 no disk, n image n - 1) into the settings block's copy (DS = FS = EBDA)
fd_choose:
        pushad
        mov     word ptr ds:[E_SETTINGS + 4], 0
        mov     byte ptr ds:[E_SETTINGS + 13], 0
        test    al, al
        jz      9f
        add     al, FD_SLOT - 1
        call    cd_ident
        mov     ds:[E_SETTINGS + 4], ax
        mov     byte ptr ds:[E_SETTINGS + 13], 1
9:      popad
        ret

# the POST line: "Floppy: 3 disks, Install 1 inserted" (nothing without a drive)
fd_summary:
        push    fs
        EBDA_SEG fs
        cmp     byte ptr fs:[E_FD_STAT], 2
        jne     9f
        lea     si, msg_fd
        call    puts
        movzx   eax, byte ptr fs:[E_FD_N]
        call    putdec
        cmp     ax, fs:[E_FD_TOT]
        je      1f
        lea     si, msg_cd_of
        call    puts
        movzx   eax, word ptr fs:[E_FD_TOT]
        call    putdec
1:      lea     si, msg_fd_disks
        call    puts
        mov     al, fs:[E_FD_CUR]
        cmp     al, 0xFF
        je      4f
        add     al, FD_SLOT
        call    cd_ident
        mov     cx, 44
        call    cd_fit
        pushf
        mov     si, CD_NAMEB
        test    cx, cx
        jz      3f
2:      mov     al, fs:[si]
        call    putc
        inc     si
        loop    2b
3:      popf
        jnc     31f
        lea     si, msg_cd_dots
        call    puts
31:     lea     si, msg_fd_in
        call    puts
        jmp     5f
4:      lea     si, msg_fd_nodisk
        call    puts
5:      movzx   eax, byte ptr fs:[E_FD_BAD]
        test    eax, eax
        jz      6f
        lea     si, msg_cd_sep
        call    puts
        call    putdec
        lea     si, msg_fd_bad
        call    puts
6:      lea     si, msg_nl
        call    puts
9:      pop     fs
        ret

# ---------------------------------------------------------------- INT 19h: boot from it (returns if it does not)
fd_boot:
        cmp     byte ptr fs:[E_FD_STAT], 2
        jne     9f
        call    fd_status
        lea     bx, msg_fd_nodisk
        test    eax, 0x10000000
        jz      8f
        mov     di, 4                           # attempts ("changed" is the first one's answer)
1:      xor     ax, ax
        mov     es, ax
        mov     ax, 0x0201
        mov     cx, 0x0001
        xor     dx, dx
        mov     bx, 0x7C00
        int     0x13
        jnc     2f
        xor     ax, ax
        xor     dx, dx
        int     0x13
        dec     di
        jnz     1b
        lea     bx, msg_fd_read
        jmp     8f
2:      cmp     word ptr es:[0x7DFE], 0xAA55
        je      3f
        mov     al, es:[0x7C00]                 # (the oldest boot disks have no signature: a jump or CLI then)
        cmp     al, 0xEB
        je      3f
        cmp     al, 0xE9
        je      3f
        cmp     al, 0xFA
        je      3f
        lea     bx, msg_fd_noboot
        jmp     8f
3:      lea     si, msg_fd_boot
        call    puts
        call    logo_defer
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        xor     dx, dx
        ljmp    0x0000, 0x7C00
8:      lea     si, msg_fd_not
        call    puts
        mov     si, bx
        call    puts
        lea     si, msg_nl
        call    puts
9:      ret

# ---------------------------------------------------------------- INT 13h, drive 00h (from disk.S: DS = 40h, FS = EBDA)
# locals below the frame (INT_LEAVE wants SP = BP - 2: fd_ret puts it back)
        .set FL_SLOT, -4                # its slot in the table (word)
        .set FL_FLG,  -8                # the slot's dword 16, 17 (blocks), 18 (geometry)
        .set FL_SIZE, -12
        .set FL_GEO,  -16
        .set FL_BLK,  -20               # the image block, blocks to go, blocks done (words)
        .set FL_CNT,  -22
        .set FL_DONE, -24
        .set FL_OP,   -26               # 0 read, 1 write, 2 verify (word)
fd_int13:
        lea     sp, [bp - 26]
        lea     si, fd_table
1:      cmp     byte ptr cs:[si], ah
        je      2f
        cmp     byte ptr cs:[si], 0xFF
        je      fd_bad
        add     si, 3
        jmp     1b
2:      jmp     word ptr cs:[si + 1]

fd_bad: mov     ah, 0x01
        jmp     fd_ret
fd_ok:  xor     ah, ah
fd_ret: mov     ds:[B_FDSTAT], ah
fd_ret1:
        lea     sp, [bp - 2]
        mov     [bp + F_AH], ah
        and     word ptr [bp + F_FL], 0xFFFE
        test    ah, ah
        jz      1f
        or      word ptr [bp + F_FL], 1
1:      INT_LEAVE

fd_last:                                # 01h: the last status
        mov     ah, ds:[B_FDSTAT]
        jmp     fd_ret1

# the disk in the drive: FL_SLOT, FL_FLG, FL_SIZE, FL_GEO. CF + AH = 80h: none
fd_disk:
        push    dx
        call    fd_status
        test    eax, 0x10000000
        jz      8f
        shr     eax, 16
        movzx   eax, al
        shl     eax, 5
        add     eax, 0x10000 + FD_SLOT * 32 + 16
        mov     [bp + FL_SLOT], ax              # (its dword 16's pointer, low word)
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        in      eax, dx
        mov     [bp + FL_FLG], eax
        in      eax, dx
        mov     [bp + FL_SIZE], eax
        in      eax, dx
        mov     [bp + FL_GEO], eax
        pop     dx
        clc
        ret
8:      mov     ah, 0x80
        pop     dx
        stc
        ret
# ... for a transfer: "changed" (06h) once after another disk went in. CF + AH
fd_ready:
        call    fd_disk
        jc      9f
        call    fd_status
        test    eax, 0x20000000
        jz      9f                              # (CF = 0)
        mov     eax, 4
        call    fd_cmd
        mov     ah, 0x06
        stc
9:      ret

# image block EAX: command CL (1 read into / 2 write from the buffer), waited for. CF + AH. Keeps the other registers
fd_block:
        push    ebx
        push    ecx
        push    edx
        push    esi
        mov     ebx, eax
        movzx   esi, byte ptr [bp + FL_FLG]     # its extent: the last one starting at or before it
        and     si, 0x0F
        jz      7f
1:      dec     si
        movzx   eax, word ptr [bp + FL_SLOT]
        mov     dx, si
        shr     dx, 1
        add     ax, dx
        add     eax, 0x10000 + 3
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        in      eax, dx
        test    si, 1
        jz      2f
        shr     eax, 16
2:      movzx   eax, ax
        cmp     eax, ebx
        jbe     3f
        test    si, si
        jnz     1b
7:      mov     ah, 0x04
        jmp     8f
3:      sub     ebx, eax                        # EBX = the block in the extent
        movzx   eax, word ptr [bp + FL_SLOT]
        add     ax, si
        add     eax, 0x10000 + 7
        sub     dx, 4
        out     dx, eax
        add     dx, 4
        in      eax, dx
        add     ebx, eax
        sub     dx, 4
        mov     eax, FDR_BLK
        out     dx, eax
        add     dx, 4
        mov     eax, ebx
        out     dx, eax
        movzx   eax, cl
        out     dx, eax                         # (the pointer has moved on to the command)
        sub     dx, 4
        mov     eax, FDR_BLK
        out     dx, eax
        add     dx, 4
        mov     ecx, ds:[B_TICKS]
        mov     ebx, 0x4000000
4:      in      eax, dx
        test    eax, 0x80000000
        jz      5f
        mov     esi, ds:[B_TICKS]
        sub     esi, ecx
        cmp     esi, 91                         # 5 s
        ja      6f
        dec     ebx
        jnz     4b
6:      mov     ah, 0x80
        jmp     8f
5:      test    eax, 0x40000000
        mov     ah, 0x10                        # (a block the card cannot read / write)
        jz      9f                              # (CF = 0)
8:      stc
9:      pop     esi
        pop     edx
        pop     ecx
        pop     ebx
        ret

fd_read:
        mov     word ptr [bp + FL_OP], 0
        jmp     1f
fd_write:
        mov     word ptr [bp + FL_OP], 1
        jmp     1f
fd_verify:
        mov     word ptr [bp + FL_OP], 2
1:      mov     word ptr [bp + FL_DONE], 0
        call    fd_ready
        jc      fd_rwerr
        cmp     word ptr [bp + FL_OP], 1
        jne     2f
        mov     ah, 0x03                        # write protected
        test    dword ptr [bp + FL_FLG], 0x04000000
        jnz     fd_rwerr
2:      movzx   eax, byte ptr [bp + F_CH]       # cylinder, head, sector -> the image's block
        mov     cl, [bp + F_CL]
        movzx   bx, cl
        and     bl, 0xC0
        shl     bx, 2
        or      ax, bx
        cmp     ax, [bp + FL_GEO]
        jae     fd_range
        movzx   ebx, byte ptr [bp + F_DH]
        movzx   edx, byte ptr [bp + FL_GEO + 2]
        cmp     bx, dx
        jae     fd_range
        imul    eax, edx
        add     eax, ebx
        movzx   edx, byte ptr [bp + FL_GEO + 3]
        imul    eax, edx
        movzx   ebx, cl
        and     bl, 0x3F
        jz      fd_range
        cmp     bx, dx
        ja      fd_range
        lea     eax, [eax + ebx - 1]
        mov     [bp + FL_BLK], eax
        movzx   ecx, byte ptr [bp + F_AL]
        test    cx, cx
        jz      fd_bad0
        mov     [bp + FL_CNT], cx
        add     eax, ecx
        cmp     eax, [bp + FL_SIZE]
        ja      fd_range
        cmp     word ptr [bp + FL_OP], 2
        je      fd_ok                           # (verify: AL as it was)
        movzx   edi, word ptr [bp + F_BX]       # ES:BX, in one segment
        shl     ecx, 9
        add     ecx, edi
        mov     ah, 0x09
        cmp     ecx, 0x10000
        ja      fd_rwerr
        mov     es, [bp + F_ES]
        cld
3:      cmp     word ptr [bp + FL_OP], 0
        jne     5f
        mov     eax, [bp + FL_BLK]
        mov     cl, 1
        call    fd_block
        jc      fd_rwerr
        mov     dx, P_CD
        mov     eax, FDR_BUF
        out     dx, eax
        add     dx, 4
        mov     cx, 128
        rep insd
        jmp     6f
5:      mov     dx, P_CD
        mov     eax, FDR_BUF
        out     dx, eax
        add     dx, 4
        mov     cx, 128
        mov     si, di
        rep outsd dx, dword ptr es:[si]
        mov     di, si
        mov     eax, [bp + FL_BLK]
        mov     cl, 2
        call    fd_block
        jc      fd_rwerr
6:      inc     dword ptr [bp + FL_BLK]
        inc     word ptr [bp + FL_DONE]
        dec     word ptr [bp + FL_CNT]
        jnz     3b
        jmp     fd_ok
fd_bad0:
        mov     ah, 0x01
        jmp     fd_rwerr
fd_range:
        mov     ah, 0x04                        # sector not found
fd_rwerr:                                       # AH = the error; AL = the sectors done
        mov     al, [bp + FL_DONE]
        mov     [bp + F_AL], al
        jmp     fd_ret

# 05h format a track: the disk's own format only (its sectors filled with the INT 1Eh table's byte)
fd_format:
        mov     word ptr [bp + FL_DONE], 0
        call    fd_ready
        jc      fd_ret
        mov     ah, 0x03
        test    dword ptr [bp + FL_FLG], 0x04000000
        jnz     fd_ret
        movzx   eax, byte ptr [bp + F_CH]
        cmp     ax, [bp + FL_GEO]
        jae     fd_fmbad
        movzx   ebx, byte ptr [bp + F_DH]
        movzx   edx, byte ptr [bp + FL_GEO + 2]
        cmp     bx, dx
        jae     fd_fmbad
        imul    eax, edx
        add     eax, ebx
        movzx   edx, byte ptr [bp + FL_GEO + 3]
        cmp     dl, [bp + F_AL]
        jne     fd_fmbad
        imul    eax, edx
        mov     [bp + FL_BLK], eax
        mov     [bp + FL_CNT], dx
        push    ds
        push    0
        pop     ds
        lds     si, ds:[0x1E * 4]
        movzx   eax, byte ptr [si + 8]
        pop     ds
        imul    ebx, eax, 0x01010101
        mov     dx, P_CD
        mov     eax, FDR_BUF
        out     dx, eax
        add     dx, 4
        mov     eax, ebx
        mov     cx, 128
1:      out     dx, eax
        loop    1b
2:      mov     eax, [bp + FL_BLK]
        mov     cl, 2
        call    fd_block
        jc      fd_ret
        inc     dword ptr [bp + FL_BLK]
        dec     word ptr [bp + FL_CNT]
        jnz     2b
        jmp     fd_ok
fd_fmbad:
        mov     ah, 0x0C                        # no such format
        jmp     fd_ret

# 08h the drive: a 1.44 MB one (with a disk in of 18 sectors or more: that disk's cylinders, sectors, heads)
fd_params:
        mov     ebx, (18 << 24) | (2 << 16) | 80
        call    fd_disk
        jc      1f
        mov     eax, [bp + FL_GEO]
        cmp     eax, ebx
        jb      1f
        mov     ebx, eax
1:      mov     al, bl                          # the last cylinder, sectors, the last head
        dec     al
        mov     [bp + F_CH], al
        shr     ebx, 16
        mov     [bp + F_CL], bh
        dec     bl
        mov     [bp + F_DH], bl
        mov     byte ptr [bp + F_DL], 1
        mov     byte ptr [bp + F_AL], 0
        mov     word ptr [bp + F_BX], 0x0004
        cmp     bh, 36
        jne     2f
        mov     byte ptr [bp + F_BL], 6
2:      call    fd_ptab
        jmp     fd_ok
# ES:DI of the frame = the parameter table for BH sectors
fd_ptab:
        lea     ax, floppy_params
        cmp     bh, 36
        jne     1f
        lea     ax, cdb_p288
1:      cmp     bh, 15
        jne     2f
        lea     ax, cdb_p12
2:      cmp     bh, 9
        ja      3f
        lea     ax, fd_p9
3:      mov     [bp + F_DI], ax
        mov     word ptr [bp + F_ES], 0xF000
        ret
# 15h type: a floppy drive with a change line
fd_type:
        mov     byte ptr ds:[B_FDSTAT], 0
        lea     sp, [bp - 2]
        mov     byte ptr [bp + F_AH], 0x02
        and     word ptr [bp + F_FL], 0xFFFE
        INT_LEAVE
# 16h change line: 06h another disk, or none (a transfer takes it back, not this)
fd_change:
        call    fd_status
        and     eax, 0x30000000
        mov     ah, 0x06
        cmp     eax, 0x10000600                 # (AH was just set)
        jne     fd_ret
        jmp     fd_ok
# 18h the format to use: CH = the last cylinder, CL = sectors: the disk's own only
fd_media:
        call    fd_disk
        jc      fd_ret
        mov     ah, 0x0C
        mov     bh, [bp + F_CL]
        cmp     bh, [bp + FL_GEO + 3]
        jne     fd_ret
        mov     al, [bp + F_CH]
        inc     al
        cmp     al, [bp + FL_GEO]
        jne     fd_ret
        call    fd_ptab
        jmp     fd_ok

        .section .rodata
fd_table:
        .byte 0x00
        .word fd_ok
        .byte 0x01
        .word fd_last
        .byte 0x02
        .word fd_read
        .byte 0x03
        .word fd_write
        .byte 0x04
        .word fd_verify
        .byte 0x05
        .word fd_format
        .byte 0x08
        .word fd_params
        .byte 0x15
        .word fd_type
        .byte 0x16
        .word fd_change
        .byte 0x17
        .word fd_ok
        .byte 0x18
        .word fd_media
        .byte 0xFF
fd_sizes:                               # blocks, cylinders, heads, sectors (docs/FLOPPY.md)
        .word 320, 40
        .byte 1, 8
        .word 360, 40
        .byte 1, 9
        .word 640, 40
        .byte 2, 8
        .word 720, 40
        .byte 2, 9
        .word 1440, 80
        .byte 2, 9
        .word 2400, 80
        .byte 2, 15
        .word 2880, 80
        .byte 2, 18
        .word 3360, 80                  # DMF (Microsoft's install disks)
        .byte 2, 21
        .word 3444, 82
        .byte 2, 21
        .word 5760, 80
        .byte 2, 36
        .word 0
fd_p9:  .byte 0xDF, 0x02, 0x25, 0x02, 0x09, 0x2A, 0xFF, 0x50, 0xF6, 0x0F, 0x08
msg_fd:         .asciz "Floppy: "
msg_fd_disks:   .asciz " disks, "
msg_fd_in:      .asciz " inserted"
msg_fd_nodisk:  .asciz "no disk"
msg_fd_bad:     .asciz " cannot be used"
msg_fd_not:     .asciz "Not booting from the floppy: "
msg_fd_read:    .asciz "read error"
msg_fd_noboot:  .asciz "not a bootable disk"
msg_fd_boot:    .asciz "Booting from floppy...\n"
        .text
