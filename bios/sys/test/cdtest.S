# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# CD-ROM drive test disk (sim/sysbios TEST=cdtest CARD=<card>; the cards: bios/sys/test/mkcddisk.py, which also
# writes what this program expects into sectors 17-41). Sector 0 (with the card's partition table at 446) loads
# sectors 1-16 to 0:7E00h and runs them. Checks, each against the expected values:
#   1 the expected values are there        2 the EBDA's CD-ROM counts (state, discs, loaded, too fragmented, *.ISO
#     files found, small clusters)         3 the drive's status (port 8898h: locked, on, disc, its index, sizes)
#   4 the disc table, read back through the port     5 the extents, read back through the port (then the track pool,
#     region 3: CD_AUDIO)
#   6 after POST the port is locked: a table write changes nothing
#   7 the loaded disc through the drive (ATAPI, polled): UNIT ATTENTION first, then READ CAPACITY (its last sector)
#     and READ(10) of every sector, one at a time: each 512-byte block's tag and number
# Console port 8888h, exit code port 888Ch (0 = PASS, else the check's number).
        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
        .set EXS, 0x1000                # segment: sector 17 (the header), 18-25 (the table), 26-41 (the extents),
                                        # 42-57 (the track pool)
        .set BUF, 0x2000                # segment: a sector read through the drive
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     ax, 0x0210              # sectors 1-16 -> 0:7E00
        mov     cx, 0x0002
        mov     dx, 0x0080
        mov     bx, 0x7E00
        int     0x13
        jc      1f
        jmp     stage2
1:      mov     al, 0xEE
        mov     dx, 0x888C
        out     dx, al
        hlt
        .org    446                     # (the partition table: mkcddisk.py)
        .org    510
        .byte   0x55, 0xAA

# ---------------------------------------------------------------- stage 2 at 0:7E00
stage2:
        lea     si, m_hello
        call    puts
        mov     word ptr [dap + 2], 41  # sectors 17-57 -> 1000:0
        mov     word ptr [dap + 4], 0
        mov     word ptr [dap + 6], EXS
        mov     dword ptr [dap + 8], 17
        mov     ah, 0x42
        mov     dl, 0x80
        lea     si, dap
        int     0x13
        mov     al, 1
        jc      fail
        push    EXS
        pop     fs
        cmp     dword ptr fs:[0], 0x58454443    # 'CDEX'
        jne     fail
        # 2: the EBDA
        push    ds
        mov     ax, [0x40E]
        mov     gs, ax
        pop     ds
        lea     si, m_ebda
        call    puts
        xor     bx, bx
21:     mov     al, gs:[0xB8 + bx]
        call    hex8
        mov     al, ' '
        call    putc
        inc     bx
        cmp     bx, 8
        jb      21b
        call    nl
        mov     al, 2
        mov     ah, gs:[0xB8]           # state
        cmp     ah, fs:[28]
        jne     fail
        mov     ah, gs:[0xB9]           # discs
        cmp     ah, fs:[29]
        jne     fail
        mov     ah, gs:[0xBA]           # loaded
        cmp     ah, fs:[30]
        jne     fail
        mov     ah, gs:[0xBF]           # too fragmented
        cmp     ah, fs:[31]
        jne     fail
        mov     bx, gs:[0xBC]           # *.ISO files
        cmp     bx, fs:[32]
        jne     fail
        mov     ah, gs:[0xBB]           # small clusters
        and     ah, 1
        cmp     ah, fs:[34]
        jne     fail
        mov     ah, gs:[0xBB]           # the drive has tracks (CD_AUDIO)
        and     ah, 2
        cmp     ah, fs:[39]
        jne     fail
        mov     ah, gs:[0xFA]           # .cue discs that cannot be loaded
        cmp     ah, fs:[38]
        jne     fail
        # 3: the status
        mov     dx, 0x8898
        in      eax, dx
        push    eax
        lea     si, m_stat
        call    puts
        pop     eax
        push    eax
        call    hex32
        call    nl
        pop     eax
        and     eax, fs:[8]
        cmp     eax, fs:[4]
        mov     al, 3
        jne     fail
        # 4: the table
        mov     eax, 0x10000
        mov     si, 0x200
        mov     cx, fs:[12]
        call    cmp_rgn
        mov     al, 4
        jc      fail
        # 5: the extents
        xor     eax, eax
        mov     si, 0x1200
        mov     cx, fs:[16]
        call    cmp_rgn
        mov     al, 5
        jc      fail
        mov     eax, 0x30000            # the track pool
        mov     si, 0x3200
        mov     cx, fs:[36]
        call    cmp_rgn
        mov     al, 5
        jc      fail
        # 6: locked
        mov     dx, 0x8898
        mov     eax, 0x10000
        out     dx, eax
        add     dx, 4
        in      eax, dx
        mov     ebx, eax
        sub     dx, 4
        mov     eax, 0x10000
        out     dx, eax
        add     dx, 4
        mov     eax, 0x5A5A1234
        out     dx, eax
        sub     dx, 4
        mov     eax, 0x10000
        out     dx, eax
        add     dx, 4
        in      eax, dx
        cmp     eax, ebx
        mov     al, 6
        jne     fail
        # 7: the loaded disc through the drive
        cmp     dword ptr fs:[20], 0
        je      pass
        mov     dx, 0x3F6               # (no interrupts: polled)
        mov     al, 0x02
        out     dx, al
        lea     si, pk_tur              # UNIT ATTENTION once
        call    packet
        mov     al, 7
        jnc     fail
        cmp     byte ptr [err], 0x60
        jne     fail
        lea     si, pk_tur
        call    packet
        mov     al, 7
        jc      fail
        lea     si, pk_cap              # READ CAPACITY: the last sector, 2048
        call    packet
        mov     al, 7
        jc      fail
        cmp     word ptr [cnt], 8
        jne     fail
        mov     eax, es:[0]
        bswap   eax
        inc     eax
        cmp     eax, fs:[20]
        jne     fail
        mov     eax, es:[4]
        cmp     eax, 0x00080000
        jne     fail
        xor     ebp, ebp                # READ(10), each sector
71:     mov     eax, ebp
        bswap   eax
        mov     [pk_rd + 2], eax
        lea     si, pk_rd
        call    packet
        mov     al, 7
        jc      fail
        cmp     word ptr [cnt], 2048
        jne     fail
        xor     di, di
        mov     ebx, ebp
        shl     ebx, 2
72:     mov     eax, fs:[24]
        shl     eax, 24
        or      eax, 0x00544443         # 'CDT' + the tag
        cmp     eax, es:[di]
        jne     73f
        cmp     ebx, es:[di + 4]
        jne     73f
        inc     ebx
        add     di, 512
        cmp     di, 2048
        jb      72b
        inc     ebp
        cmp     ebp, fs:[20]
        jb      71b
        lea     si, m_read
        call    puts
        mov     eax, ebp
        call    hex32
        call    nl
        jmp     pass
73:     lea     si, m_bad
        call    puts
        mov     eax, ebx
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
        mov     al, 7
        jmp     fail
pass:   lea     si, m_pass
        call    puts
        xor     al, al
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt
fail:   push    ax
        lea     si, m_fail
        call    puts
        pop     ax
        push    ax
        call    hex8
        call    nl
        pop     ax
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt

# the port's region / pointer EAX against FS:SI, CX dwords. CF: differs (says where)
cmp_rgn:
        jcxz    3f
        mov     dx, 0x8898
        out     dx, eax
        add     dx, 4
        xor     bx, bx
1:      in      eax, dx
        cmp     eax, fs:[si + bx]
        jne     2f
        add     bx, 4
        loop    1b
3:      clc
        ret
2:      push    eax
        lea     si, m_diff
        call    puts
        mov     ax, bx
        shr     ax, 2
        call    hex16
        mov     al, ' '
        call    putc
        pop     eax
        call    hex32
        call    nl
        stc
        ret

# the packet at DS:SI to the slave (BCL 2048); data in -> BUF:0, [cnt] bytes. CF: CHECK CONDITION ([err]);
# ES = BUF
packet:
        push    BUF
        pop     es
        mov     word ptr [cnt], 0
        mov     byte ptr [err], 0
        call    bsy
        mov     dx, 0x1F6
        mov     al, 0xB0
        out     dx, al
        call    bsy
        mov     dx, 0x1F1
        xor     al, al
        out     dx, al
        mov     dx, 0x1F4
        out     dx, al
        inc     dx
        mov     al, 0x08
        out     dx, al
        mov     dx, 0x1F7
        mov     al, 0xA0
        out     dx, al
        call    bsy
        test    al, 0x08
        jz      8f
        mov     dx, 0x1F0
        mov     cx, 6
        rep outsw
        xor     di, di
1:      call    bsy
        test    al, 0x08
        jz      2f
        mov     dx, 0x1F4
        in      al, dx
        mov     cl, al
        inc     dx
        in      al, dx
        mov     ch, al
        add     [cnt], cx
        shr     cx, 1
        mov     dx, 0x1F0
        rep insw
        jmp     1b
2:      test    al, 0x01
        jz      9f
        mov     dx, 0x1F1
        in      al, dx
        mov     [err], al
8:      stc
9:      ret
# BSY = 0 (after the host's wait) -> AL the status
bsy:    mov     dx, 0x3F6
        in      al, dx
        in      al, dx
        in      al, dx
        in      al, dx
        mov     dx, 0x1F7
1:      in      al, dx
        test    al, 0x80
        jnz     1b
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

m_hello: .asciz "cdtest: the CD-ROM drive\r\n"
m_ebda:  .asciz "EBDA B8h-BFh "
m_stat:  .asciz "port 8898h "
m_diff:  .asciz "differs at dword "
m_read:  .asciz "sectors read "
m_bad:   .asciz "block differs: want, have "
m_pass:  .asciz "cdtest: PASS\r\n"
m_fail:  .asciz "cdtest: FAIL "
        .p2align 2
pk_tur:  .byte   0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
pk_cap:  .byte   0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
pk_rd:   .byte   0x28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0
dap:     .byte   16, 0
         .word   0, 0, 0
         .long   0, 0
cnt:     .word   0
err:     .byte   0
