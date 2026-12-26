# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Floppy drive A: from images (docs/FLOPPY.md; sim/sysbios TEST=fdtest CARD=<card>, DEFINES with FLOPPY; the cards: FD_CARDS
# in bios/sys/test/mkcddisk.py, which writes what this program expects into the hard disk's sectors 17-25: 'FDEX', then
# the values at H_*, then the table's second half). It is the hard disk's boot sector and the bootable images': sector
# 0 loads sectors 1-16 of the drive it came from. Every image block has 'FDT', the image's tag, its number, and in its last dword
# { tag, number } ^ 5A5A5A5Ah. Checks:
#   1 the expected values are there     2 booted from the expected drive      3 the EBDA's floppy values
#   4 the table's second half           5 equipment word, CMOS 10h            6 INT 13h 15h / 08h, drive 01h
#   7 no disk: 80h; "changed" 06h once (16h does not take it back)            8 every block of the disk
#   9 what cannot be read (cylinder, head, sector, the end, 0 sectors, a buffer over 64 KB)
#   A write (write protected: 03h), read back with the blocks around          B format a track, 18h
#   C the last status (01h)             D the menu's change (typed keys): 06h once, the other disk's blocks, a restart
#   F (15) the floppy controller, if there is one: two tracks by DMA against INT 13h's
#   E after it (or a power-off): the menu's disk in the drive, CMOS 44h-45h / 4Dh
# Console port 8888h, exit code port 888Ch (0 = PASS, else the check's number).
        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
        .set EXS, 0x1000                # segment: sectors 17-25
        .set BUF, 0x2000                # segment: disk blocks
        .set MARK, 0x7E                 # CMOS: the restart mark
        .set H_DRV,  4                  # the drive booted from
        .set H_STAT, 5                  # E_FD_STAT, N, CUR, BAD, TOT (word)
        .set H_N,    6
        .set H_CUR,  7
        .set H_BAD,  8
        .set H_FL,   9                  # bit 0 write protected, bit 1 the menu changes the disk, bit 2 straight to E, bit 3 INT 19h read it
        .set H_TOT,  10
        .set H_TAG,  12
        .set H_FIRST, 13                # the first tagged block
        .set H_TYPE, 14                 # 08h: BL, CH, CL, DH
        .set H_CUR2, 18                 # the menu's disk: its number, tag, name's CRC (word)
        .set H_TAG2, 19
        .set H_CRC2, 20
        .set H_CYL,  24                 # the disk: cylinders (word), heads, sectors, blocks (dword)
        .set H_HEAD, 26
        .set H_SPT,  27
        .set H_SIZE, 28
        .set H_WR,   32                 # where to write 5 blocks (words, FFFFh ends)
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     [bootdrv], dl
        mov     ax, 0x0210              # sectors 1-16 -> 0:7E00
        mov     cx, 0x0002
        xor     dh, dh
        mov     bx, 0x7E00
        int     0x13
        jc      1f
        jmp     stage2
1:      mov     al, 0xEE
        mov     dx, 0x888C
        out     dx, al
        hlt
bootdrv: .byte  0
        .org    446                     # (the partition table: mkcddisk.py)
        .org    510
        .byte   0x55, 0xAA

# ---------------------------------------------------------------- stage 2 at 0:7E00
stage2:
        lea     si, m_hello
        call    puts
        mov     ah, 0x42                # sectors 17-25 -> 1000:0
        mov     dl, 0x80
        lea     si, dap
        int     0x13
        mov     al, 1
        jc      fail
        push    EXS
        pop     fs
        cmp     dword ptr fs:[0], 0x58454446    # 'FDEX'
        jne     fail
        mov     al, 2                   # 2: booted from
        mov     ah, [bootdrv]
        cmp     ah, fs:[H_DRV]
        jne     fail
        test    byte ptr fs:[H_FL], 4
        jnz     after
        mov     al, MARK
        call    cmos_rd
        cmp     ah, 0x5A
        je      after
        # 3: the EBDA
        mov     ax, [0x40E]
        mov     gs, ax
        mov     al, 3
        mov     ah, gs:[0x60]
        cmp     ah, fs:[H_STAT]
        jne     fail
        mov     ah, gs:[0x61]
        cmp     ah, fs:[H_N]
        jne     fail
        mov     ah, gs:[0x62]
        cmp     ah, fs:[H_CUR]
        jne     fail
        mov     ah, gs:[0x66]
        cmp     ah, fs:[H_BAD]
        jne     fail
        mov     bx, gs:[0x64]
        cmp     bx, fs:[H_TOT]
        jne     fail
        # 4: the table's second half
        mov     dx, 0x8898
        mov     eax, 0x10400
        out     dx, eax
        add     dx, 4
        mov     si, 512
        mov     cx, 1024
4:      in      eax, dx
        cmp     eax, fs:[si]
        jne     48f
        add     si, 4
        loop    4b
        jmp     5f
48:     push    eax
        mov     ax, si
        call    hex16
        mov     al, ' '
        call    putc
        pop     eax
        call    hex32
        mov     al, 4
        jmp     fail
        # 5: equipment, CMOS 10h
5:      xor     bx, bx
        cmp     byte ptr fs:[H_STAT], 2
        jne     51f
        mov     bx, 0x4001
51:     int     0x11
        and     al, 0xC1
        cmp     al, bl
        mov     al, 5
        jne     fail
        mov     al, 0x10
        call    cmos_rd
        cmp     ah, bh
        mov     al, 5
        jne     fail
        mov     al, 0x14
        call    cmos_rd
        and     ah, 0xC1
        cmp     ah, bl
        mov     al, 5
        jne     fail
        # 6: the drive
        mov     ah, 0x15
        mov     dl, 0
        int     0x13
        mov     bl, 6
        jc      failb
        cmp     byte ptr fs:[H_STAT], 2
        je      61f
        cmp     ah, 0                   # no drive
        jne     failb
        mov     ah, 0x08
        mov     dl, 0
        int     0x13
        test    dl, dl
        jnz     failb
        mov     ax, 0x0201
        mov     cx, 1
        xor     dx, dx
        call    int13b
        jnc     failb
        jmp     pass
61:     cmp     ah, 0x02
        jne     failb
        mov     ah, 0x08
        mov     dl, 0
        int     0x13
        jc      fail6
        cmp     bl, fs:[H_TYPE]
        jne     fail6
        cmp     ch, fs:[H_TYPE + 1]
        jne     fail6
        cmp     cl, fs:[H_TYPE + 2]
        jne     fail6
        cmp     dh, fs:[H_TYPE + 3]
        jne     fail6
        cmp     dl, 1
        jne     fail6
        mov     al, es:[di + 4]         # (its parameter table: the sectors, 21 has the 18 one's)
        cmp     al, cl
        ja      fail6
        push    0
        pop     es
        mov     ah, 0x15                # drive 01h: none
        mov     dl, 1
        int     0x13
        jc      fail6
        test    ah, ah
        jnz     fail6
        mov     ax, 0x0201
        mov     cx, 1
        mov     dx, 1
        call    int13b
        jnc     fail6
        # 7: no disk / changed
        cmp     byte ptr fs:[H_CUR], 0xFF
        jne     71f
        mov     ax, 0x0201
        mov     cx, 1
        xor     dx, dx
        call    int13b
        jnc     fail7
        cmp     ah, 0x80
        jne     fail7
        jmp     pass
71:     test    byte ptr fs:[H_FL], 8
        jnz     8f                      # (the boot took it)
        call    changed
        jc      fail7
        # 8: every block, 1-7 at a time
8:      lea     si, m_read
        call    puts
        movzx   ebp, byte ptr fs:[H_FIRST]
81:     mov     eax, ebp
        xor     edx, edx
        mov     ebx, 7
        div     ebx
        inc     dx
        mov     ecx, fs:[H_SIZE]
        sub     ecx, ebp
        jbe     9f
        cmp     cx, dx
        jbe     82f
        mov     cx, dx
82:     mov     eax, ebp
        mov     bl, 2
        call    xfer
        jc      fail8
        mov     bl, fs:[H_TAG]
        mov     bh, 'T'
        call    check
        jc      fail8
        add     ebp, ecx
        jmp     81b
        # 9: what cannot be read
9:      lea     si, m_err
        call    puts
        mov     bl, 9
        mov     cl, 1                   # the cylinder after the last
        mov     ax, fs:[H_CYL]
        mov     ch, al
        mov     dx, 0
        mov     ax, 0x0201
        call    int13b
        jnc     failb
        cmp     ah, 0x04
        jne     failb
        mov     cx, 1                   # the head
        mov     dh, fs:[H_HEAD]
        mov     ax, 0x0201
        call    int13b
        jnc     failb
        cmp     ah, 0x04
        jne     failb
        mov     cl, fs:[H_SPT]          # the sector
        inc     cl
        mov     dh, 0
        mov     ax, 0x0201
        call    int13b
        jnc     failb
        cmp     ah, 0x04
        jne     failb
        mov     cx, 0                   # sector 0
        mov     ax, 0x0201
        call    int13b
        jnc     failb
        mov     cx, 1                   # no sectors
        mov     ax, 0x0200
        call    int13b
        jnc     failb
        cmp     ah, 0x01
        jne     failb
        mov     eax, fs:[H_SIZE]        # over the end
        dec     eax
        mov     cx, 2
        mov     bl, 2
        call    xfer
        mov     bl, 9
        jnc     failb
        push    BUF                     # a buffer over its segment's end
        pop     es
        mov     bx, 0xFF00
        mov     ax, 0x0201
        mov     cx, 1
        xor     dx, dx
        int     0x13
        mov     bl, 9
        jnc     failb
        cmp     ah, 0x09
        jne     failb
        # F: the floppy controller (define FDC: fdc.v), where there is one: reset, then two tracks by DMA channel 2 and
        # IRQ 6 as a driver reads them, against INT 13h's
        mov     dx, 0x3F2
        mov     al, 0x1C
        out     dx, al
        in      al, dx
        cmp     al, 0x1C
        jne     100f
        lea     si, m_fdc
        call    puts
        mov     word ptr [0x0E * 4], offset fdc_int
        mov     word ptr [0x0E * 4 + 2], ds
        mov     byte ptr [fdc_irq], 0
        in      al, 0x21                # the BIOS leaves IRQ 6 on (Windows' driver does not turn it on)
        test    al, 0x40
        mov     byte ptr cs:[fdc_step], 7
        jnz     failF
        mov     dx, 0x3F2               # a reset: IRQ 6, four SENSE INTERRUPTs
        mov     al, 0x08
        out     dx, al
        in      al, 0x80
        mov     byte ptr [fdc_irq], 0
        mov     al, 0x1C
        out     dx, al
        call    fdc_wait
        mov     cx, 4
1:      mov     al, 0x08
        call    fdc_out
        call    fdc_in
        call    fdc_in
        loop    1b
        mov     dx, 0x3F7               # the data rate
        mov     al, 3
        cmp     byte ptr fs:[H_SPT], 30
        jae     2f
        mov     al, 0
        cmp     byte ptr fs:[H_SPT], 15
        jae     2f
        mov     al, 2
2:      out     dx, al
        lea     si, fdc_spec
        mov     cx, 3
        call    fdc_cmd
        lea     si, fdc_recal
        mov     cx, 2
        call    fdc_cmd
        call    fdc_wait
        call    fdc_sis
        mov     byte ptr [fdc_cyl], 0
        call    fdc_track
        mov     al, fs:[H_CYL]
        dec     al
        mov     [fdc_cyl], al
        call    fdc_track
        jmp     100f

fdc_int: push   ax
        mov     byte ptr cs:[fdc_irq], 1
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret
fdc_wait:                               # for IRQ 6 (2 s)
        push    cx
        mov     cx, [0x46C]
1:      cmp     byte ptr [fdc_irq], 0
        jne     2f
        mov     ax, [0x46C]
        sub     ax, cx
        cmp     ax, 36
        jb      1b
        mov     byte ptr cs:[fdc_step], 1
        jmp     failF
2:      mov     byte ptr [fdc_irq], 0
        pop     cx
        ret
fdc_rqm: push   cx                      # AH = what the controller must want: 80h a byte, C0h to give one
        xor     cx, cx
        mov     dx, 0x3F4
1:      in      al, dx
        and     al, 0xC0
        cmp     al, ah
        je      2f
        loop    1b
        mov     byte ptr cs:[fdc_step], 2
        jmp     failF
2:      pop     cx
        inc     dx
        ret
fdc_out: push   ax
        mov     ah, 0x80
        call    fdc_rqm
        pop     ax
        out     dx, al
        ret
fdc_in: mov     ah, 0xC0
        call    fdc_rqm
        in      al, dx
        ret
fdc_cmd: lodsb                          # CX bytes at SI
        call    fdc_out
        loop    fdc_cmd
        ret
fdc_sis: mov    al, 0x08                # the seek's end
        call    fdc_out
        call    fdc_in
        test    al, 0xC0
        mov     byte ptr cs:[fdc_step], 3
        jnz     failF
        call    fdc_in
        ret
# cylinder fdc_cyl, head 0: seek, READ DATA into 3000:0, INT 13h into BUF, compare
fdc_track:
        mov     al, 0x0F
        call    fdc_out
        xor     al, al
        call    fdc_out
        mov     al, [fdc_cyl]
        call    fdc_out
        call    fdc_wait
        call    fdc_sis
        mov     al, 0x06                # DMA channel 2: device -> memory, 03:0000
        out     0x0A, al
        out     0x0C, al
        mov     al, 0x46
        out     0x0B, al
        xor     al, al
        out     0x04, al
        out     0x04, al
        mov     al, 3
        out     0x81, al
        movzx   cx, byte ptr fs:[H_SPT]
        shl     cx, 9
        dec     cx
        mov     al, cl
        out     0x05, al
        mov     al, ch
        out     0x05, al
        mov     al, 2
        out     0x0A, al
        mov     al, [fdc_cyl]
        mov     [fdc_rd + 2], al
        mov     al, fs:[H_SPT]
        mov     [fdc_rd + 6], al
        lea     si, fdc_rd
        mov     cx, 9
        call    fdc_cmd
        call    fdc_wait
        call    fdc_in                  # ST0, ST1, ST2: no error
        test    al, 0xC0
        mov     byte ptr cs:[fdc_step], 4
        jnz     failF
        mov     cx, 6
1:      call    fdc_in
        loop    1b
        push    BUF
        pop     es
        xor     bx, bx
        mov     ah, 0x02
        mov     al, fs:[H_SPT]
        mov     ch, [fdc_cyl]
        mov     cl, 1
        xor     dx, dx
        int     0x13
        mov     byte ptr cs:[fdc_step], 5
        jc      failF
        push    ds
        push    0x3000
        pop     ds
        movzx   cx, byte ptr fs:[H_SPT]
        shl     cx, 7
        xor     si, si
        xor     di, di
        cld
        repe cmpsd
        mov     ebp, [si - 4]           # (what the DMA left, what INT 13h read, where: shown when they differ)
        mov     edx, es:[di - 4]
        pop     ds
        je      2f
        pushf
        mov     eax, ebp
        call    hex32
        mov     al, ' '
        call    putc
        mov     eax, edx
        call    hex32
        mov     al, ' '
        call    putc
        mov     ax, si
        call    hex16
        popf
2:
        mov     byte ptr cs:[fdc_step], 6
        jne     failF
        ret
failF:  push    ax
        mov     al, ' '
        call    putc
        mov     al, cs:[fdc_step]
        call    hex8
        pop     ax
        mov     al, 15
        jmp     fail
fdc_step:  .byte 0
fdc_irq:   .byte 0
fdc_cyl:   .byte 0
fdc_spec:  .byte 0x03, 0xDF, 0x02
fdc_recal: .byte 0x07, 0x00
fdc_rd:    .byte 0x46, 0, 0, 0, 1, 2, 0, 0x1B, 0xFF
100:
        # A: write
        lea     si, m_write
        call    puts
        test    byte ptr fs:[H_FL], 1
        jz      101f
        mov     ax, 0x0301
        mov     cx, 1
        xor     dx, dx
        call    int13b
        mov     bl, 10
        jnc     failb
        cmp     ah, 0x03
        jne     failb
        mov     ah, 0x05
        mov     al, fs:[H_SPT]
        mov     cx, 1
        xor     dx, dx
        call    int13b
        mov     bl, 10
        jnc     failb
        cmp     ah, 0x03
        jne     failb
        jmp     120f
101:    mov     di, H_WR
102:    movzx   eax, word ptr fs:[di]
        cmp     ax, 0xFFFF
        je      110f
        mov     cx, 5                   # its blocks as 'FDW'
        mov     bh, 'W'
        call    fill
        mov     bl, 3
        call    xfer
        mov     bl, 10
        jc      failb
        push    BUF                     # the buffer is not read back by itself
        pop     es
        xor     bx, bx
103:    mov     dword ptr es:[bx], 0
        add     bx, 512
        cmp     bx, 7 * 512
        jb      103b
        mov     cx, 5
        mov     bl, 2
        call    xfer
        mov     bl, 10
        jc      failb
        mov     bl, fs:[H_TAG]
        mov     bh, 'W'
        call    check
        jc      failA
        dec     eax                     # the block before, the one after
        mov     cx, 1
        mov     bl, 2
        call    xfer
        mov     bl, fs:[H_TAG]
        mov     bh, 'T'
        call    check
        jc      failA
        add     eax, 6
        mov     bl, 2
        call    xfer
        mov     bl, fs:[H_TAG]
        mov     bh, 'T'                 # (xfer changes BX)
        call    check
        jc      failA
        add     di, 2
        jmp     102b
        # B: format cylinder 1, head 0; 18h
110:    lea     si, m_format
        call    puts
        mov     ah, 0x18
        mov     ch, fs:[H_CYL]
        dec     ch
        mov     cl, fs:[H_SPT]
        mov     dl, 0
        int     0x13
        jc      fail11
        dec     cl                      # (another format)
        mov     ah, 0x18
        int     0x13
        jnc     fail11
        mov     ah, 0x05
        mov     al, fs:[H_SPT]
        mov     cx, 0x0101
        xor     dx, dx
        call    int13b
        jc      fail11
        mov     ah, 0x05
        mov     al, 5                   # (not its sectors)
        mov     cx, 0x0101
        xor     dx, dx
        call    int13b
        jnc     fail11
        cmp     ah, 0x0C
        jne     fail11
        movzx   eax, byte ptr fs:[H_HEAD]
        movzx   ecx, byte ptr fs:[H_SPT]
        mul     cl
        mov     ebp, eax
        push    ecx
        mov     bl, 2
        call    xfer
        pop     ecx
        jc      fail11
        mov     dx, cx
        shl     cx, 7
        xor     di, di
        mov     eax, 0xF6F6F6F6
        repe scasd
        jne     fail11
        mov     eax, ebp                # its neighbours
        dec     eax
        mov     cx, 1
        mov     bl, 2
        call    xfer
        mov     bl, fs:[H_TAG]
        mov     bh, 'T'
        call    check
        jc      fail11
        movzx   edx, dx
        inc     edx
        add     eax, edx
        mov     bl, 2
        call    xfer
        mov     bl, fs:[H_TAG]
        mov     bh, 'T'                 # (xfer changes BX)
        call    check
        jc      fail11
        # C: the last status
120:    mov     cl, fs:[H_SPT]
        inc     cl
        mov     ch, 0
        xor     dx, dx
        mov     ax, 0x0201
        call    int13b
        mov     ah, 0x01
        mov     dl, 0
        int     0x13
        jnc     fail12
        cmp     ah, 0x04
        jne     fail12
        mov     ah, 0
        mov     dl, 0
        int     0x13
        jc      fail12
        mov     ah, 0x01
        mov     dl, 0
        int     0x13
        jc      fail12
        # D: the menu
        test    byte ptr fs:[H_FL], 2
        jz      pass
        lea     si, m_prompt
        call    puts
        mov     ebx, [0x46C]
131:    mov     ah, 0x16
        mov     dl, 0
        int     0x13
        jc      132f
        mov     eax, [0x46C]
        sub     eax, ebx
        cmp     eax, 80
        jb      131b
fail13: mov     bl, 13
        jmp     failb
132:    lea     si, m_chg
        call    puts
        cmp     ah, 0x06
        jne     fail13
        call    changed
        jc      fail13
        movzx   eax, byte ptr fs:[H_FIRST]
        mov     cx, 7
        mov     bl, 2
        call    xfer
        jc      fail13
        mov     bl, fs:[H_TAG2]
        mov     bh, 'T'
        call    check
        jc      fail13
        xor     cx, cx                  # (the flash record)
133:    in      al, 0x80
        loop    133b
        mov     ax, (0x5A << 8) | MARK
        call    cmos_wr
        mov     al, 0xFE                # restart
        out     0x64, al
        cli
        hlt
        # E: after the restart / the power-off
after:  mov     ax, MARK
        call    cmos_wr
        lea     si, m_after
        call    puts
        mov     ax, [0x40E]
        mov     gs, ax
        mov     ah, gs:[0x62]
        cmp     ah, fs:[H_CUR2]
        jne     fail14
        mov     al, 0x4D
        call    cmos_rd
        cmp     ah, 1
        jne     fail14
        mov     al, 0x44
        call    cmos_rd
        cmp     ah, fs:[H_CRC2]
        jne     fail14
        mov     al, 0x45
        call    cmos_rd
        cmp     ah, fs:[H_CRC2 + 1]
        jne     fail14
        call    changed
        jc      fail14
        movzx   eax, byte ptr fs:[H_FIRST]
        mov     cx, 7
        mov     bl, 2
        call    xfer
        jc      fail14
        mov     bl, fs:[H_TAG2]
        mov     bh, 'T'
        call    check
        jc      fail14
pass:   lea     si, m_pass
        call    puts
        xor     al, al
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt
fail6:  mov     bl, 6
        jmp     failb
fail8:  mov     bl, 8
        jmp     failb
fail7:  mov     bl, 7
        jmp     failb
failA:  mov     bl, 10
        jmp     failb
fail11: mov     bl, 11
        jmp     failb
fail12: mov     bl, 12
        jmp     failb
fail14: mov     bl, 14
failb:  mov     al, bl
fail:   push    ax                      # (AH: the last INT 13h's)
        lea     si, m_fail
        call    puts
        pop     ax
        push    ax
        call    hex16
        call    nl
        pop     ax
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt

# "changed": 16h says so twice, a read gets 06h, then it is gone. CF: not so
changed:
        mov     cx, 2
1:      mov     ah, 0x16
        mov     dl, 0
        int     0x13
        jnc     8f
        cmp     ah, 0x06
        jne     8f
        loop    1b
        mov     ax, 0x0201
        mov     cx, 1
        xor     dx, dx
        call    int13b
        jnc     8f
        cmp     ah, 0x06
        jne     8f
        mov     ah, 0x16
        mov     dl, 0
        int     0x13
        jc      8f
        clc
        ret
8:      stc
        ret
# INT 13h with ES:BX = the buffer; keeps BX, ES
int13b: push    es
        push    bx
        push    BUF
        pop     es
        xor     bx, bx
        int     0x13
        pop     bx
        pop     es
        ret
# blocks EAX.. (CX of them) and the buffer: BL = 2 read, 3 write (keeps the registers but BX; ES = BUF). CF: failed
xfer:   push    BUF
        pop     es
        push    eax
        push    ecx
        push    edx
        push    cx
        xor     edx, edx
        movzx   ecx, byte ptr fs:[H_SPT]
        div     ecx
        inc     dx
        push    dx                      # the sector
        xor     edx, edx
        movzx   ecx, byte ptr fs:[H_HEAD]
        div     ecx
        mov     dh, dl
        mov     dl, 0
        pop     cx
        mov     ch, al
        mov     ah, bl
        pop     bx
        mov     al, bl
        push    ax
        xor     bx, bx
        int     0x13
        pop     bx
        jc      1f
        cmp     al, bl                  # (the count)
        je      1f
        stc
1:      pop     edx
        pop     ecx
        pop     eax
        ret
# blocks EAX.. (CX) in the buffer are 'FD', BH, tag BL and their numbers. CF: not. Keeps the registers
check:  pushad
        xor     di, di
1:      mov     edx, eax                # (the last dword)
        push    ebx
        movzx   ebx, bl
        shl     ebx, 24
        or      edx, ebx
        pop     ebx
        xor     edx, 0x5A5A5A5A
        cmp     es:[di + 508], edx
        jne     8f
        cmp     word ptr es:[di], 0x4446
        jne     8f
        cmp     es:[di + 2], bh
        jne     8f
        cmp     es:[di + 3], bl
        jne     8f
        cmp     es:[di + 4], eax
        jne     8f
        inc     eax
        add     di, 512
        loop    1b
        popad
        clc
        ret
8:      push    eax                     # which, and what is there
        lea     si, m_bad
        call    puts
        pop     eax
        call    hex32
        mov     al, ' '
        call    putc
        mov     eax, es:[di]
        call    hex32
        mov     al, ' '
        call    putc
        mov     eax, es:[di + 4]
        call    hex32
        call    nl
        popad
        stc
        ret
# ... made so (the tag: the disk's)
fill:   pushad
        push    BUF
        pop     es
        mov     bl, fs:[H_TAG]
        xor     di, di
1:      mov     word ptr es:[di], 0x4446
        mov     es:[di + 2], bh
        mov     es:[di + 3], bl
        mov     es:[di + 4], eax
        movzx   edx, bl
        shl     edx, 24
        or      edx, eax
        xor     edx, 0x5A5A5A5A
        mov     es:[di + 508], edx
        inc     eax
        add     di, 512
        loop    1b
        popad
        ret
# CMOS AL -> AH; CMOS AL := AH
cmos_rd:
        push    dx
        out     0x70, al
        mov     dl, al
        in      al, 0x71
        mov     ah, al
        mov     al, dl
        pop     dx
        ret
cmos_wr:
        out     0x70, al
        xchg    al, ah
        out     0x71, al
        xchg    al, ah
        ret
puts:   lodsb
        test    al, al
        jz      1f
        call    putc
        jmp     puts
1:      ret
putc:   push    dx
        mov     dx, 0x8888
        out     dx, al
        pop     dx
        ret
nl:     mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc
hex32:  push    eax
        shr     eax, 16
        call    hex16
        pop     eax
hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        shr     al, 4
        call    hexd
        pop     ax
hexd:   and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      jmp     putc

m_hello:   .asciz "fdtest: floppy drive A:\r\n"
m_read:    .asciz "fdtest: read\r\n"
m_err:     .asciz "fdtest: errors\r\n"
m_fdc:     .asciz "fdtest: the controller, IRQ 6, DMA 2\r\n"
m_write:   .asciz "fdtest: write\r\n"
m_format:  .asciz "fdtest: format\r\n"
m_prompt:  .asciz "fdtest: the menu now, not Setup"
m_chg:     .asciz "\r\nfdtest: another disk\r\n"
m_after:   .asciz "fdtest: after the restart\r\n"
m_bad:     .asciz "fdtest: block "
m_pass:    .asciz "fdtest: PASS\r\n"
m_fail:    .asciz "\r\nfdtest: FAIL "
        .p2align 2
dap:     .byte   16, 0
         .word   9, 0, EXS
         .long   17, 0
