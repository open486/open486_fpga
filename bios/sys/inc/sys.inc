# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# BIOS data area, EBDA layout, ports and constants of the system BIOS.

        # ---- BDA (segment 40h)
        .set B_COM,       0x00          # 4 serial port bases (none)
        .set B_LPT,       0x08          # 3 printer port bases (none)
        .set B_EBDA,      0x0E          # EBDA segment
        .set B_EQUIP,     0x10          # equipment word
        .set B_MEMKB,     0x13          # base memory in KB
        .set B_KBF0,      0x17          # keyboard flags 0: ins caps num scroll alt ctrl lsh rsh
        .set B_KBF1,      0x18          # keyboard flags 1: held ins caps num scroll pause sysreq lalt lctrl
        .set B_ALTNUM,    0x19          # Alt + keypad number
        .set B_KBHEAD,    0x1A
        .set B_KBTAIL,    0x1C
        .set B_KBBUF,     0x1E          # 16 words
        .set B_TICKS,     0x6C          # timer ticks (dword)
        .set B_MIDNIGHT,  0x70
        .set B_BREAK,     0x71          # bit 7: Ctrl+Break
        .set B_RESET,     0x72          # 1234h: warm boot
        .set B_FDSTAT,    0x41          # last INT 13h status (floppy)
        .set B_FDMEDIA,   0x90          # drive A:'s media state (17h: 1.44 MB, established)
        .set B_HDSTAT,    0x74          # last INT 13h status (hard disk)
        .set B_HDCOUNT,   0x75          # number of hard disks
        .set B_KBSTART,   0x80          # keyboard buffer start offset
        .set B_KBEND,     0x82          # keyboard buffer end offset
        .set B_HDINT,     0x8E          # IDE interrupt flag
        .set B_KBF3,      0x96          # bit 0 E1 seen, bit 1 E0 seen, bit 2 rctrl, bit 3 ralt, bit 4 101 keys
        .set B_LEDS,      0x97          # bits 0-2 LEDs as last sent
        .set B_WAITPTR,   0x98          # user wait flag pointer (dword)
        .set B_WAITCNT,   0x9C          # user wait count in microseconds (dword)
        .set B_WAITACT,   0xA0          # bit 0: a wait is active

        # ---- EBDA (CFG_EBDA_SEG)
        .set E_SIZE,      0x00          # size in KB
        .set E_MHANDLER,  0x22          # PS/2 mouse handler (far pointer)
        .set E_MINDEX,    0x26          # mouse packet byte index
        .set E_MFLAGS,    0x27          # bit 7 handler installed, bit 6 enabled; bits 0-2 packet size - 1
        .set E_MDATA,     0x28          # packet bytes (8)
        .set E_FDPT0,     0x3D          # fixed disk parameter table, drive 80h (16 bytes)
        .set E_FDPT1,     0x4D          # (drive 81h: empty)
        # floppy drive (floppy.S; the images are listed by cd.S)
        .set E_FD_STAT,   0x60          # 0 no floppy hardware, 1 no images on the card (no drive), 2 drive A:
        .set E_FD_N,      0x61          # images in the drive's table
        .set E_FD_CUR,    0x62          # the one in the drive (FFh: none)
        .set E_CD_LB,     0x63          # (cd_insert: the list's first entry)
        .set E_FD_TOT,    0x64          # *.IMG / *.IMA files found (word)
        .set E_FD_BAD,    0x66          # images that cannot be used
        .set E_HD_PCYL,   0x70          # physical (IDENTIFY) geometry
        .set E_HD_PHEAD,  0x72
        .set E_HD_PSPT,   0x74
        .set E_HD_TOTAL,  0x76          # total sectors (dword)
        .set E_HD_LCYL,   0x7A          # BIOS (logical) geometry
        .set E_HD_LHEAD,  0x7C
        .set E_HD_LSPT,   0x7E
        .set E_HD_FLAGS,  0x80          # bit 0 present, bit 1 LBA, bit 2 translated
        .set E_HD_XHEAD,  0x81          # heads in the partition table's end CHS (0: none; disk.S hd_size)
        .set E_HD_SRC,    0x82          # the disk's size: 0 the bitstream's, 1 the card, 2 the partitions, 3 up to CDROMS
        .set E_EXTKB,     0x84          # memory above 1 MB in KB (dword)
        .set E_SETTINGS,  0x90          # CMOS settings block copy (16 bytes, see settings.S)
        .set E_FPU,       0xA0          # 1: x87 present

        # ---- ports
        .set P_KBDATA, 0x60
        .set P_KBSTAT, 0x64
        .set P_CMOSIDX, 0x70
        .set P_CMOSDAT, 0x71
        .set P_POST,   0x80
        .set P_DEBUG,  0x8888           # console (board UART, simulation console)
        .set P_IDE,    0x1F0
        .set P_IDECTL, 0x3F6
        .set P_HDCFG,  0x8890           # ide_sd's port: mgmt address / lock; +4 mgmt data, read the card's size
        .set P_CD,     0x8898           # ide_sd's CD-ROM port: pointer / region / lock, status; +4 data (cd.S)

        # ---- INT frame of INT 13h / 15h / 16h / 1Ah: push ds, push es, pushad, BP = SP,
        # push fs (FS at [BP-2]). Results go into the frame; 32-bit registers are preserved.
        .set F_DI, 0
        .set F_SI, 4
        .set F_BP, 8
        .set F_BX, 16
        .set F_BL, 16
        .set F_BH, 17
        .set F_DX, 20
        .set F_DL, 20
        .set F_DH, 21
        .set F_CX, 24
        .set F_CL, 24
        .set F_CH, 25
        .set F_AX, 28
        .set F_AL, 28
        .set F_AH, 29
        .set F_DS, 34
        .set F_ES, 32
        .set F_IP, 36
        .set F_CS, 38
        .set F_FL, 40                   # the caller's FLAGS: CF bit 0, ZF bit 6, IF bit 9

        # the EBDA's segment as the BDA has it now (40:0Eh): MS-DOS 7 moves the EBDA to low memory and frees
        # the old block - never use CFG_EBDA_SEG after POST (Wolf3D's memory overwrote it: every INT 13h -> 01h)
        .macro EBDA_SEG sreg
        push    ax
        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     ax, ds:[0x40E]
        pop     ds
        mov     \sreg, ax
        pop     ax
        .endm

        .macro INT_ENTER
        push    ds
        push    es
        pushad
        mov     bp, sp
        push    fs
        .endm
        .macro INT_LEAVE                # (SP must be BP - 2)
        pop     fs
        popad
        pop     es
        pop     ds
        iret
        .endm

        .macro POST code
        mov     al, \code
        out     P_POST, al
        .endm

        .set E_VIDEO,     0xA1          # 1: a VGA BIOS answered (POST messages go to the screen)
        .set E_LOGO,      0xA2          # 1: the POST logo is on screen (its glyphs loaded)
        .set E_OLD10,     0xA4          # INT 10h before the logo hook (far pointer; logo.S)
        .set E_POS,       0xA8          # display positions (10 bytes: H, V per mode group; pos.S)
        .set E_HD_CARD,   0xB4          # the SD card's size in sectors, at most the cap (dword; 0: unknown)
        # CD-ROM drive (cd.S)
        .set E_CD_STAT,   0xB8          # 0 no drive in this bitstream, 1 off, 2 no CDROMS partition, 3 CDROMS read
        .set E_CD_N,      0xB9          # discs in the drive's table
        .set E_CD_CUR,    0xBA          # the disc loaded (FFh: none)
        .set E_CD_FL,     0xBB          # bit 0: small clusters (under 16 KB), bit 1: the drive has tracks (CD audio)
        .set E_CD_TOT,    0xBC          # *.ISO files found (word)
        .set E_CD_MAX,    0xBE          # the drive's disc slots (CD_DISCS)
        .set E_CD_BAD,    0xBF          # discs that cannot be loaded (too fragmented, unreadable)
        .set E_CD_XN,     0xC0          # the drive's extents (word)
        .set E_CD_NT,     0xC2          # extents found (word)
        .set E_CD_PART,   0xC4          # CDROMS: first sector (dword)
        .set E_CD_FAT,    0xC8          # ... the FAT's first sector
        .set E_CD_DATA,   0xCC          # ... cluster 2's first sector
        .set E_CD_FATSZ,  0xD0          # ... sectors per FAT
        .set E_CD_MAXC,   0xD4          # ... the last cluster + 1
        .set E_CD_ROOT,   0xD8          # ... the root directory's cluster
        .set E_CD_CHUNK,  0xDC          # the FAT chunk in memory (dword; FFFFFFFFh none)
        .set E_CD_GUARD,  0xE0          # (word)
        .set E_CD_SHIFT,  0xE2          # log2 sectors per cluster
        .set E_CD_LSEQ,   0xE3          # the long name part expected next
        .set E_CD_LOK,    0xE4          # 1: a whole long name is there
        .set E_CD_LCS,    0xE5          # its short name checksum
        # CD boot (El Torito, cdboot.S) and the boot order
        .set E_EL_ACT,    0xE6          # bit 0: booted from the CD (INT 13h 4Bh answers), bit 1: its drive is served
        .set E_EL_MEDIA,  0xE7          # the boot entry's media: 0 no emulation, 1-3 floppy 1.2 / 1.44 / 2.88 MB, 4 hard disk
        .set E_EL_LBA,    0xE8          # the boot image's first disc sector (dword)
        .set E_EL_LSEG,   0xEC          # its load segment (word)
        .set E_EL_CNT,    0xEE          # its 512-byte sectors loaded (word)
        .set E_EL_DSZ,    0xF0          # the disc's size in 2048-byte sectors (dword)
        .set E_EL_CYL,    0xF4          # the emulated drive's geometry: cylinders (word), heads, sectors per track
        .set E_EL_HEAD,   0xF6
        .set E_EL_SPT,    0xF7
        .set E_EL_DRV,    0xF8          # the CD's drive number: 00h floppy, 80h hard disk emulation, E0h no emulation
        .set E_BOOT1,     0xF9          # F11's choice, once: 0 none, 1 hard disk, 2 CD-ROM, 3 floppy
        .set E_CD_CUE,    0xFA          # .cue discs that cannot be loaded (a bad cue sheet, or no CD audio)
        .set E_CD_WN,     0xFC          # files to walk (word, POST)
        .set E_TMP,       0x100         # 512-byte scratch buffer (IDENTIFY), offset in the EBDA
        # floppy images (floppy.S)
        .set FD_BASE,  0x90             # the images in cd.S's list (CD_LSEG, 128 bytes each): entries 90h-AFh
        .set FD_MAX,   32
        .set FD_XT,    0x6000           # (CD_LSEG) each image's extents: 8 words, then 8 dwords (64 bytes)
        .set FD_XMAX,  8
        .set FD_SLOT,  32               # its slot in the drive's table: 32 + n
        .set FDR_BUF,  0x40000          # the port's pointers: the sector buffer, block / status, command
        .set FDR_BLK,  0x50000
        .set FDR_CMD,  0x50001
