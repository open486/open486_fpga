# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# CD-ROM drive (docs/SYS_BIOS.md "CD-ROM drive"; the drive: hw/rtl/port/ide_sd.v, docs/IDE_SD.md): at POST the BIOS
# finds the FAT32 partition labelled CDROMS on the card, lists the *.ISO files in its root directory (long names, sorted
# by name, case ignored; up to the drive's CD_DISCS), turns each one's cluster chain into extents (runs of consecutive
# clusters) and gives the drive the extents and the disc table through its port (8898h / 889Ch), then loads the disc
# Setup chose (CMOS 46h-4Ch: its name's CRC-16 and its size; else none). Setup's "CD-ROM" row (Off / No disc / a
# disc) and CMOS 43h bit 1 (the drive off). The port is locked before INT 19h (cd_lock).
# The disc menu (Ctrl+Alt+Scroll Lock, hw/rtl/port/cd_menu.v) can change the disc at any time: before the boot the BIOS
# takes such a change as a choice (cd_poll_save: E_CD_CUR, CMOS 46h-4Ch, a type 3 flash record), after it flash_nv.v
# writes the menu's records itself (armed by nv_arm).
#
# The FAT is read in chunks of 64 sectors, always the chunk of the smallest cluster any image still waits for, and
# every image whose next cluster is in it follows its chain as far as the chunk goes: images stored in order cost one
# pass over the FAT for all of them; a chain that jumps back makes its chunk be read again.
# Names: up to 64 characters are kept (the drive's table: 16 dwords); a longer one is cut at 64 and flagged (the table's
# flags bit 1; the menus show "..."). The disc's identity for the choice stays the CRC-16 of the name's first 32 bytes
# and its size (as BIOS builds that kept 32 characters had it).
# A .cue disc (docs/CDROM_AUDIO.md section 6, cdcue.S): its cue sheet is read and parsed, its .bin files are laid end
# to end in its image space (each from a whole 512-byte image block), every file walked as an .iso is; its tracks go
# into the drive's track pool (region 3) and the table's dwords 19-21. A drive without tracks (status bit 26: no
# CD_AUDIO) lists .cue discs grey. Every disc is a list of files to walk (an .iso: one), so the FAT walk is the same.
# Memory at POST: 1000:0 a directory cluster (up to 64 KB), 2000:0 the discs (128 bytes each, sorted), 2000:4000 a
# long name, 2000:4200 the name being added (64 bytes + its cut flag + its kind), 2000:4300 counters, 3000:0 a FAT
# chunk (32 KB), 4000:0 a cue sheet (16 KB), 4000:4000 the *.BIN files (128 bytes each, up to 320), 4000:E000 a cue
# sheet's tracks as parsed (32 bytes each), 5000:0 the files to walk (32 bytes each), 6000:0 the tracks (16 bytes each: the pool's
# dwords), 7000:0 each extent's file (word), 8000:0 the extents as found (8 bytes each: { image block | disc << 24,
# card block }, up to 8192).

        .set CD_DSEG,  0x1000
        .set CD_LSEG,  0x2000
        .set CD_LFN,   0x4000
        .set CD_NEW,   0x4200
        .set CD_NAMEL, 64               # characters kept
        .set CD_VARS,  0x4300           # (CD_LSEG) counters
        .set CD_FSEG,  0x3000
        .set CD_CSEG,  0x4000
        .set CD_CUEMAX, 16384
        .set CD_BSEG,  0x4400
        .set CD_BMAX,  320
        .set CD_WSEG,  0x5000
        .set CD_WMAX,  2047
        .set CD_KSEG,  0x6000
        .set CD_KMAX,  2048
        .set CD_TISEG, 0x7000
        .set CD_TSEG,  0x8000
        .set CD_TMAX,  8192
        # a disc in the list (CD_LSEG)
        .set L_CLUS,   64               # first cluster (0-63: the name)
        .set L_SIZE,   68               # bytes
        .set L_KIND,   72               # 0 .iso, 1 .cue; a floppy image (floppy.S; entries 90h-AFh): 2, read-only 3
        .set L_FL,     73               # bit 0 too fragmented, bit 1 unreadable chain, bit 2 bad cue sheet, bit 3 a .cue
                                        # and the drive has no tracks (a floppy image: bit 2 not a floppy disk's size)
        .set L_CUT,    74               # 1: the name was cut at 64 characters
        .set L_W0,     76               # its files: the first (word), how many (word)
        .set L_WN,     78
        .set L_K0,     80               # its tracks (CD_KSEG): the first (word), how many (word)
        .set L_KN,     82
        .set L_X0,     84               # the drive's extents: the first (word), how many (word)
        .set L_CNT,    86
        .set L_P0,     88               # the drive's track pool: the first entry (word)
        .set L_LINE,   90               # a bad cue sheet: its line (word; 0: no line)
        .set L_SEC,    92               # the table's size: 2048-byte sectors (a .cue: the last data track's end)
        .set L_IMG,    96               # image blocks
        .set L_LOUT,   100              # the lead-out LBA
        .set L_SHIFT,  7                # 128 bytes per disc
        # a file to walk (CD_WSEG)
        .set W_CUR,    0                # the cluster whose FAT entry comes next
        .set W_LEFT,   4                # clusters still to come
        .set W_RUNC,   8                # the run being built: first cluster
        .set W_RUNK,   12               # ... its cluster index in the file
        .set W_RUNN,   16               # ... clusters
        .set W_BASE,   20               # the file's first image block
        .set W_CNT,    24               # extents (word)
        .set W_SLOT,   26               # the drive's extent its next one goes to (word)
        .set W_DISC,   28
        .set W_FL,     29               # bit 0 too fragmented, bit 1 unreadable chain, bit 7 walked
        .set W_BIN,    30               # its *.BIN entry (word; FFFFh: an .iso)
        .set W_SHIFT,  5
        # counters (CD_LSEG:CD_VARS)
        .set V_BN,     0                # *.BIN files (word)
        .set V_KN,     2                # tracks (word)
        .set V_CN,     4                # the cue sheet's length (word)
        .set V_LN,     6                # its line (word)
        .set V_TN,     8                # its tracks (word)
        .set V_FB,     10               # its current FILE's *.BIN entry (word; FFFFh none)
        .set V_IB,     12               # the disc's image blocks so far
        .set V_K,      16               # a track's four dwords
        .set V_KS,     32               # a keyword / token: its start, end (words)
        .set V_KE,     34
        .set V_NX,     36               # the next line's start (word)
        .set V_WI,     38               # the file cd_wadd added (word)
        .set V_FL,     40               # positions: the file's first LBA
        .set V_EX,     44               # ... the PREGAP / POSTGAP sectors so far
        .set V_DS,     48               # ... the last data track's end (0: none)
        .set V_LO,     52               # ... the lead-out
        .set V_PS,     56               # ... the file's sectors
        .set V_ST,     60               # ... the track's start
        .set V_PW,     64               # ... the file (word)
        .set CD_NAMEB, E_TMP + 0x1A0    # a name read from the drive's table (64 bytes + 0, then its cut flag)

# ---------------------------------------------------------------- POST
cd_init:
        pushad
        push    ds
        push    es
        push    fs
        push    gs
        push    0x40
        pop     ds
        EBDA_SEG fs
        mov     byte ptr fs:[E_CD_STAT], 0
        mov     byte ptr fs:[E_CD_N], 0
        mov     byte ptr fs:[E_CD_CUR], 0xFF
        mov     byte ptr fs:[E_CD_FL], 0
        mov     byte ptr fs:[E_CD_BAD], 0
        mov     byte ptr fs:[E_CD_CUE], 0
        mov     word ptr fs:[E_CD_TOT], 0
        mov     dx, P_CD                # the drive: { locked, ..., CD_DISCS } (no drive: all ones)
        in      eax, dx
        cmp     al, 32
        je      1f
        cmp     al, 64
        je      1f
        cmp     al, 128
        jne     9f
1:      test    eax, 0x80000000
        jnz     cd_relock
        call    fd_init0                # (the floppy drive: floppy.S)
        test    eax, 0x04000000         # tracks (CD_AUDIO)
        jz      11f
        or      byte ptr fs:[E_CD_FL], 2
11:
        mov     fs:[E_CD_MAX], al
        movzx   ax, al
        shl     ax, 5                   # 32 extents per disc slot
        mov     fs:[E_CD_XN], ax
        mov     byte ptr fs:[E_CD_STAT], 1
        mov     eax, 4                  # off, no disc
        test    byte ptr fs:[E_SETTINGS + 3], 0x02
        jnz     8f
        mov     eax, 5                  # on, no disc
        call    cd_ctl
        mov     byte ptr fs:[E_CD_STAT], 2
        cmp     byte ptr ds:[B_HDCOUNT], 0      # (no card)
        je      2f
        call    cd_scan
2:      call    cd_put                  # extents and disc table into the drive
        call    cd_load
        call    fd_load
        jmp     9f
8:      call    cd_ctl
        cmp     byte ptr fs:[E_FD_STAT], 0      # the CD-ROM drive off: the partition is read for the floppy images
        je      9f
        cmp     byte ptr ds:[B_HDCOUNT], 0
        je      9f
        call    cd_scan
        call    cd_put
        call    fd_load
cd_init_x:                              # (cd_relock leaves here too)
9:      call    fd_equip
        pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        ret

# the name at FS:CD_NAMEB (cd_ident) in CX columns (at least 4): CX = its characters to show, CF = "..." after them (it is
# longer than CX, or was cut at 64 characters)
cd_fit: push    si
        xor     si, si
1:      cmp     byte ptr fs:[CD_NAMEB + si], 0
        je      2f
        inc     si
        cmp     si, CD_NAMEL
        jb      1b
2:      cmp     si, cx
        ja      3f
        cmp     byte ptr fs:[CD_NAMEB + CD_NAMEL + 1], 0
        jne     3f
        mov     cx, si
        pop     si
        clc
        ret
3:      sub     cx, 3
        cmp     si, cx
        jae     4f
        mov     cx, si
4:      pop     si
        stc
        ret
# CX -= the decimal digits of EAX
cd_digits:
        push    eax
        push    ebx
        push    edx
        mov     ebx, 10
1:      xor     edx, edx
        div     ebx
        dec     cx
        test    eax, eax
        jnz     1b
        pop     edx
        pop     ebx
        pop     eax
        ret

# the drive locked by an earlier POST (a restart that did not reset it): as it is, its discs counted from the table
cd_relock:
        call    fd_relock
        mov     fs:[E_CD_MAX], al
        mov     byte ptr fs:[E_CD_STAT], 1
        test    eax, 0x40000000
        jz      cd_init_x
        mov     byte ptr fs:[E_CD_STAT], 3
        test    eax, 0x20000000
        jz      1f
        shr     eax, 16
        mov     fs:[E_CD_CUR], al
1:      xor     cx, cx
2:      movzx   eax, cl                 # the slots with a name
        shl     eax, 5
        or      eax, 0x10000
        out     dx, eax
        add     dx, 4
        in      eax, dx
        sub     dx, 4
        test    eax, eax
        jz      cd_init_x
        inc     byte ptr fs:[E_CD_N]
        inc     word ptr fs:[E_CD_TOT]
        inc     cl
        cmp     cl, fs:[E_CD_MAX]
        jb      2b
        jmp     cd_init_x

# the drive's control register := EAX (bit 0 on, bit 1 load disc bits 15-8, bit 2 no disc)
cd_ctl: push    dx
        push    eax
        mov     dx, P_CD
        mov     eax, 0x20000
        out     dx, eax
        pop     eax
        add     dx, 4
        out     dx, eax
        pop     dx
        ret

# CDROMS: the partition, its directory, the FAT walk. The disk's end is moved out to the card's for the reads
# (to LBA28's end if the card's size is unknown) and back after. DS = 40h, FS = EBDA.
cd_scan:
        mov     al, fs:[E_HD_FLAGS]
        push    ax
        or      byte ptr fs:[E_HD_FLAGS], 2     # (ide_rw: LBA)
        mov     ecx, fs:[E_HD_CARD]
        test    ecx, ecx
        jnz     1f
        mov     ecx, 0x0FFFFFFF
1:      mov     al, 5
        call    hds_mgmt
        push    CD_LSEG
        pop     gs
        call    cd_find
        jc      2f
        cmp     byte ptr fs:[E_CD_STAT], 2      # (1: off, floppy images only)
        jne     11f
        mov     byte ptr fs:[E_CD_STAT], 3
11:     call    cd_dir
        call    cd_prep
        call    fd_prep
        call    cd_walk
2:      mov     ecx, fs:[E_HD_TOTAL]
        mov     al, 5
        call    hds_mgmt
        pop     ax
        mov     fs:[E_HD_FLAGS], al
        ret

# sectors EBX.. (CX of them) -> ES:DI, below LBA28's end. CF: failed
cd_rd:  pushad
        push    es                      # (ide_rw moves ES:DI on)
        movzx   eax, cx
        add     eax, ebx
        jc      8f
        cmp     eax, 0x10000000
        ja      8f
        xor     al, al
        call    ide_rw
        pop     es
        popad
        ret
8:      pop     es
        popad
        stc
        ret

# the MBR's FAT32 entry (0Bh / 0Ch) whose boot sector says CDROMS, with a usable BPB. CF: none
cd_find:
        push    gs
        push    HDS_SEG
        pop     gs
        push    es
        push    HDS_SEG
        pop     es
        xor     ebx, ebx
        xor     di, di
        mov     cx, 1
        call    cd_rd
        jc      9f
        cmp     word ptr gs:[510], 0xAA55
        jne     9f
        mov     si, 446
1:      mov     al, gs:[si + 4]                 # FAT32: 0Bh / 0Ch, or hidden 1Bh / 1Ch (Windows / DOS then skip it)
        and     al, 0xEF
        cmp     al, 0x0B
        je      2f
        cmp     al, 0x0C
        jne     5f
2:      mov     ebx, gs:[si + 8]
        test    ebx, ebx
        jz      5f
        mov     di, 0x200
        mov     cx, 1
        call    cd_rd
        jc      5f
        cmp     word ptr gs:[0x3FE], 0xAA55
        jne     5f
        call    hds_label_ok            # the volume label: the BPB's or the root directory's
        jne     5f
        call    cd_bpb
        jnc     8f
5:      add     si, 16
        cmp     si, 510
        jb      1b
9:      pop     es
        pop     gs
        stc
        ret
8:      pop     es
        pop     gs
        clc
        ret

# the FAT32 boot sector at GS:200h of the partition at EBX: FAT, data area, cluster size. CF: not usable
cd_bpb: pushad
        cmp     word ptr gs:[0x200 + 0x0B], 512
        jne     9f
        movzx   cx, byte ptr gs:[0x200 + 0x0D]  # sectors per cluster: 1-128, a power of 2
        test    cx, cx
        jz      9f
        bsf     dx, cx
        bsr     ax, cx
        cmp     ax, dx
        jne     9f
        mov     fs:[E_CD_SHIFT], dl
        mov     fs:[E_CD_PART], ebx
        movzx   eax, word ptr gs:[0x200 + 0x0E] # reserved sectors
        test    eax, eax
        jz      9f
        add     eax, ebx
        mov     fs:[E_CD_FAT], eax
        movzx   ecx, byte ptr gs:[0x200 + 0x10] # FATs: 1 or 2
        dec     cl
        cmp     cl, 1
        ja      9f
        inc     cl
        mov     edx, gs:[0x200 + 0x24]          # sectors per FAT
        test    edx, edx
        jz      9f
        mov     fs:[E_CD_FATSZ], edx
        imul    edx, ecx
        add     eax, edx
        mov     fs:[E_CD_DATA], eax             # cluster 2
        mov     ecx, eax
        mov     eax, gs:[0x200 + 0x20]          # sectors in the partition, less the data area's start: clusters
        add     eax, ebx
        sub     eax, ecx
        jbe     9f
        mov     cl, fs:[E_CD_SHIFT]
        shr     eax, cl
        add     eax, 2                          # the last cluster + 1
        mov     edx, fs:[E_CD_FATSZ]            # (at most what one FAT holds)
        shl     edx, 7
        cmp     eax, edx
        jbe     1f
        mov     eax, edx
1:      cmp     eax, 0x0FFFFFF7
        jbe     2f
        mov     eax, 0x0FFFFFF7
2:      mov     fs:[E_CD_MAXC], eax
        mov     edx, gs:[0x200 + 0x2C]          # the root directory's cluster
        cmp     edx, 2
        jb      9f
        cmp     edx, eax
        jae     9f
        mov     fs:[E_CD_ROOT], edx
        popad
        clc
        ret
9:      popad
        stc
        ret

# cluster EAX -> its first sector EBX
cd_clba:
        push    cx
        mov     ebx, eax
        sub     ebx, 2
        mov     cl, fs:[E_CD_SHIFT]
        shl     ebx, cl
        add     ebx, fs:[E_CD_DATA]
        pop     cx
        ret

# the FAT entry of cluster EAX -> EAX (28 bits), through the chunk cache. CF: read failed
cd_fat: push    ebx
        push    di
        push    es
        mov     ebx, eax
        shr     ebx, 13                 # chunk: 64 sectors, 8192 entries
        cmp     ebx, fs:[E_CD_CHUNK]
        je      1f
        call    cd_chunk
        jc      9f
1:      and     ax, 8191
        shl     ax, 2
        mov     di, ax
        push    CD_FSEG
        pop     es
        mov     eax, es:[di]
        and     eax, 0x0FFFFFFF
        clc
9:      pop     es
        pop     di
        pop     ebx
        ret
# FAT chunk EBX -> CD_FSEG. CF: failed
cd_chunk:
        pushad
        push    es
        mov     dword ptr fs:[E_CD_CHUNK], -1
        mov     eax, ebx
        shl     eax, 6
        mov     ecx, fs:[E_CD_FATSZ]
        sub     ecx, eax
        jbe     8f
        cmp     ecx, 64
        jbe     1f
        mov     ecx, 64
1:      add     eax, fs:[E_CD_FAT]
        push    ebx
        mov     ebx, eax
        push    CD_FSEG
        pop     es
        xor     di, di
        call    cd_rd
        pop     ebx
        jc      9f
        mov     fs:[E_CD_CHUNK], ebx
        pop     es
        popad
        clc
        ret
8:      stc
9:      pop     es
        popad
        ret

# ---------------------------------------------------------------- the root directory: the *.ISO and *.CUE files, sorted
cd_dir:
        mov     dword ptr fs:[E_CD_CHUNK], -1
        mov     word ptr gs:[CD_VARS + V_BN], 0
        mov     byte ptr fs:[E_CD_LSEQ], 0
        mov     byte ptr fs:[E_CD_LOK], 0
        mov     word ptr fs:[E_CD_GUARD], 4096  # (a chain that loops)
        mov     eax, fs:[E_CD_ROOT]
1:      push    eax
        call    cd_clba
        mov     cl, fs:[E_CD_SHIFT]
        mov     dx, 1
        shl     dx, cl
        mov     cx, dx
        push    CD_DSEG
        pop     es
        xor     di, di
        call    cd_rd
        pop     eax
        jc      9f
        shl     cx, 4                   # entries in the cluster
        xor     si, si
3:      call    cd_entry
        jc      9f                      # (the end of the directory)
        add     si, 32
        loop    3b
        call    cd_fat
        jc      9f
        cmp     eax, 2
        jb      9f
        cmp     eax, fs:[E_CD_MAXC]
        jae     9f
        dec     word ptr fs:[E_CD_GUARD]
        jnz     1b
9:      ret

# the directory entry at ES:SI (CD_DSEG). CF: the end of the directory. Keeps every register.
cd_entry:
        pushad
        mov     al, es:[si]
        test    al, al
        jz      8f
        cmp     al, 0xE5
        je      6f
        mov     ah, es:[si + 11]        # attributes
        cmp     ah, 0x0F
        je      cd_lfnp
        test    ah, 0x18                # (directory, volume label)
        jnz     6f
        mov     bx, es:[si + 20]        # the first cluster
        shl     ebx, 16
        mov     bx, es:[si + 26]
        cmp     ebx, 2
        jb      6f
        cmp     ebx, fs:[E_CD_MAXC]
        jae     6f
        mov     eax, es:[si + 8]
        and     eax, 0x00FFFFFF
        cmp     eax, 0x00474D49         # "IMG" / "IMA": a floppy disk
        je      3f
        cmp     eax, 0x00414D49
        je      3f
        cmp     byte ptr fs:[E_CD_STAT], 3      # (the CD-ROM drive off: no discs)
        jne     6f
        xor     dl, dl                  # DL = the kind
        cmp     eax, 0x004F5349         # "ISO"
        je      1f
        inc     dl
        cmp     eax, 0x00455543         # "CUE"
        je      2f
        cmp     eax, 0x004E4942         # "BIN": a cue sheet's file
        jne     6f
        call    cd_bin
        jmp     6f
1:      cmp     dword ptr es:[si + 28], 2048
        jb      6f
2:      call    cd_name
        mov     gs:[CD_NEW + CD_NAMEL + 1], dl
        mov     eax, es:[si + 28]
        call    cd_insert
        jmp     6f
3:      cmp     byte ptr fs:[E_FD_STAT], 0
        je      6f
        mov     dl, es:[si + 11]        # kind 2, a read-only file 3 (write protected)
        and     dl, 0x01
        or      dl, 0x02
        call    cd_name
        mov     gs:[CD_NEW + CD_NAMEL + 1], dl
        mov     eax, es:[si + 28]
        call    fd_insert
6:      mov     byte ptr fs:[E_CD_LSEQ], 0      # (a long name only for the entry right after it)
        mov     byte ptr fs:[E_CD_LOK], 0
7:      popad
        clc
        ret
8:      popad
        stc
        ret
# a long name part (AL = its number, bit 6: the last part, which comes first); 13 characters each, UCS-2 (the low
# byte; others as '?')
cd_lfnp:
        mov     ah, al
        and     ah, 0x1F
        jz      6b
        test    al, 0x40
        jz      1f
        cmp     ah, 20                  # (up to 260 characters)
        ja      6b
        mov     fs:[E_CD_LSEQ], ah
        mov     byte ptr fs:[E_CD_LOK], 0
        mov     bl, es:[si + 13]
        mov     fs:[E_CD_LCS], bl
        push    ax
        mov     di, CD_LFN
        mov     cx, 130
        xor     ax, ax
2:      mov     gs:[di], ax
        add     di, 2
        loop    2b
        pop     ax
1:      cmp     ah, fs:[E_CD_LSEQ]
        jne     6b
        mov     bl, es:[si + 13]
        cmp     bl, fs:[E_CD_LCS]
        jne     6b
        dec     byte ptr fs:[E_CD_LSEQ]
        jnz     3f
        mov     byte ptr fs:[E_CD_LOK], 1       # all parts seen
3:      movzx   di, ah
        dec     di
        imul    di, di, 13
        add     di, CD_LFN
        xor     bx, bx
4:      movzx   bp, byte ptr cs:[cd_lfo + bx]
        add     bp, si
        mov     ax, es:[bp]
        cmp     ax, 0xFFFF
        jne     5f
        xor     ax, ax
5:      test    ah, ah
        jz      51f
        mov     al, '?'
51:     mov     gs:[di + bx], al
        inc     bx
        cmp     bx, 13
        jb      4b
        jmp     7b

# the entry's name -> CD_NEW (64 bytes, zero padded; CD_NEW + 64 = 1: it was cut): its long name if one came right
# before it (checksum right), without ".iso"; else the 8.3 name's base (lower case if the entry says so)
cd_name:
        pushad
        mov     di, CD_NEW
        xor     eax, eax
        mov     cx, CD_NAMEL / 4 + 1
1:      mov     gs:[di], eax
        add     di, 4
        loop    1b
        call    cd_lok
        jne     5f
        mov     bx, CD_LFN              # the long name: its length, less ".iso" / ".cue"
        xor     cx, cx
3:      cmp     byte ptr gs:[bx], 0
        je      4f
        inc     bx
        inc     cx
        cmp     cx, 260
        jb      3b
4:      cmp     cx, 4
        jb      41f
        mov     edx, es:[si + 7]        # "." and the entry's extension, lower case
        mov     dl, '.'
        or      edx, 0x20202000
        mov     eax, gs:[bx - 4]
        or      eax, 0x20202000         # (lower case; '.' stays)
        cmp     eax, edx
        jne     41f
        sub     cx, 4
41:     jcxz    5f
        cmp     cx, CD_NAMEL
        jbe     42f
        mov     cx, CD_NAMEL
        mov     byte ptr gs:[CD_NEW + CD_NAMEL], 1
42:     mov     bx, CD_LFN
        mov     di, CD_NEW
43:     mov     al, gs:[bx]
        mov     gs:[di], al
        inc     bx
        inc     di
        loop    43b
        popad
        ret
5:      mov     cx, 8                   # 8.3: the base, trailing blanks off
        mov     bx, si
        mov     di, CD_NEW
        mov     dl, es:[si + 12]        # (bit 3: the base in lower case)
6:      mov     al, es:[bx]
        cmp     bx, si
        jne     61f
        cmp     al, 0x05
        jne     61f
        mov     al, 0xE5
61:     test    dl, 0x08
        jz      62f
        cmp     al, 'A'
        jb      62f
        cmp     al, 'Z'
        ja      62f
        add     al, 0x20
62:     mov     gs:[di], al
        inc     bx
        inc     di
        loop    6b
7:      dec     di                      # (the blanks at the end)
        cmp     di, CD_NEW
        jb      8f
        cmp     byte ptr gs:[di], ' '
        jne     8f
        mov     byte ptr gs:[di], 0
        jmp     7b
8:      popad
        ret

# ZF: a whole long name came right before the entry at ES:SI (its checksum is the 8.3 name's)
cd_lok: push    ax
        push    bx
        push    cx
        cmp     byte ptr fs:[E_CD_LOK], 1
        jne     9f
        xor     al, al
        mov     cx, 11
        mov     bx, si
1:      ror     al, 1
        add     al, es:[bx]
        inc     bx
        loop    1b
        cmp     al, fs:[E_CD_LCS]
9:      pop     cx
        pop     bx
        pop     ax
        ret

# the *.BIN entry at ES:SI (first cluster EBX) into the list a cue sheet's FILE lines look in (CD_BSEG, 128 bytes
# each: its long name up to 107 characters + 0 (none, or longer: empty), the 8.3 name (11 bytes), its first cluster,
# its size)
        .set B_SHORT,  108
        .set B_CLUS,   120
        .set B_SIZE,   124
cd_bin: mov     di, gs:[CD_VARS + V_BN]
        cmp     di, CD_BMAX
        jae     9f
        inc     word ptr gs:[CD_VARS + V_BN]
        shl     di, 7
        push    ds
        push    CD_BSEG
        pop     ds
        mov     [di + B_CLUS], ebx
        mov     eax, es:[si + 28]
        mov     [di + B_SIZE], eax
        mov     cx, 11
        xor     bx, bx
1:      mov     al, es:[si + bx]
        mov     [di + B_SHORT + bx], al
        inc     bx
        loop    1b
        mov     byte ptr [di], 0
        call    cd_lok
        jne     8f
        xor     bx, bx
2:      mov     al, gs:[CD_LFN + bx]
        mov     [di + bx], al
        test    al, al
        jz      8f
        inc     bx
        cmp     bx, B_SHORT
        jb      2b
        mov     byte ptr [di], 0        # (too long to keep: the 8.3 name only)
8:      pop     ds
9:      ret

# CD_NEW, first cluster EBX, size EAX into the sorted list (the first CD_DISCS by name are kept; E_CD_LB: the list's
# first entry - 0, or fd_insert's)
cd_insert:
        pushad
        inc     word ptr fs:[E_CD_TOT]
        movzx   cx, byte ptr fs:[E_CD_N]
        movzx   dx, byte ptr fs:[E_CD_LB]       # DX = the place: after every name not above it
1:      cmp     dx, cx
        jae     2f
        call    cd_cmp
        ja      2f
        inc     dx
        jmp     1b
2:      cmp     dl, fs:[E_CD_MAX]
        jae     9f                      # (after the last one kept)
        movzx   bp, byte ptr fs:[E_CD_MAX]
        dec     bp
        cmp     cx, bp                  # the last entry moved: min(n, max - 1)
        jbe     3f
        mov     cx, bp
3:      cmp     cx, dx
        jbe     5f
        push    cx                      # entry CX - 1 -> CX
        push    eax
        mov     di, cx
        shl     di, L_SHIFT
        lea     si, [di - (1 << L_SHIFT)]
        mov     cx, (1 << L_SHIFT) / 4
4:      mov     eax, gs:[si]
        mov     gs:[di], eax
        add     si, 4
        add     di, 4
        loop    4b
        pop     eax
        pop     cx
        dec     cx
        jmp     3b
5:      mov     di, dx
        shl     di, L_SHIFT
        mov     si, CD_NEW
        mov     cx, CD_NAMEL / 4
6:      push    eax
        mov     eax, gs:[si]
        mov     gs:[di], eax
        pop     eax
        add     si, 4
        add     di, 4
        loop    6b
        mov     di, dx
        shl     di, L_SHIFT
        push    ax
        mov     al, gs:[CD_NEW + CD_NAMEL]
        mov     gs:[di + L_CUT], al
        mov     al, gs:[CD_NEW + CD_NAMEL + 1]
        mov     gs:[di + L_KIND], al
        pop     ax
        mov     gs:[di + L_CLUS], ebx
        mov     gs:[di + L_SIZE], eax
        mov     al, fs:[E_CD_N]
        cmp     al, fs:[E_CD_MAX]
        jae     9f
        inc     byte ptr fs:[E_CD_N]
9:      popad
        ret
# list entry DX against CD_NEW, case ignored: flags as CMP entry, new (unsigned)
cd_cmp: push    si
        push    di
        push    cx
        push    ax
        mov     si, dx
        shl     si, L_SHIFT
        mov     di, CD_NEW
        mov     cx, CD_NAMEL
1:      mov     al, gs:[di]
        call    cd_up
        mov     ah, al
        mov     al, gs:[si]
        call    cd_up
        cmp     al, ah
        jne     2f
        inc     si
        inc     di
        loop    1b
        cmp     al, al
2:      pop     ax
        pop     cx
        pop     di
        pop     si
        ret
cd_up:  cmp     al, 'a'
        jb      1f
        cmp     al, 'z'
        ja      1f
        sub     al, 0x20
1:      ret

# ---------------------------------------------------------------- the FAT walk: every file's extents
# GS = CD_WSEG for the walk (the files, 32 bytes each)
cd_walk:
        mov     cx, fs:[E_CD_WN]
        test    cx, cx
        jz      9f
        push    gs
        push    CD_WSEG
        pop     gs
        mov     word ptr fs:[E_CD_NT], 0
        mov     dword ptr fs:[E_CD_CHUNK], -1
3:      or      edx, -1                 # the smallest cluster still waited for
        xor     bx, bx
        mov     cx, fs:[E_CD_WN]
4:      test    byte ptr gs:[bx + W_FL], 0x80
        jnz     5f
        mov     eax, gs:[bx + W_CUR]
        cmp     eax, edx
        jae     5f
        mov     edx, eax
5:      add     bx, 1 << W_SHIFT
        loop    4b
        cmp     edx, -1
        je      91f
        mov     eax, edx                # its chunk
        call    cd_fat
        jc      8f
        xor     bx, bx
        mov     cx, fs:[E_CD_WN]
6:      test    byte ptr gs:[bx + W_FL], 0x80
        jnz     7f
        mov     eax, gs:[bx + W_CUR]
        shr     eax, 13
        cmp     eax, fs:[E_CD_CHUNK]
        jne     7f
        call    cd_follow
7:      add     bx, 1 << W_SHIFT
        loop    6b
        jmp     3b
8:      xor     bx, bx                  # the FAT cannot be read: every file left is unreadable
        mov     cx, fs:[E_CD_WN]
81:     test    byte ptr gs:[bx + W_FL], 0x80
        jnz     82f
        or      byte ptr gs:[bx + W_FL], 0x82
82:     add     bx, 1 << W_SHIFT
        loop    81b
91:     pop     gs
9:      ret

# file BX: its chain on while it stays in the chunk loaded
cd_follow:
        pushad
1:      mov     eax, gs:[bx + W_CUR]
        mov     edx, eax
        shr     edx, 13
        cmp     edx, fs:[E_CD_CHUNK]
        jne     9f
        mov     di, ax
        and     di, 8191
        shl     di, 2
        push    es
        push    CD_FSEG
        pop     es
        mov     ecx, es:[di]
        pop     es
        and     ecx, 0x0FFFFFFF         # ECX = the next cluster
        mov     edx, gs:[bx + W_RUNN]
        test    edx, edx
        jz      2f
        add     edx, gs:[bx + W_RUNC]
        cmp     edx, eax
        jne     21f
        inc     dword ptr gs:[bx + W_RUNN]      # the run goes on
        jmp     3f
21:     call    cd_emit                 # a new run
        mov     edx, gs:[bx + W_RUNN]
        add     gs:[bx + W_RUNK], edx
2:      mov     gs:[bx + W_RUNC], eax
        mov     dword ptr gs:[bx + W_RUNN], 1
3:      dec     dword ptr gs:[bx + W_LEFT]
        jz      5f
        cmp     ecx, 2
        jb      6f
        cmp     ecx, fs:[E_CD_MAXC]
        jae     6f
        mov     gs:[bx + W_CUR], ecx
        jmp     1b
5:      call    cd_emit
        or      byte ptr gs:[bx + W_FL], 0x80
        jmp     9f
6:      or      byte ptr gs:[bx + W_FL], 0x82   # the chain ends early / is bad
9:      popad
        ret

# file BX: its run as an extent { image block | disc << 24, card block } at the end of the list, the file's number
# beside it (CD_TISEG; full: too fragmented)
cd_emit:
        pushad
        push    es
        mov     di, fs:[E_CD_NT]
        cmp     di, CD_TMAX
        jae     8f
        inc     word ptr fs:[E_CD_NT]
        inc     word ptr gs:[bx + W_CNT]
        push    CD_TISEG
        pop     es
        mov     ax, bx
        shr     ax, W_SHIFT
        add     di, di
        mov     es:[di], ax
        shl     di, 2
        push    CD_TSEG
        pop     es
        mov     cl, fs:[E_CD_SHIFT]
        mov     eax, gs:[bx + W_RUNK]
        shl     eax, cl
        add     eax, gs:[bx + W_BASE]
        and     eax, 0x00FFFFFF
        mov     es:[di], eax
        mov     dl, gs:[bx + W_DISC]
        mov     es:[di + 3], dl
        mov     eax, gs:[bx + W_RUNC]
        sub     eax, 2
        shl     eax, cl
        add     eax, fs:[E_CD_DATA]
        mov     es:[di + 4], eax
        jmp     9f
8:      or      byte ptr gs:[bx + W_FL], 0x01
9:      pop     es
        popad
        ret

# ---------------------------------------------------------------- into the drive: extents, tracks, disc table
# the discs that can be loaded get their extents in name order (a disc whose extents, or tracks, do not fit in what
# is left is "too fragmented"), each file's extents after the one before's; then the tracks (region 3); then the
# table: every slot, empty ones zero. FS = EBDA, GS = CD_LSEG.
cd_put:
        push    CD_LSEG
        pop     gs
        push    es
        push    CD_WSEG
        pop     es
        xor     dx, dx                  # extents given out
        xor     di, di                  # track pool entries given out
        xor     bx, bx
        movzx   cx, byte ptr fs:[E_CD_N]
        test    cx, cx
        jz      5f
1:      push    cx
        test    byte ptr gs:[bx + L_FL], 0x0C
        jnz     31f
        mov     si, gs:[bx + L_W0]      # its files: flags, extents
        shl     si, W_SHIFT
        mov     cx, gs:[bx + L_WN]
        xor     ax, ax
        jcxz    12f
11:     add     ax, es:[si + W_CNT]
        mov     bp, ax
        mov     al, es:[si + W_FL]
        and     al, 0x03
        or      gs:[bx + L_FL], al
        mov     ax, bp
        add     si, 1 << W_SHIFT
        loop    11b
12:     mov     gs:[bx + L_CNT], ax
        test    byte ptr gs:[bx + L_FL], 0x03
        jnz     3f
        test    ax, ax
        jz      2f
        cmp     ax, 4095
        ja      2f
        mov     si, fs:[E_CD_XN]
        sub     si, dx
        cmp     ax, si
        ja      2f
        movzx   si, byte ptr fs:[E_CD_MAX]      # the pool: 16 tracks per slot
        shl     si, 4
        sub     si, di
        cmp     gs:[bx + L_KN], si
        ja      2f
        mov     gs:[bx + L_X0], dx
        mov     gs:[bx + L_P0], di
        add     di, gs:[bx + L_KN]
        mov     si, gs:[bx + L_W0]      # each file's first extent
        shl     si, W_SHIFT
        mov     cx, gs:[bx + L_WN]
13:     mov     es:[si + W_SLOT], dx
        add     dx, es:[si + W_CNT]
        add     si, 1 << W_SHIFT
        loop    13b
        jmp     4f
2:      or      byte ptr gs:[bx + L_FL], 0x01
3:      inc     byte ptr fs:[E_CD_BAD]
        jmp     4f
31:     inc     byte ptr fs:[E_CD_CUE]
4:      pop     cx
        add     bx, 1 << L_SHIFT
        dec     cx
        jnz     1b
        mov     cx, fs:[E_CD_NT]        # the extents, as found: each to its file's next place
        xor     si, si
        push    ds
        push    CD_TSEG
        pop     es
6:      jcxz    7f
        movzx   bx, byte ptr es:[si + 3]
        cmp     bl, FD_BASE             # (a floppy image's: fd_put)
        jae     61f
        shl     bx, L_SHIFT
        test    byte ptr gs:[bx + L_FL], 0x0F
        jnz     61f
        mov     di, si
        shr     di, 2
        push    CD_TISEG
        pop     ds
        mov     di, [di]
        shl     di, W_SHIFT
        push    CD_WSEG
        pop     ds
        movzx   eax, word ptr [di + W_SLOT]
        inc     word ptr [di + W_SLOT]
        shl     eax, 1
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        mov     eax, es:[si]
        and     eax, 0x00FFFFFF
        out     dx, eax
        mov     eax, es:[si + 4]
        out     dx, eax
61:     add     si, 8
        dec     cx
        jmp     6b
7:      pop     ds
        push    CD_KSEG                 # the tracks (region 3: four dwords each)
        pop     es
        xor     bx, bx
        movzx   cx, byte ptr fs:[E_CD_N]
71:     test    byte ptr gs:[bx + L_FL], 0x0F
        jnz     74f
        mov     si, gs:[bx + L_KN]
        shl     si, 2
        jz      74f
        push    cx
        mov     cx, si
        movzx   eax, word ptr gs:[bx + L_P0]
        shl     eax, 2
        or      eax, 0x30000
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        mov     si, gs:[bx + L_K0]
        shl     si, 4
72:     mov     eax, es:[si]
        out     dx, eax
        add     si, 4
        loop    72b
        pop     cx
74:     add     bx, 1 << L_SHIFT
        loop    71b
5:      pop     es
        mov     dx, P_CD                # the disc table
        mov     eax, 0x10000
        out     dx, eax
        add     dx, 4
        xor     bx, bx
        xor     cx, cx                  # CL = the slot
8:      cmp     cl, fs:[E_CD_N]
        jae     85f
        xor     si, si                  # the name
81:     mov     eax, gs:[bx + si]
        out     dx, eax
        add     si, 4
        cmp     si, CD_NAMEL
        jb      81b
        xor     eax, eax                # 16: { flags (bit 0 cannot be loaded, bit 1 the name cut), extents, first }
        test    byte ptr gs:[bx + L_FL], 0x0F
        jz      82f
        mov     eax, 0x01000000
        jmp     83f
82:     movzx   eax, word ptr gs:[bx + L_CNT]
        shl     eax, 12
        or      ax, gs:[bx + L_X0]
83:     cmp     byte ptr gs:[bx + L_CUT], 0
        je      88f
        or      eax, 0x02000000
88:     out     dx, eax
        mov     eax, gs:[bx + L_SEC]    # 17: size in 2048-byte sectors
        out     dx, eax
        mov     eax, gs:[bx + L_LOUT]   # 18: the lead-out as MSF
        call    cd_msf
        out     dx, eax
        xor     eax, eax                # 19: { first track number, tracks, first pool entry }
        test    byte ptr gs:[bx + L_FL], 0x0F
        jnz     89f
        movzx   eax, word ptr gs:[bx + L_KN]
        test    ax, ax
        jz      89f
        shl     eax, 12
        or      eax, 1 << 19
        or      ax, gs:[bx + L_P0]
89:     out     dx, eax
        test    eax, eax
        jz      90f
        mov     eax, gs:[bx + L_IMG]    # 20: image blocks
90:     out     dx, eax
        test    eax, eax
        jz      91f
        mov     eax, gs:[bx + L_LOUT]   # 21: the lead-out LBA
91:     out     dx, eax
        movzx   eax, word ptr gs:[bx + L_LINE]  # 22: why it cannot be loaded: 1 a bad cue sheet (its line), 2 no
        test    byte ptr gs:[bx + L_FL], 0x04   # CD audio in the drive
        jz      92f
        or      eax, 0x10000
        jmp     93f
92:     xor     eax, eax
        test    byte ptr gs:[bx + L_FL], 0x08
        jz      93f
        mov     eax, 0x20000
93:     out     dx, eax
        xor     eax, eax
        mov     si, 32 - CD_NAMEL / 4 - 7
84:     out     dx, eax
        dec     si
        jnz     84b
        jmp     86f
85:     xor     eax, eax                # an empty slot
        mov     si, 32
87:     out     dx, eax
        dec     si
        jnz     87b
86:     add     bx, 1 << L_SHIFT
        inc     cl
        cmp     cl, fs:[E_CD_MAX]
        jb      8b
        call    fd_put                  # the floppy images: the table's second half
        mov     eax, 9                  # on, the tables complete: the disc menu may use them
        cmp     byte ptr fs:[E_CD_STAT], 1
        jne     94f
        mov     al, 0x0C                # (off, no disc)
94:     call    cd_ctl
        mov     al, fs:[E_CD_SHIFT]     # small clusters (under 16 KB): the POST line says so
        cmp     byte ptr fs:[E_CD_STAT], 3
        jne     9f
        cmp     al, 5
        jae     9f
        or      byte ptr fs:[E_CD_FL], 1
9:      ret
# EAX (sectors) -> the lead-out as { M, S, F } (EAX + 150 frames; minutes at most 255)
cd_msf: push    ecx
        push    edx
        add     eax, 150
        xor     edx, edx
        mov     ecx, 4500
        div     ecx
        cmp     eax, 255
        jbe     1f
        mov     eax, 255
1:      mov     ecx, eax                # minutes
        mov     eax, edx
        mov     dl, 75
        div     dl                      # AL seconds, AH frames
        shl     ecx, 16
        mov     cx, ax
        xchg    cl, ch
        mov     eax, ecx
        pop     edx
        pop     ecx
        ret

# the disc Setup chose (CMOS 46h bit 0; 47h-48h its name's CRC, 49h-4Ch its size) into the drive, if it is there
cd_load:
        test    byte ptr fs:[E_SETTINGS + 6], 0x01
        jz      9f
        xor     cx, cx
1:      cmp     cl, fs:[E_CD_N]
        jae     9f
        mov     al, cl
        call    cd_ident
        jc      2f
        cmp     ax, fs:[E_SETTINGS + 7]
        jne     2f
        cmp     edx, fs:[E_SETTINGS + 9]
        jne     2f
        movzx   eax, cl
        call    cd_loadn
        jmp     9f
2:      inc     cl
        jmp     1b
9:      ret
# load disc AL (FS = EBDA)
cd_loadn:
        push    eax
        mov     fs:[E_CD_CUR], al
        movzx   eax, al
        shl     eax, 8
        or      al, 0x03                # on, load
        call    cd_ctl
        pop     eax
        ret

# disc AL in the drive's table: its name -> FS:CD_NAMEB (+ 0; CD_NAMEB + 65 = 1: the name was cut), AX = the CRC-16 of
# the name's first 32 bytes (the identity BIOS builds with 32-character names used too), EDX = its size. CF: the disc
# cannot be loaded (too fragmented / unreadable)
cd_ident:
        push    bx
        push    cx
        push    si
        movzx   eax, al
        shl     eax, 5
        or      eax, 0x10000
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        xor     si, si
1:      in      eax, dx
        mov     fs:[CD_NAMEB + si], eax
        add     si, 4
        cmp     si, CD_NAMEL
        jb      1b
        mov     byte ptr fs:[CD_NAMEB + CD_NAMEL], 0
        in      eax, dx                 # { flags, extents, first }
        mov     ebx, eax
        shr     eax, 25
        and     al, 1
        mov     fs:[CD_NAMEB + CD_NAMEL + 1], al
        in      eax, dx
        push    eax
        mov     ax, 0xFFFF              # CRC-16 (CCITT) of the first 32 bytes
        xor     si, si
2:      xor     ah, fs:[CD_NAMEB + si]
        mov     cx, 8
3:      add     ax, ax
        jnc     4f
        xor     ax, 0x1021
4:      loop    3b
        inc     si
        cmp     si, 32
        jb      2b
        pop     edx
        test    ebx, 0x01000000
        jnz     8f
        clc
        jmp     9f
8:      stc
9:      pop     si
        pop     cx
        pop     bx
        ret

# the disc the menu left in the drive -> E_CD_CUR; CF = it changed (FS = EBDA)
cd_poll:
        push    eax
        push    dx
        cmp     byte ptr fs:[E_CD_STAT], 2      # (no drive, or off)
        jb      8f
        mov     dx, P_CD
        in      eax, dx
        mov     al, 0xFF
        test    eax, 0x20000000                 # a disc in: its number
        jz      1f
        shr     eax, 16
1:      cmp     al, fs:[E_CD_CUR]
        je      8f
        mov     fs:[E_CD_CUR], al
        stc
        jmp     9f
8:      clc
9:      pop     dx
        pop     eax
        ret
# a disc the menu changed before the boot becomes the choice: CMOS 46h-4Ch (as Setup's) and a type 3 flash record.
# CF = it changed; the floppy disk likewise (floppy.S)
cd_poll_save:
        call    fd_poll_save
        jnc     cd_poll_save1
        call    cd_poll_save1
        stc
        ret
cd_poll_save1:
        pushad
        push    ds
        push    fs
        EBDA_SEG fs
        push    fs
        pop     ds
        call    cd_poll
        jnc     9f
        xor     eax, eax
        mov     ds:[E_SETTINGS + 6], al
        mov     ds:[E_SETTINGS + 7], ax
        mov     ds:[E_SETTINGS + 9], eax
        mov     al, ds:[E_CD_CUR]
        cmp     al, 0xFF
        je      1f
        call    cd_ident
        mov     byte ptr ds:[E_SETTINGS + 6], 1
        mov     ds:[E_SETTINGS + 7], ax
        mov     ds:[E_SETTINGS + 9], edx
1:      mov     al, ds:[E_SETTINGS + 2]
        call    settings_store
        call    nv_present
        jc      2f
        call    nv_save_cd
2:      stc
9:      pop     fs
        pop     ds
        popad
        ret

# after POST: the drive's tables and disc read-only until the next reset
cd_lock:
        push    eax
        push    dx
        mov     dx, P_CD
        mov     eax, 0x80000000
        out     dx, eax
        pop     dx
        pop     eax
        ret

# the POST line: "CD-ROM: 12 discs, Quake loaded" (DS = whatever, ES = EBDA)
cd_summary:
        push    fs
        push    es
        pop     fs
        mov     al, fs:[E_CD_STAT]
        test    al, al
        jz      9f
        lea     si, msg_cd
        call    puts
        lea     si, msg_cd_off
        cmp     al, 1
        je      8f
        lea     si, msg_cd_none
        cmp     al, 2
        je      8f
        movzx   eax, byte ptr fs:[E_CD_N]
        call    putdec
        movzx   eax, word ptr fs:[E_CD_TOT]
        movzx   dx, byte ptr fs:[E_CD_N]
        cmp     ax, dx
        je      1f
        lea     si, msg_cd_of
        call    puts
        call    putdec
1:      lea     si, msg_cd_discs
        call    puts
        mov     al, fs:[E_CD_CUR]
        cmp     al, 0xFF
        je      2f
        call    cd_ident
        mov     cx, 80 - 1 - 7 - 16     # the name's room: 79 columns less "CD-ROM: ", " discs, ", " loaded", the counts
        movzx   eax, byte ptr fs:[E_CD_N]
        call    cd_digits
        movzx   eax, word ptr fs:[E_CD_TOT]
        movzx   dx, byte ptr fs:[E_CD_N]
        cmp     ax, dx
        je      31f
        sub     cx, 4                   # " of "
        call    cd_digits
31:     call    cd_fit
        pushf
        mov     si, CD_NAMEB
        jcxz    33f
3:      mov     al, fs:[si]
        call    putc
        inc     si
        loop    3b
33:     popf
        jnc     4f
        lea     si, msg_cd_dots
        call    puts
4:      lea     si, msg_cd_loaded
        call    puts
        jmp     5f
2:      lea     si, msg_cd_nodisc
        call    puts
5:      movzx   eax, byte ptr fs:[E_CD_BAD]
        test    eax, eax
        jz      6f
        lea     si, msg_cd_sep
        call    puts
        call    putdec
        lea     si, msg_cd_bad
        call    puts
6:      movzx   eax, byte ptr fs:[E_CD_CUE]     # ", 1 bad cue" (a drive without tracks: ", 1 .cue: no CD audio")
        test    eax, eax
        jz      61f
        lea     si, msg_cd_sep
        call    puts
        call    putdec
        lea     si, msg_cd_cue
        test    byte ptr fs:[E_CD_FL], 2
        jnz     62f
        lea     si, msg_cd_nocda
62:     call    puts
61:     lea     si, msg_nl
        test    byte ptr fs:[E_CD_FL], 1
        jz      8f
        lea     si, msg_cd_small
8:      call    puts
        cmp     byte ptr fs:[E_CD_STAT], 3      # each bad cue sheet: "  Name: bad cue sheet, line 12"
        jne     9f
        test    byte ptr fs:[E_CD_FL], 2
        jz      9f
        xor     cx, cx
71:     cmp     cl, fs:[E_CD_N]
        jae     9f
        push    cx
        mov     al, cl
        call    cd_why
        mov     edx, eax
        shr     edx, 16
        cmp     dx, 1
        jne     79f
        push    eax
        mov     al, cl
        call    cd_ident
        lea     si, msg_cd_ind
        call    puts
        mov     cx, 50
        call    cd_fit
        pushf
        mov     si, CD_NAMEB
        jcxz    73f
72:     mov     al, fs:[si]
        call    putc
        inc     si
        loop    72b
73:     popf
        jnc     74f
        lea     si, msg_cd_dots
        call    puts
74:     lea     si, msg_cd_cuel
        call    puts
        pop     eax
        movzx   eax, ax
        test    eax, eax
        jz      78f
        lea     si, msg_cd_line
        call    puts
        call    putdec
78:     lea     si, msg_nl
        call    puts
79:     pop     cx
        inc     cl
        jmp     71b
9:      pop     fs
        ret
# disc AL: why it cannot be loaded (the table's dword 22: { 1 a bad cue sheet / 2 no CD audio, its line })
cd_why: push    dx
        movzx   eax, al
        shl     eax, 5
        or      eax, 0x10000 + 22
        mov     dx, P_CD
        out     dx, eax
        add     dx, 4
        in      eax, dx
        pop     dx
        ret

        .section .rodata
cd_lfo:        .byte 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30   # a long name part's characters
msg_cd:        .asciz "CD-ROM: "
msg_cd_off:    .asciz "off\n"
msg_cd_none:   .asciz "no CDROMS partition\n"
msg_cd_of:     .asciz " of "
msg_cd_discs:  .asciz " discs, "
msg_cd_dots:   .asciz "..."
msg_cd_loaded: .asciz " loaded"
msg_cd_nodisc: .asciz "no disc"
msg_cd_sep:    .asciz ", "
msg_cd_bad:    .asciz " too fragmented"
msg_cd_cue:    .asciz " bad cue"
msg_cd_nocda:  .asciz " .cue: no CD audio"
msg_cd_ind:    .asciz "  "
msg_cd_cuel:   .asciz ": bad cue sheet"
msg_cd_line:   .asciz ", line "
msg_cd_small:  .asciz "\n  (small clusters: slow start; reformat with tools/sdcard.py)\n"
        .text
