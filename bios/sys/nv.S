# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Settings records in the configuration flash (hw/rtl/port/flash_nv.v, docs/SYS_BIOS.md "Settings flash").
# The controller is one 16-bit port, 888Eh (word accesses only):
#   read:  bits 15-12 = 5 (present), 11 unlocked, 10 error, 9 transfer open, 8 busy, 7-0 the last byte read
#   write: bits 15-12 = Ah, 11-8 command, 7-0 its data (NVC_* below)
# A bitstream without it reads FFFFh there; nothing is ever written then. The hardware only reaches two 64 KB
# flash blocks (F90000h, FD0000h); of each the first 4 KB hold 256 slots of 16 bytes.
# Record: 0 'V', 1 'S', 2 type, 4-5 sequence number (one count for both types), 14-15 CRC-16 (CCITT, FFFFh) of 0-13.
#   type 1, settings: 3 flags (CMOS 42h), 6-11 year, century, month, day, hour, minute (BCD), 12 CMOS 43h (13: 0)
#   type 2, display position (pos.S): 6-12 the ten values + 16, 5 bits each (BIOS builds before it skip type 2)
#   type 3, the CD-ROM disc (cd.S): 3 flags (CMOS 46h: bit 0 a disc chosen), 6-7 the CRC-16 of its name, 8-11 its size in
#      2048-byte sectors (CMOS 47h-4Ch), 12 = 1 when the disc menu wrote it (flash_nv.v; BIOS builds before it skip type 3)
#   type 4, the disk in floppy drive A: (floppy.S): 3 flags (CMOS 4Dh: bit 0 a disk chosen), 6-7 the CRC-16 of its name (CMOS
#      44h-45h), 12 = 1 when the menu wrote it (BIOS builds before it skip type 4)
# The disc menu changes discs after the boot, when the port is locked: nv_arm gives flash_nv the next free slot (in
# the block of the newest record, below 254) and sequence number before the lock, and flash_nv writes the menu's type 3
# records there itself.
# The newest valid record of each type (by sequence number) counts. A save appends to the block of the newest record of
# any type; when the block is full the other one is erased and takes it, after the other types' newest records (so none
# is lost) - the newest record is never erased. A record cut short fails its
# CRC, so the one before it counts and its slot is skipped.

        .set P_NV,      0x888E
        .set NVC_KEY,   0xA100          # unlock: four keys in a row
        .set NVC_ADRL,  0xA200          # address bits 7-0
        .set NVC_ADRH,  0xA300          # address bits 11-8 and the block (bit 4)
        .set NVC_READ,  0xA400          # open a read / program, erase the block (needs unlocking)
        .set NVC_PROG,  0xA500
        .set NVC_ERASE, 0xA600
        .set NVC_BYTE,  0xA700          # one byte in / out
        .set NVC_END,   0xA800          # close the transfer (a program starts now)
        .set NVC_LOCK,  0xA900          # locked until the next reset
        .set NV_OPEN,   0x02            # (AH bits)
        .set NV_ERR,    0x04

        .set NV_BUF,    E_TMP + 0x40    # one record read
        .set NV_REC,    E_TMP + 0x50    # the newest valid record
        .set NV_NEW,    E_TMP + 0x60    # the record being saved
        .set NV_BEST,   E_TMP + 0x70    # word: the newest record's address (bit 12 block, 11-4 slot); FFFFh none
        .set NV_FREE0,  E_TMP + 0x72    # word: the slot after the last used one, block 0 / block 1
        .set NV_FREE1,  E_TMP + 0x74
        .set NV_TRIES,  E_TMP + 0x76    # byte
        .set NV_ADDR,   E_TMP + 0x78    # word
        .set NV_PREC,   E_TMP + 0x80    # the newest valid display position record (type 2)
        .set NV_PBEST,  E_TMP + 0x90    # word: its address, FFFFh none
        .set NV_SRC,    E_TMP + 0x92    # word: the record nv_write writes
        .set NV_CREC,   E_TMP + 0xA0    # the newest valid CD-ROM disc record (type 3)
        .set NV_CBEST,  E_TMP + 0xB0    # word: its address, FFFFh none
        .set NV_FREC,   E_TMP + 0xC0    # the newest valid floppy disk record (type 4)
        .set NV_FBEST,  E_TMP + 0xD0    # word: its address, FFFFh none

# CF = no settings flash in this bitstream
nv_present:
        push    ax
        push    dx
        mov     dx, P_NV
        in      ax, dx
        and     ah, 0xF0
        cmp     ah, 0x50
        pop     dx
        pop     ax
        je      1f
        stc
1:      ret

# wait until the controller is idle; AX = status + data; CF = timeout (about 5 s; the slowest erase takes 2.6 s)
nv_wait:
        push    ecx
        push    edx
        push    ds
        push    0x40
        pop     ds
        mov     ecx, 0x4000000
        mov     edx, ds:[B_TICKS]
        push    edx
1:      mov     dx, P_NV
        in      ax, dx
        test    ah, 0x01
        jz      3f
        pop     edx
        push    edx
        sub     edx, ds:[B_TICKS]
        neg     edx
        cmp     edx, 91
        ja      2f
        dec     ecx
        jnz     1b
2:      pop     edx
        stc
        jmp     4f
3:      pop     edx
        clc
4:      pop     ds
        pop     edx
        pop     ecx
        ret
# command AX, then wait
nv_cmd: push    dx
        mov     dx, P_NV
        out     dx, ax
        pop     dx
        jmp     nv_wait
nv_unlock:
        push    si
        push    cx
        mov     si, offset nv_keys
        mov     cx, 4
1:      mov     al, cs:[si]
        mov     ah, NVC_KEY >> 8
        call    nv_cmd
        inc     si
        loop    1b
        pop     cx
        pop     si
        ret
# address AX, then the command BX
nv_op:  push    ax
        mov     ah, NVC_ADRL >> 8
        call    nv_cmd
        pop     ax
        push    ax
        mov     al, ah
        mov     ah, NVC_ADRH >> 8
        call    nv_cmd
        mov     ax, bx
        call    nv_cmd
        pop     ax
        ret
nv_end: mov     ax, NVC_END
        jmp     nv_cmd

# 16 bytes of the open read -> NV_BUF (DS = ES = EBDA); AL = AND of all of them (FFh: blank)
nv_rd16:
        push    cx
        mov     di, NV_BUF
        mov     cx, 16
        mov     bl, 0xFF
1:      mov     ax, NVC_BYTE
        call    nv_cmd
        jc      2f
        and     bl, al
        stosb
        loop    1b
        mov     al, bl
        clc
2:      pop     cx
        ret
# AX <- CRC-16 of the 14 bytes at DS:SI
nv_crc: push    bx
        push    cx
        push    si
        mov     ax, 0xFFFF
        mov     bl, 14
1:      xor     ah, [si]
        inc     si
        mov     cx, 8
2:      add     ax, ax
        jnc     3f
        xor     ax, 0x1021
3:      loop    2b
        dec     bl
        jnz     1b
        pop     si
        pop     cx
        pop     bx
        ret

# read both blocks: NV_BEST / NV_REC, NV_FREE0 / 1. CF = the controller does not answer
nv_scan:
        push    ds
        pop     es
        cld
        mov     word ptr ds:[NV_BEST], 0xFFFF
        mov     word ptr ds:[NV_PBEST], 0xFFFF
        mov     word ptr ds:[NV_CBEST], 0xFFFF
        mov     word ptr ds:[NV_FBEST], 0xFFFF
        call    nv_unlock
        jc      9f
        xor     bp, bp                          # the block
1:      mov     ax, bp
        shl     ax, 12
        mov     bx, NVC_READ
        call    nv_op
        jc      9f
        xor     cx, cx                          # the slot
        xor     dx, dx                          # the slot after the last used one
2:      call    nv_rd16
        jc      9f
        cmp     al, 0xFF
        je      5f
        mov     dx, cx
        inc     dx
        mov     si, NV_BUF
        cmp     word ptr ds:[si], 0x5356        # 'VS', a type we know, CRC
        jne     5f
        mov     bx, NV_BEST                     # BX / DI: where the newest of its type is kept
        mov     di, NV_REC
        cmp     byte ptr ds:[si + 2], 1
        je      6f
        mov     bx, NV_PBEST
        mov     di, NV_PREC
        cmp     byte ptr ds:[si + 2], 2
        je      6f
        mov     bx, NV_CBEST
        mov     di, NV_CREC
        cmp     byte ptr ds:[si + 2], 3
        je      6f
        mov     bx, NV_FBEST
        mov     di, NV_FREC
        cmp     byte ptr ds:[si + 2], 4
        jne     5f
6:      call    nv_crc
        cmp     ax, ds:[si + 14]
        jne     5f
        cmp     word ptr ds:[bx], 0xFFFF
        je      3f
        mov     ax, ds:[si + 4]                 # newer? (16-bit numbers that may wrap)
        sub     ax, ds:[di + 4]
        js      5f
3:      push    cx
        mov     cx, 8
        rep movsw
        pop     cx
        mov     ax, cx
        shl     ax, 4
        mov     si, bp
        shl     si, 12
        or      ax, si
        mov     ds:[bx], ax
5:      inc     cx
        cmp     cx, 256
        jb      2b
        mov     di, bp
        shl     di, 1
        mov     ds:[NV_FREE0 + di], dx
        call    nv_end
        inc     bp
        cmp     bp, 2
        jb      1b
        call    nv_relock
        clc
        ret
9:      call    nv_relock
        stc
        ret
nv_relock:
        mov     ax, NVC_KEY                     # (a wrong key locks)
        jmp     nv_cmd

# the newest record -> NV_REC. CF = none
nv_load:
        call    nv_present
        jc      1f
        call    nv_scan
        jc      1f
        cmp     word ptr ds:[NV_BEST], 0xFFFF
        je      2f
        clc
1:      ret
2:      stc
        ret

# save a settings record: NV_NEW bytes 6-11 are set, the rest comes from E_SETTINGS. CF = failed
nv_save:
        call    nv_scan
        jc      nv_fail
        mov     byte ptr ds:[NV_NEW + 2], 1
        mov     al, ds:[E_SETTINGS + 2]
        mov     ds:[NV_NEW + 3], al
        movzx   ax, byte ptr ds:[E_SETTINGS + 3]
        mov     ds:[NV_NEW + 12], ax
        jmp     nv_put
# save a display position record from E_POS (pos.S). CF = failed
nv_save_pos:
        call    nv_scan
        jc      nv_fail
        call    pos_pack
        jmp     nv_put                          # (step 1 of the CD-ROM work left this out: positions became CD records)
# save a CD-ROM disc record from E_SETTINGS + 6-12 (cd.S). CF = failed
nv_save_cd:
        call    nv_scan
        jc      nv_fail
        mov     byte ptr ds:[NV_NEW + 2], 3
        mov     al, ds:[E_SETTINGS + 6]
        mov     ds:[NV_NEW + 3], al
        mov     eax, ds:[E_SETTINGS + 7]
        mov     ds:[NV_NEW + 6], eax
        mov     ax, ds:[E_SETTINGS + 11]
        mov     ds:[NV_NEW + 10], ax
        mov     word ptr ds:[NV_NEW + 12], 0
        jmp     nv_put
# save a floppy disk record from E_SETTINGS + 4-5, 13 (floppy.S). CF = failed
nv_save_fd:
        call    nv_scan
        jc      nv_fail
        mov     byte ptr ds:[NV_NEW + 2], 4
        mov     al, ds:[E_SETTINGS + 13]
        mov     ds:[NV_NEW + 3], al
        xor     eax, eax
        mov     ds:[NV_NEW + 8], eax
        mov     ds:[NV_NEW + 12], ax
        mov     ax, ds:[E_SETTINGS + 4]
        mov     ds:[NV_NEW + 6], ax
        jmp     nv_put
# NV_NEW (type and contents set): sequence number, CRC, into the block of the newest record of any type
nv_put:
        mov     word ptr ds:[NV_NEW], 0x5356
        mov     word ptr ds:[NV_NEW + 4], 1
        call    nv_newest
        jmp     1f
# AX / DX: the newest record overall (its address; FFFFh none), its sequence number (after nv_scan)
nv_newest:
        mov     ax, 0xFFFF
        xor     bx, bx
7:      mov     si, cs:[nv_types + bx]
        cmp     word ptr ds:[si], 0xFFFF
        je      8f
        mov     si, cs:[nv_types + bx + 2]
        mov     cx, ds:[si + 4]
        cmp     ax, 0xFFFF
        je      71f
        push    cx
        sub     cx, dx                          # newer? (16-bit numbers that may wrap)
        pop     cx
        js      8f
71:     mov     si, cs:[nv_types + bx]
        mov     ax, ds:[si]
        mov     dx, cx
8:      add     bx, 4
        cmp     bx, 16
        jb      7b
        ret
1:      xor     di, di                          # DI = the block to write (0 or 2: the index of NV_FREE)
        cmp     ax, 0xFFFF
        je      6f
        shr     ax, 12
        shl     ax, 1
        mov     di, ax
        inc     dx
        mov     ds:[NV_NEW + 4], dx
6:      mov     si, NV_NEW
        call    nv_crc
        mov     ds:[NV_NEW + 14], ax
        mov     byte ptr ds:[NV_TRIES], 3
2:      mov     ax, ds:[NV_FREE0 + di]
        cmp     ax, 254                         # (room for this one and, after an erase, the other types')
        jb      3f
        xor     di, 2                           # full: erase the other block, start there
        call    nv_unlock
        jc      9f
        mov     ax, di
        shl     ax, 11
        mov     bx, NVC_ERASE
        call    nv_op
        jc      9f
        call    nv_wait
        test    ah, NV_ERR
        jnz     9f
        mov     word ptr ds:[NV_FREE0 + di], 0
        call    nv_carry
        mov     ax, ds:[NV_FREE0 + di]
3:      inc     word ptr ds:[NV_FREE0 + di]     # (used now, whatever happens)
        shl     ax, 4
        mov     bx, di
        shl     bx, 11
        or      ax, bx
        mov     ds:[NV_ADDR], ax
        mov     word ptr ds:[NV_SRC], NV_NEW
        call    nv_write
        jnc     4f
        dec     byte ptr ds:[NV_TRIES]
        jnz     2b
9:      call    nv_relock
nv_fail:
        stc
        ret
4:      call    nv_relock
        clc
        ret
# after an erase: the newest record of each type not being saved into the erased block (DI), if there is one
nv_carry:
        xor     bx, bx
1:      mov     al, bl
        shr     al, 2
        inc     al                              # (type 1 .. 4)
        cmp     al, ds:[NV_NEW + 2]
        je      2f
        mov     si, cs:[nv_types + bx]
        cmp     word ptr ds:[si], 0xFFFF
        je      2f
        mov     si, cs:[nv_types + bx + 2]
        mov     ds:[NV_SRC], si
        mov     ax, ds:[NV_FREE0 + di]
        inc     word ptr ds:[NV_FREE0 + di]
        shl     ax, 4
        push    bx
        mov     bx, di
        shl     bx, 11
        or      ax, bx
        mov     ds:[NV_ADDR], ax
        call    nv_write                        # (a failure loses only that copy: the new record goes on)
        pop     bx
2:      add     bx, 4
        cmp     bx, 16
        jb      1b
        ret
# the record at NV_SRC -> NV_ADDR and compare. CF = it did not take
nv_write:
        push    di
        push    ds
        pop     es
        call    nv_unlock
        jc      9f
        mov     ax, ds:[NV_ADDR]
        mov     bx, NVC_PROG
        call    nv_op
        jc      9f
        mov     si, ds:[NV_SRC]
        mov     cx, 16
1:      mov     al, [si]
        inc     si
        mov     ah, NVC_BYTE >> 8
        call    nv_cmd
        jc      9f
        loop    1b
        call    nv_end
        jc      9f
        test    ah, NV_ERR
        jnz     9f
        call    nv_unlock                       # (a program or erase locks again)
        jc      9f
        mov     ax, ds:[NV_ADDR]
        mov     bx, NVC_READ
        call    nv_op
        jc      9f
        call    nv_rd16
        call    nv_end
        mov     si, ds:[NV_SRC]
        mov     di, NV_BUF
        mov     cx, 8
        repe cmpsw
        jne     9f
        pop     di
        clc
        ret
9:      pop     di
        stc
        ret

# before the lock: the disc menu's records go into the next free slot of the newest record's block, numbered on from
# the newest record (flash_nv commands Bh: slot, block, sequence number high, low; Ch: armed). Nothing when the block
# is full (the next save in Setup moves to the other block).
nv_arm:
        call    nv_present
        jc      9f
        push    ds
        push    es
        pushad
        EBDA_SEG ds
        call    nv_scan
        jc      8f
        call    nv_newest
        xor     di, di
        mov     bx, 1                           # BX = the sequence number
        cmp     ax, 0xFFFF
        je      1f
        shr     ax, 12
        shl     ax, 1
        mov     di, ax
        mov     bx, dx
        inc     bx
1:      mov     ax, ds:[NV_FREE0 + di]
        cmp     ax, 254
        jae     8f
        mov     ah, 0xAB
        call    nv_cmd
        mov     ax, di
        shr     ax, 1
        mov     ah, 0xAB
        call    nv_cmd
        mov     al, bh
        mov     ah, 0xAB
        call    nv_cmd
        mov     al, bl
        mov     ah, 0xAB
        call    nv_cmd
        mov     ax, 0xAC00
        call    nv_cmd
8:      popad
        pop     es
        pop     ds
9:      ret

# before the boot: no access until the next reset
nv_lock:
        call    nv_present
        jc      1f
        mov     ax, NVC_LOCK
        call    nv_cmd
1:      ret

        .section .rodata
nv_keys: .byte  0x56, 0x4E, 0xA9, 0xB1
        .p2align 1
nv_types: .word NV_BEST, NV_REC, NV_PBEST, NV_PREC, NV_CBEST, NV_CREC, NV_FBEST, NV_FREC     # per type: its newest record's address, copy
        .text
