# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Hard disk: one IDE (ATA) drive on the primary channel, master (hw/rtl/port/ide_sd.v backed by
# the SD card on the board; QEMU's IDE). PIO, polled; LBA28 when the drive has it (IDENTIFY word 49
# bit 9), CHS otherwise. INT 13h for drive 80h (CHS with LBA-assisted translation above 1024
# cylinders, EDD 41h-48h), INT 76h. No floppy controller: drives 00h-7Fh answer "no drive".

        .set IDE_TIMEOUT, 182           # ticks (10 s)

# wait until BSY = 0: AL = status, CF = timeout. DS = 40h, interrupts on.
ide_wait:
        push    edx
        push    ecx
        mov     edx, ds:[B_TICKS]
        mov     ecx, 0x8000000
1:      push    dx
        mov     dx, P_IDE + 7
        in      al, dx
        pop     dx
        test    al, 0x80
        jz      2f
        push    eax
        mov     eax, ds:[B_TICKS]
        sub     eax, edx
        cmp     eax, IDE_TIMEOUT
        pop     eax
        ja      3f
        dec     ecx
        jnz     1b
3:      pop     ecx
        pop     edx
        stc
        ret
2:      pop     ecx
        pop     edx
        clc
        ret

# wait for BSY = 0 and DRQ = 1: CF + AH = error code (80h timeout, 20h error)
ide_wait_drq:
        call    ide_wait
        mov     ah, 0x80
        jc      9f
        test    al, 0x01                # ERR
        jnz     8f
        test    al, 0x08                # DRQ
        jz      8f
        clc
        ret
8:      mov     ah, 0x20
        stc
9:      ret

# ---------------------------------------------------------------- POST
init_hd:
        push    0x40
        pop     ds
        EBDA_SEG es
        mov     byte ptr es:[E_HD_XHEAD], 0
        mov     byte ptr es:[E_HD_SRC], 0
        mov     dword ptr es:[E_HD_CARD], 0
        mov     dx, P_IDECTL            # interrupts on, no reset
        xor     al, al
        out     dx, al
        mov     dx, P_IDE + 6
        mov     al, 0xA0
        out     dx, al
        call    ide_wait
        jc      9f
        cmp     al, 0xFF                # floating bus: no controller
        je      9f
        call    hd_identify
        jc      9f
        call    hd_size                 # the size from the card (CF: IDENTIFY rewritten - read it again)
        jnc     1f
        call    hd_identify
        jc      9f
1:      movzx   eax, word ptr es:[E_TMP + 1 * 2]        # cylinders, heads, sectors
        test    ax, ax
        jz      9f
        mov     es:[E_HD_PCYL], ax
        mov     ax, es:[E_TMP + 3 * 2]
        test    ax, ax
        jz      9f
        mov     es:[E_HD_PHEAD], ax
        mov     ax, es:[E_TMP + 6 * 2]
        test    ax, ax
        jz      9f
        mov     es:[E_HD_PSPT], ax
        movzx   eax, word ptr es:[E_HD_PCYL]
        movzx   ebx, word ptr es:[E_HD_PHEAD]
        imul    eax, ebx
        movzx   ebx, word ptr es:[E_HD_PSPT]
        imul    eax, ebx
        mov     byte ptr es:[E_HD_FLAGS], 1
        test    byte ptr es:[E_TMP + 49 * 2 + 1], 0x02  # LBA
        jz      1f
        or      byte ptr es:[E_HD_FLAGS], 2
        mov     eax, es:[E_TMP + 60 * 2]
1:      mov     es:[E_HD_TOTAL], eax
        # INITIALIZE DEVICE PARAMETERS with the IDENTIFY geometry (for CHS transfers)
        mov     dx, P_IDE + 2
        mov     al, es:[E_HD_PSPT]
        out     dx, al
        mov     dx, P_IDE + 6
        mov     al, es:[E_HD_PHEAD]
        dec     al
        or      al, 0xA0
        out     dx, al
        mov     dx, P_IDE + 7
        mov     al, 0x91
        out     dx, al
        call    ide_wait
        # BIOS geometry: as IDENTIFY up to 1024 cylinders, else LBA-assisted (63 sectors,
        # 16/32/64/128/255 heads): the usual "LBA-assisted" translation
        mov     ax, es:[E_HD_PCYL]
        mov     bx, es:[E_HD_PHEAD]
        mov     cx, es:[E_HD_PSPT]
        cmp     ax, 1024
        jbe     4f
        or      byte ptr es:[E_HD_FLAGS], 4
        movzx   ebx, byte ptr es:[E_HD_XHEAD]           # the heads an existing partition table was made with,
        test    bl, bl                                  # if they give <= 1024 cylinders (hd_size; else 0)
        jz      21f
        mov     eax, es:[E_HD_TOTAL]
        xor     edx, edx
        imul    ecx, ebx, 63
        div     ecx
        cmp     eax, 1024
        jbe     3f
21:     lea     si, xlat_heads
2:      movzx   ebx, byte ptr cs:[si]
        inc     si
        mov     eax, es:[E_HD_TOTAL]
        xor     edx, edx
        push    ebx
        imul    ebx, ebx, 63
        div     ebx
        pop     ebx
        cmp     eax, 1024
        jbe     3f
        cmp     bl, 255
        jne     2b
        mov     eax, 1024
3:      mov     cx, 63
4:      mov     es:[E_HD_LCYL], ax
        mov     es:[E_HD_LHEAD], bx
        mov     es:[E_HD_LSPT], cx
        # fixed disk parameter table (INT 41h)
        mov     es:[E_FDPT0 + 0], ax
        mov     es:[E_FDPT0 + 2], bl
        mov     word ptr es:[E_FDPT0 + 5], 0xFFFF       # no write precompensation
        mov     al, 0xC0
        cmp     bl, 8
        jbe     5f
        or      al, 0x08
5:      mov     es:[E_FDPT0 + 8], al
        mov     ax, es:[E_HD_LCYL]
        mov     es:[E_FDPT0 + 12], ax                   # landing zone
        mov     es:[E_FDPT0 + 14], cl
        mov     byte ptr ds:[B_HDCOUNT], 1
        ret
9:      mov     byte ptr es:[E_HD_FLAGS], 0
        mov     byte ptr ds:[B_HDCOUNT], 0
        ret

        .section .rodata
xlat_heads: .byte 16, 32, 64, 128, 255
        .text

# IDENTIFY -> E_TMP (DS = 40h, ES = EBDA). CF: no answer
hd_identify:
        mov     dx, P_IDE + 7
        mov     al, 0xEC                # IDENTIFY
        out     dx, al
        call    ide_wait_drq
        jc      9f
        mov     di, E_TMP
        mov     cx, 256
        mov     dx, P_IDE
        rep insw
        call    ide_wait
        clc
9:      ret

# ---------------------------------------------------------------- the disk's size (docs/SYS_BIOS.md "Hard disk size")
# The bitstream gives the disk's geometry (boot_config: IDENTIFY, cylinders, total); with Setup's "Hard disk size:
# Auto" (CMOS 43h bit 0 = 0) the size comes from the card instead, through ide_sd's port (8890h / 8894h,
# docs/IDE_SD.md): the card's size from its CSD, the partition table in sector 0:
#   - partitions: the disk ends at the last one's end, up to a whole cylinder (the rest stays free). CDROMS (an
#     entry of type 0Bh / 0Ch / 1Bh / 1Ch whose boot sector has the volume label CDROMS) counts like the others: it is
#     inside the disk (hidden, 1Ch, so DOS / Windows give it no letter), as Windows 2000 / XP need - they reject a
#     partition table with an entry past the disk's end, and their Setup drops such an entry when it rewrites it;
#   - else (blank card, no partitions): the whole card.
# Never past the card, at most 32 GiB (67,108,864 sectors), always whole cylinders (heads x sectors of IDENTIFY,
# unchanged). The bitstream's size stays when the card's size is unknown (no CSD, an older bitstream: its port
# reads all ones, "locked") or sector 0 cannot be read. A new size rewrites ide_sd's cylinders, total and IDENTIFY
# (words 1, 54, 57-58, 60-61, 100-101, as tools/mkbootcfg.py makes them) and CMOS 1Bh-1Ch, 21h-22h, 39h (+ checksum).
# E_HD_XHEAD: the heads the partition table's end CHS were made with (for init_hd's translation: an existing
# install keeps its geometry, e.g. 255 heads on a card a little under 4 GB where the ladder would give 128).
# DS = 40h, ES = EBDA, E_TMP = IDENTIFY. CF: IDENTIFY was rewritten.
        .set HDS_CAP, 67108864          # 32 GiB
        .set HDS_SEG, 0x07C0            # sector buffers: 07C0:0000 sector 0, 07C0:0200 a partition's boot sector
hd_size:
        test    byte ptr es:[E_TMP + 49 * 2 + 1], 0x02  # (LBA only)
        jz      hds_ret
        pushad
        push    fs
        push    gs
        push    es
        pop     fs                      # (ide_rw: FS = EBDA)
        push    HDS_SEG
        pop     gs
        movzx   ebp, word ptr es:[E_TMP + 3 * 2]
        movzx   eax, word ptr es:[E_TMP + 6 * 2]
        imul    ebp, eax                # EBP = sectors per cylinder
        test    ebp, ebp
        jz      hds_keep
        test    byte ptr es:[E_SETTINGS + 3], 0x01
        jnz     hds_keep                # Setup: "Hard disk size: Bitstream"
        mov     byte ptr es:[E_HD_FLAGS], 3             # (ide_rw: LBA)
        xor     ebx, ebx                # sector 0 (this also waits for the card's init)
        xor     di, di
        call    hds_read
        jc      hds_keep
        mov     dx, P_HDCFG + 4         # the card's size
        in      eax, dx
        mov     ecx, eax
        and     ecx, 0xA0000000         # read, and the port not locked (an older bitstream: all ones)
        cmp     ecx, 0x80000000
        jne     hds_keep
        test    eax, 0x40000000
        jz      1f
        test    eax, 0x07800000         # CSD version 2: CSD bits 73-70 set (version 3, over 2 TB): the cap
        jnz     3f
        shr     eax, 1
        and     eax, 0x3FFFFF           # C_SIZE: (C_SIZE + 1) * 1024 sectors
        cmp     eax, HDS_CAP / 1024 - 1
        jae     3f
        inc     eax
        shl     eax, 10
        jmp     4f
1:      mov     ecx, eax                # CSD version 1: (C_SIZE + 1) << (C_SIZE_MULT + READ_BL_LEN - 7)
        shr     ecx, 27
        and     cl, 0x03                # READ_BL_LEN - 8
        mov     dl, al
        and     dl, 0x07                # C_SIZE_MULT
        add     cl, dl
        inc     cl
        shr     eax, 15
        and     eax, 0xFFF
        inc     eax
        shl     eax, cl
        cmp     eax, HDS_CAP
        jbe     4f
3:      mov     eax, HDS_CAP
4:      mov     es:[E_HD_CARD], eax
        mov     ecx, eax                # the disk's end up to the card's, for the boot sectors below
        mov     al, 5
        call    hds_mgmt
        # the partition table: EDI = the partitions' end, EDX = CDROMS' start (FFFFFFFFh: none)
        xor     edi, edi
        or      edx, -1
        cmp     word ptr gs:[510], 0xAA55
        jne     6f
        mov     si, 446
5:      cmp     byte ptr gs:[si + 4], 0                 # type
        je      55f
        cmp     dword ptr gs:[si + 12], 0               # sectors
        je      55f
        mov     al, gs:[si + 6]                         # end CHS: sector 63, head H -> H + 1 heads
        and     al, 0x3F
        cmp     al, 63
        jne     51f
        mov     al, gs:[si + 5]
        inc     al
        jz      51f
        cmp     al, es:[E_HD_XHEAD]
        jbe     51f
        mov     es:[E_HD_XHEAD], al
51:     mov     ebx, gs:[si + 8]                        # start
        mov     al, gs:[si + 4]                         # FAT32 (0Bh / 0Ch, hidden 1Bh / 1Ch): CDROMS?
        and     al, 0xEF
        cmp     al, 0x0B
        je      52f
        cmp     al, 0x0C
        jne     53f
52:     call    hds_cdroms              # (CDROMS counts like any partition: inside the disk; EDX only for the
        jne     53f                     # POST summary's "(with CDROMS)")
        mov     edx, ebx
53:     add     ebx, gs:[si + 12]                       # end
        jnc     54f
        or      ebx, -1
54:     cmp     ebx, edi
        jbe     55f
        mov     edi, ebx
55:     add     si, 16
        cmp     si, 510
        jb      5b
6:      mov     eax, es:[E_HD_CARD]     # no partitions: the card
        mov     byte ptr es:[E_HD_SRC], 1
        test    edi, edi
        jz      7f
        mov     eax, edi                # partitions (CDROMS too): the last one's end, up to a whole cylinder
        mov     byte ptr es:[E_HD_SRC], 2
        cmp     edx, -1
        je      60f
        mov     byte ptr es:[E_HD_SRC], 3
60:     add     eax, ebp
        jc      61f
        dec     eax
        xor     edx, edx
        div     ebp
        mul     ebp
        jnc     7f
61:     or      eax, -1
7:      cmp     eax, es:[E_HD_CARD]     # never past the card (at most the cap)
        jbe     71f
        mov     eax, es:[E_HD_CARD]
71:     xor     edx, edx                # whole cylinders
        div     ebp
        test    eax, eax
        jz      hds_keep0
        mov     ecx, eax
        imul    ecx, ebp                # ECX = the new total
        cmp     ecx, es:[E_TMP + 60 * 2]
        je      hds_keep                # (the bitstream's size: nothing to rewrite)
        # IDENTIFY: the words of the size, as tools/mkbootcfg.py builds them
        mov     ebx, eax                # EBX = cylinders
        mov     edx, eax
        cmp     edx, 16383
        jbe     8f
        mov     edx, 16383
8:      mov     es:[E_TMP + 1 * 2], dx
        mov     es:[E_TMP + 54 * 2], dx
        mov     es:[E_TMP + 57 * 2], ecx
        mov     es:[E_TMP + 60 * 2], ecx
        mov     es:[E_TMP + 100 * 2], ecx
        mov     al, 5                   # ide_sd: total, cylinders, the 128 IDENTIFY dwords
        call    hds_mgmt
        mov     ecx, ebx
        mov     al, 1
        call    hds_mgmt
        xor     al, al
        mov     si, E_TMP
        mov     cx, 128
81:     push    ecx
        mov     ecx, es:[si]
        call    hds_mgmt
        pop     ecx
        add     si, 4
        loop    81b
        mov     eax, ebx
        call    hds_cmos
        pop     gs
        pop     fs
        popad
        stc
        ret
hds_keep0:
        mov     byte ptr es:[E_HD_SRC], 0
        mov     byte ptr es:[E_HD_XHEAD], 0
hds_keep:                               # the bitstream's size (the disk's end back to IDENTIFY's; CMOS for it,
        mov     ecx, es:[E_TMP + 60 * 2]        # in case an earlier POST since the power-up changed the size)
        mov     al, 5
        call    hds_mgmt
        test    ebp, ebp
        jz      1f
        mov     eax, ecx
        xor     edx, edx
        div     ebp
        call    hds_cmos
1:      pop     gs
        pop     fs
        popad
hds_ret:
        clc
        ret

# ide_sd mgmt register AL := ECX (through the port; ignored once locked or without the port)
hds_mgmt:
        push    eax
        push    dx
        movzx   eax, al
        mov     dx, P_HDCFG
        out     dx, eax
        mov     eax, ecx
        add     dx, 4
        out     dx, eax
        pop     dx
        pop     eax
        ret

# one sector EBX -> HDS_SEG:DI (DS = 40h, FS = EBDA). CF: failed
hds_read:
        pushad
        push    es
        push    HDS_SEG
        pop     es
        mov     cx, 1
        xor     al, al
        call    ide_rw
        pop     es
        popad
        ret

# the partition at EBX (inside the card): its boot sector has the volume label CDROMS (FAT32)? ZF: yes
hds_cdroms:
        test    ebx, ebx
        jz      8f
        cmp     ebx, es:[E_HD_CARD]
        jae     8f
        push    si
        push    di
        push    cx
        mov     di, 0x200
        call    hds_read
        jnc     5f
        test    sp, sp                  # (ZF = 0)
        jmp     7f
5:      cmp     word ptr gs:[0x3FE], 0xAA55
        jne     7f
        call    hds_label_ok
7:      pop     cx
        pop     di
        pop     si
        ret
8:      test    sp, sp                  # (ZF = 0)
        ret

# the FAT32 boot sector at GS:200h, of the partition at EBX, is CDROMS': its BPB's volume label, or else the volume
# label entry in the root directory's first sector (Windows' FAT32 format can leave "NO NAME" in the BPB and put the
# label only there; a rename in Explorer changes only that one) -> GS:400h. ZF: yes. DS = 40h, FS = EBDA. (cd.S too)
hds_label_ok:
        pushad
        mov     si, 0x247
        call    hds_lcmp
        je      9f
        movzx   eax, word ptr gs:[0x200 + 0x0E] # the root directory: reserved + FATs x FAT + (root - 2) x cluster
        add     ebx, eax
        movzx   ecx, byte ptr gs:[0x200 + 0x10]
        mov     eax, gs:[0x200 + 0x24]
        imul    eax, ecx
        add     ebx, eax
        mov     eax, gs:[0x200 + 0x2C]
        sub     eax, 2
        jb      8f
        movzx   ecx, byte ptr gs:[0x200 + 0x0D]
        imul    eax, ecx
        add     ebx, eax
        jc      8f
        mov     di, 0x400
        call    hds_read
        jc      8f
        mov     si, 0x400
1:      mov     al, gs:[si]
        test    al, al                  # (the end)
        jz      8f
        cmp     al, 0xE5                # (deleted)
        je      2f
        mov     al, gs:[si + 11]        # a volume label (not a long name part)
        and     al, 0x1F
        cmp     al, 0x08
        jne     2f
        call    hds_lcmp
        jmp     9f
2:      add     si, 32
        cmp     si, 0x600
        jb      1b
8:      test    sp, sp                  # (ZF = 0)
9:      popad
        ret
# GS:SI = "CDROMS     "? ZF
hds_lcmp:
        push    si
        push    di
        push    ax
        xor     di, di
1:      mov     al, gs:[si]
        cmp     al, cs:[hds_label + di]
        jne     2f
        inc     si
        inc     di
        cmp     di, 11
        jb      1b                      # (ZF from the last compare: equal)
2:      pop     ax
        pop     di
        pop     si
        ret

# CMOS: the disk's cylinders (EAX, at most 65535) at 1Bh-1Ch and 21h-22h, the translation at 39h, the checksum
hds_cmos:
        pushad
        cmp     eax, 0xFFFF
        jbe     1f
        mov     eax, 0xFFFF
1:      mov     bx, ax
        mov     ah, bl
        mov     al, 0x1B
        call    cmos_write
        mov     al, 0x21
        call    cmos_write
        mov     ah, bh
        mov     al, 0x1C
        call    cmos_write
        mov     al, 0x22
        call    cmos_write
        xor     ah, ah                  # 39h: 0 none (<= 1024 cylinders), 1 large (cylinders x heads <= 131072), 2 LBA
        cmp     bx, 1024
        jbe     2f
        inc     ah
        movzx   ecx, bx
        movzx   edx, word ptr es:[E_TMP + 3 * 2]
        imul    ecx, edx
        cmp     ecx, 131072
        jbe     2f
        inc     ah
2:      mov     al, 0x39
        call    cmos_write
        xor     dx, dx                  # 2Eh-2Fh: the sum of 10h-2Dh
        mov     bl, 0x10
3:      mov     al, bl
        call    cmos_read
        movzx   ax, al
        add     dx, ax
        inc     bl
        cmp     bl, 0x2E
        jb      3b
        mov     ah, dh
        mov     al, 0x2E
        call    cmos_write
        mov     ah, dl
        mov     al, 0x2F
        call    cmos_write
        popad
        ret

# after POST: the port read-only until the next reset (the OS cannot change the disk under itself)
hd_lock:
        push    eax
        push    dx
        mov     dx, P_HDCFG
        mov     eax, 0x80
        out     dx, eax
        pop     dx
        pop     eax
        ret

        .section .rodata
hds_label: .ascii "CDROMS     "
        .text

# ---------------------------------------------------------------- transfers
# EBX = LBA, CX = sectors (> 0), ES:DI = buffer, AL = 0 read / 1 write.
# Out: SI = sectors done, AH = 0 or an INT 13h error code (CF). DS = 40h, FS = EBDA.
ide_rw:
        push    bp
        mov     bp, ax                  # BP bit 0: write
        xor     si, si
1:      test    cx, cx
        jz      7f
        mov     ax, di                  # normalize ES:DI so 127 sectors never wrap
        shr     ax, 4
        mov     dx, es
        add     dx, ax
        mov     es, dx
        and     di, 0x0F
        push    cx
        cmp     cx, 127
        jbe     2f
        mov     cx, 127
2:      call    ide_wait
        mov     ah, 0x80
        jc      6f
        call    ide_setup               # EBX, CL -> task file
        mov     dx, P_IDE + 7
        mov     al, 0x20
        test    bp, 1
        jz      3f
        mov     al, 0x30
3:      out     dx, al
        movzx   ax, cl
        push    ax                      # sectors in this command
4:      call    ide_wait_drq
        jc      5f
        push    cx
        mov     cx, 256
        mov     dx, P_IDE
        test    bp, 1
        jnz     41f
        rep insw
        jmp     42f
41:     push    ds
        push    si
        push    es
        pop     ds
        mov     si, di
        rep outsw
        mov     di, si
        pop     si
        pop     ds
42:     pop     cx
        inc     si
        dec     cl
        jnz     4b
        test    bp, 1                   # write: the last sector reaches the disk
        jz      43f
        call    ide_wait
        mov     ah, 0x80
        jc      5f
        test    al, 0x21
        mov     ah, 0x20
        jnz     44f
43:     pop     ax
        pop     cx
        sub     cx, ax
        movzx   eax, ax
        add     ebx, eax
        jmp     1b
44:     stc
5:      pop     cx                      # (sectors of this command)
6:      pop     cx
        pop     bp
        stc
        ret
7:      pop     bp
        xor     ah, ah
        clc
        ret

# EBX = LBA, CL = sector count -> task file registers (LBA28, or CHS from IDENTIFY)
ide_setup:
        push    eax
        push    edx
        mov     dx, P_IDE + 2
        mov     al, cl
        out     dx, al
        test    byte ptr fs:[E_HD_FLAGS], 2
        jz      1f
        mov     eax, ebx
        mov     dx, P_IDE + 3
        out     dx, al
        inc     dx
        shr     eax, 8
        out     dx, al
        inc     dx
        shr     eax, 8
        out     dx, al
        inc     dx
        shr     eax, 8
        and     al, 0x0F
        or      al, 0xE0
        out     dx, al
        jmp     9f
1:      push    ebx
        push    ecx
        mov     eax, ebx                # c = lba / (h * s), h = rem / s, s = rem % s + 1
        movzx   ecx, word ptr fs:[E_HD_PSPT]
        xor     edx, edx
        div     ecx
        inc     dl
        mov     bl, dl                  # sector
        movzx   ecx, word ptr fs:[E_HD_PHEAD]
        xor     edx, edx
        div     ecx                     # EAX = cylinder, DL = head
        mov     bh, dl
        push    ax
        mov     dx, P_IDE + 3
        mov     al, bl
        out     dx, al
        pop     ax
        inc     dx
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        inc     dx
        mov     al, bh
        and     al, 0x0F
        or      al, 0xA0
        out     dx, al
        pop     ecx
        pop     ebx
9:      pop     edx
        pop     eax
        ret

# ---------------------------------------------------------------- INT 13h
int13:
        sti
        cld
        INT_ENTER
int13_x:
        push    0x40
        pop     ds
        EBDA_SEG fs
        .if LOG
        push    ax
        mov     al, 0x13
        call    log_call
        pop     ax
        .endif
        cmp     ah, 0x4B                # El Torito (cdboot.S): any drive
        je      el_4b
        test    byte ptr fs:[E_EL_ACT], 2       # booted from the CD: its drive, and the real disk as 81h under
        jz      1f                              # hard disk emulation
        cmp     dl, fs:[E_EL_DRV]
        je      el_handler
        cmp     byte ptr fs:[E_EL_MEDIA], 4
        jne     1f
        cmp     dl, 0x81
        jne     1f
        mov     dl, 0x80
1:      cmp     dl, 0x80
        jb      fd_handler
        jne     hd_nodrive
        test    byte ptr fs:[E_HD_FLAGS], 1
        jz      hd_nodrive
        mov     al, ah
        cmp     al, 0x48
        ja      hd_bad
        movzx   si, al
        shl     si, 1
        jmp     word ptr cs:[hd_table + si]

hd_ok:  xor     ah, ah
hd_ret:
        .if LOG
        push    ax
        mov     al, '='
        call    putc
        mov     al, ah
        call    puthex8
        mov     al, 10
        call    putc
        pop     ax
        .endif
        test    ah, ah                  # an error: on the debug console - "!13 <function> <error> <DL> <CX> <DX>"
        jz      2f                      # (DOS shows it as a critical error; in a graphics mode that is invisible)
        push    ax
        push    ax
        mov     al, '!'
        call    dputc
        mov     al, byte ptr [bp + F_AH]
        call    dhex8
        pop     ax
        mov     al, ah
        call    dhex8
        mov     al, byte ptr [bp + F_DX]
        call    dhex8
        mov     ax, [bp + F_CX]
        call    dhex16
        mov     ax, [bp + F_DX]
        call    dhex16
        mov     al, 10
        call    dputc
        pop     ax
2:      mov     ds:[B_HDSTAT], ah
        mov     [bp + F_AH], ah
        and     word ptr [bp + F_FL], 0xFFFE
        test    ah, ah
        jz      1f
        or      word ptr [bp + F_FL], 1
1:      INT_LEAVE
hd_bad: mov     ah, 0x01
        jmp     hd_ret
hd_nodrive:
        cmp     ah, 0x15                # type: no such drive
        jne     1f
        xor     ah, ah
        jmp     hd_ret
1:      mov     ah, 0x01
        jmp     hd_ret

hd_status:                              # 01h: AL = last status
        mov     al, ds:[B_HDSTAT]
        mov     [bp + F_AL], al
        jmp     hd_ok

# CH/CL/DH (BIOS geometry) -> EBX = LBA, CF = out of range
chs_to_lba:
        movzx   eax, ch
        movzx   ebx, cl
        and     bl, 0xC0
        shl     bx, 2
        or      ax, bx                  # cylinder
        cmp     ax, fs:[E_HD_LCYL]
        jae     9f
        movzx   ebx, dh
        cmp     bx, fs:[E_HD_LHEAD]
        jae     9f
        movzx   edx, word ptr fs:[E_HD_LHEAD]
        imul    eax, edx
        add     eax, ebx
        movzx   edx, word ptr fs:[E_HD_LSPT]
        imul    eax, edx
        movzx   ebx, cl
        and     bl, 0x3F
        jz      9f
        cmp     bx, fs:[E_HD_LSPT]
        ja      9f
        dec     ebx
        add     ebx, eax
        clc
        ret
9:      stc
        ret

# 02h read / 03h write / 04h verify: AL sectors, CH/CL/DH, ES:BX
hd_read:
        xor     al, al
        jmp     hd_rw
hd_write:
        mov     al, 1
hd_rw:  push    ax
        mov     cx, [bp + F_CX]
        mov     dh, [bp + F_DH]
        call    chs_to_lba
        pop     ax
        jc      hd_range
        movzx   cx, byte ptr [bp + F_AL]
        test    cx, cx
        jz      hd_bad
        mov     es, [bp + F_ES]
        mov     di, [bp + F_BX]
        call    hd_check_end
        jc      hd_range
        call    ide_rw
        mov     dx, si
        mov     [bp + F_AL], dl
        jc      hd_ret
        jmp     hd_ok
hd_verify:
        mov     cx, [bp + F_CX]
        mov     dh, [bp + F_DH]
        call    chs_to_lba
        jc      hd_range
        movzx   cx, byte ptr [bp + F_AL]
        call    hd_check_end
        jc      hd_range
        jmp     hd_ok
hd_range:
        mov     byte ptr [bp + F_AL], 0
        mov     ah, 0x04                # sector not found
        jmp     hd_ret

# EBX + CX <= total sectors? (CF: no)
hd_check_end:
        push    eax
        movzx   eax, cx
        add     eax, ebx
        cmp     eax, fs:[E_HD_TOTAL]
        pop     eax
        ja      1f
        clc
        ret
1:      stc
        ret

hd_params:                              # 08h
        mov     ax, fs:[E_HD_LCYL]
        cmp     ax, 1024
        jbe     1f
        mov     ax, 1024
1:      dec     ax                      # last cylinder
        mov     [bp + F_CH], al
        shl     ah, 6
        mov     cl, fs:[E_HD_LSPT]
        or      cl, ah
        mov     [bp + F_CL], cl
        mov     al, fs:[E_HD_LHEAD]
        dec     al
        mov     [bp + F_DH], al
        mov     al, ds:[B_HDCOUNT]
        mov     [bp + F_DL], al
        mov     byte ptr [bp + F_AL], 0
        jmp     hd_ok

hd_type:                                # 15h: AH = 3, CX:DX = sectors
        movzx   eax, word ptr fs:[E_HD_LCYL]
        movzx   ebx, word ptr fs:[E_HD_LHEAD]
        imul    eax, ebx
        movzx   ebx, word ptr fs:[E_HD_LSPT]
        imul    eax, ebx
        mov     [bp + F_DX], ax
        shr     eax, 16
        mov     [bp + F_CX], ax
        mov     ah, 0x03
        mov     byte ptr ds:[B_HDSTAT], 0
        mov     [bp + F_AH], ah
        and     word ptr [bp + F_FL], 0xFFFE
        INT_LEAVE

hd_ext_check:                           # 41h: BX = 55AAh -> AA55h, EDD 1.1, packet access
        cmp     bx, 0x55AA
        jne     hd_bad
        mov     word ptr [bp + F_BX], 0xAA55
        mov     word ptr [bp + F_CX], 0x0001
        mov     ah, 0x21
        mov     byte ptr ds:[B_HDSTAT], 0
        mov     [bp + F_AH], ah
        and     word ptr [bp + F_FL], 0xFFFE
        INT_LEAVE

# 42h / 43h / 44h / 47h: DS:SI = packet { 10h, 0, count, offset, segment, LBA qword }
hd_ext_read:
        xor     al, al
        jmp     hd_ext
hd_ext_write:
        mov     al, 1
        jmp     hd_ext
hd_ext_verify:
        mov     al, 2
hd_ext:
        mov     es, [bp + F_DS]
        mov     si, [bp + F_SI]
        mov     ebx, es:[si + 8]
        cmp     dword ptr es:[si + 12], 0
        jne     hd_range
        mov     cx, es:[si + 2]
        call    hd_check_end
        jc      1f
        cmp     al, 2
        je      hd_ok
        push    si
        mov     di, es:[si + 4]
        mov     dx, es:[si + 6]
        mov     es, dx
        call    ide_rw
        mov     dx, si
        pop     si
        mov     es, [bp + F_DS]
        mov     es:[si + 2], dx
        jc      hd_ret
        jmp     hd_ok
1:      mov     word ptr es:[si + 2], 0
        jmp     hd_range

hd_ext_params:                          # 48h: DS:SI = result buffer
        mov     es, [bp + F_DS]
        mov     di, [bp + F_SI]
        mov     ax, es:[di]
        cmp     ax, 0x1A
        jb      hd_bad
        mov     word ptr es:[di + 2], 0x0002            # CHS information valid
        movzx   eax, word ptr fs:[E_HD_PCYL]
        mov     es:[di + 4], eax
        movzx   eax, word ptr fs:[E_HD_PHEAD]
        mov     es:[di + 8], eax
        movzx   eax, word ptr fs:[E_HD_PSPT]
        mov     es:[di + 12], eax
        mov     eax, fs:[E_HD_TOTAL]
        mov     es:[di + 16], eax
        mov     dword ptr es:[di + 20], 0
        mov     word ptr es:[di + 24], 512
hd_xp_end:
        mov     cx, 0x1A
        cmp     word ptr es:[di], 0x1E
        jb      1f
        mov     dword ptr es:[di + 26], 0xFFFFFFFF      # no device parameter table extension
        mov     cx, 0x1E
1:      mov     es:[di], cx
        jmp     hd_ok

        .section .rodata
        .p2align 1
hd_table:
        .word   hd_ok, hd_status, hd_read, hd_write, hd_verify, hd_ok, hd_bad, hd_bad      # 00-07
        .word   hd_params, hd_ok, hd_bad, hd_bad, hd_ok, hd_ok, hd_bad, hd_bad             # 08-0F
        .word   hd_ok, hd_ok, hd_bad, hd_bad, hd_ok, hd_type, hd_bad, hd_bad               # 10-17
        .word   hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad
        .word   hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad
        .word   hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad
        .word   hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad
        .word   hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad, hd_bad
        .word   hd_bad                                    # 18-40
        .word   hd_ext_check, hd_ext_read, hd_ext_write, hd_ext_verify, hd_bad, hd_bad    # 41-46
        .word   hd_ok, hd_ext_params                                                        # 47-48
        .text

# ---------------------------------------------------------------- floppy: drive A: (floppy.S), or no drives
fd_handler:
        cmp     byte ptr fs:[E_FD_STAT], 2
        jne     0f
        test    dl, dl
        jz      fd_int13
0:
        cmp     ah, 0x00                # reset: fine
        je      1f
        cmp     ah, 0x15                # type: no drive
        je      1f
        cmp     ah, 0x08                # parameters: no drives
        jne     2f
        xor     ax, ax
        mov     [bp + F_BX], ax
        mov     [bp + F_CX], ax
        mov     [bp + F_DX], ax
        mov     [bp + F_DI], ax
        cmp     byte ptr fs:[E_FD_STAT], 2      # (drive 01h: DL = how many there are)
        jne     1f
        mov     byte ptr [bp + F_DL], 1
1:      mov     byte ptr [bp + F_AH], 0
        and     word ptr [bp + F_FL], 0xFFFE
        jmp     3f
2:      mov     byte ptr [bp + F_AH], 0x80      # not ready
        or      word ptr [bp + F_FL], 1
3:      INT_LEAVE

# INT 40h: the floppy part of INT 13h (DOS chains to it)
int40:
        sti
        cld
        INT_ENTER
        jmp     int13_x                 # (the CD's floppy emulation answers here too)

# ---------------------------------------------------------------- INT 76h (IRQ 14)
int76:
        push    ax
        push    ds
        push    0x40
        pop     ds
        mov     byte ptr ds:[B_HDINT], 0xFF
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        pop     ds
        pop     ax
        iret
