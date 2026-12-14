# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# The CD-ROM disc menu, end to end (sim/sysbios TEST=menutest CARD=menu / menucold, DEFINES=UART_KBD; the cards:
# bios/sys/test/mkcddisk.py, which writes what this program expects into sector 17: 'CDMN', the mode, discs A and B's
# numbers, sizes and tags). Sector 0 loads sectors 1-16 to 0:7E00h and runs them.
# Mode 1 (CARD=menu: Setup chose disc A; the typed keys open the menu after this program's prompt, go one line down to
#   disc B and press Enter; then a restart, +board_reset):
#   1 disc A in the drive        2 its UNIT ATTENTION (from POST's load) once, then READ CAPACITY = A's size
#   3 the menu's change: a TEST UNIT READY gets UNIT ATTENTION (sense key 6) within ~3 s, then is good
#   4 READ CAPACITY = B's size, B's first sector (its tag), the drive's status: disc B
#   then a mark in CMOS 7Eh and a restart (8042 FEh). After it (the mark there):
#   5 disc B in the drive at boot (warm POST: the record flash_nv wrote after the boot, taken over CMOS 46h-4Ch)
#   6 its size and tag through the drive      7 CMOS 46h-4Ch: disc B (its size)
# Mode 2 (CARD=menucold: the flash that run left, +nv_in, a CMOS without a settings block - as after a power-off):
#   5-7 as above.
# The prompt ends in "Setup": the testbench's typed keys wait for that word (code 00 in the keys file).
# Console port 8888h, exit code port 888Ch (0 = PASS, else the check's number).
        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
        .set EXS, 0x1000                # segment: sector 17 (what is expected)
        .set BUF, 0x2000                # segment: a sector read through the drive
        .set MARK, 0x7E                 # CMOS: the restart mark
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
        mov     word ptr [dap + 2], 1   # sector 17 -> 1000:0
        mov     word ptr [dap + 4], 0
        mov     word ptr [dap + 6], EXS
        mov     dword ptr [dap + 8], 17
        mov     ah, 0x42
        mov     dl, 0x80
        lea     si, dap
        int     0x13
        mov     al, 0x10
        jc      fail
        push    EXS
        pop     fs
        cmp     dword ptr fs:[0], 0x4E4D4443    # 'CDMN'
        jne     fail
        mov     dx, 0x3F6               # (no interrupts: polled)
        mov     al, 0x02
        out     dx, al
        call    status
        mov     al, MARK
        call    cmos_rd
        cmp     byte ptr fs:[4], 2
        je      after
        cmp     ah, 0x5A
        je      after
        # ---- mode 1, before the restart
        mov     al, 1                   # 1: disc A
        mov     ah, fs:[5]
        cmp     ah, [cur]
        jne     fail
        call    ready                   # 2: POST's UNIT ATTENTION, A's size
        mov     al, 2
        jc      fail
        mov     ebx, fs:[8]
        call    capacity
        jc      fail
        lea     si, m_prompt            # the keys come now
        call    puts
        push    ds                      # 3: the menu's change within ~3 s (55 ticks)
        push    0x40
        pop     ds
        mov     ebx, ds:[0x6C]
        pop     ds
31:     lea     si, pk_tur
        call    packet
        jnc     32f
        cmp     byte ptr [err], 0x60
        je      33f
32:     push    ds
        push    0x40
        pop     ds
        mov     eax, ds:[0x6C]
        pop     ds
        sub     eax, ebx
        cmp     eax, 55
        mov     al, 3
        jae     fail
        jmp     31b
33:     lea     si, m_ua
        call    puts
        lea     si, pk_tur              # (once)
        call    packet
        mov     al, 3
        jc      fail
        mov     al, 4                   # 4: disc B
        mov     ebx, fs:[12]
        call    capacity
        jc      fail
        mov     bl, fs:[17]
        call    first
        jc      fail
        call    status
        mov     al, 4
        mov     ah, fs:[6]
        cmp     ah, [cur]
        jne     fail
        mov     cx, 0                   # (the flash record: ~2,000 clocks + the program)
34:     in      al, 0x80
        loop    34b
        mov     ax, (0x5A << 8) | MARK
        call    cmos_wr
        lea     si, m_restart
        call    puts
        mov     al, 0xFE                # restart (the board resets everything but the CMOS and the flash)
        out     0x64, al
        cli
        hlt

        # ---- after the restart / after a power-off: disc B
after:  mov     ax, MARK
        call    cmos_wr
        mov     al, 5
        mov     ah, fs:[6]
        cmp     ah, [cur]
        jne     fail
        call    ready
        mov     al, 6
        jc      fail
        mov     ebx, fs:[12]
        call    capacity
        jc      fail
        mov     bl, fs:[17]
        call    first
        jc      fail
        mov     al, 0x46                # 7: CMOS 46h-4Ch: B chosen, its size
        call    cmos_rd
        mov     al, 7
        test    ah, 1
        jz      fail
        xor     ebx, ebx
        mov     cl, 0x4C
71:     mov     al, cl
        call    cmos_rd
        shl     ebx, 8
        mov     bl, ah
        dec     cl
        cmp     cl, 0x49
        jae     71b
        mov     al, 7
        cmp     ebx, fs:[12]
        jne     fail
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
        mov     al, ' '
        call    putc
        mov     al, [cur]
        call    hex8
        call    nl
        pop     ax
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt

# the drive's disc -> [cur] (FFh none)
status: push    eax
        push    dx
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
        mov     byte ptr [cur], 0xFF
        test    eax, 0x20000000
        jz      1f
        shr     eax, 16
        mov     [cur], al
1:      pop     dx
        pop     eax
        ret
# TEST UNIT READY until good (UNIT ATTENTION first), at most 4 tries. CF: not ready
ready:  push    cx
        mov     cx, 4
1:      lea     si, pk_tur
        call    packet
        jnc     2f
        loop    1b
        stc
2:      pop     cx
        ret
# READ CAPACITY = EBX sectors (the last + 1), 2048 bytes each. CF: not
capacity:
        push    eax
        lea     si, pk_cap
        call    packet
        jc      8f
        cmp     word ptr [cnt], 8
        jne     8f
        mov     eax, es:[0]
        bswap   eax
        inc     eax
        cmp     eax, ebx
        jne     8f
        mov     eax, es:[4]
        cmp     eax, 0x00080000
        jne     8f
        pop     eax
        clc
        ret
8:      pop     eax
        stc
        ret
# READ(10) of sector 0: its first block's tag = BL, number 0. CF: not
first:  push    eax
        mov     dword ptr [pk_rd + 2], 0
        lea     si, pk_rd
        call    packet
        jc      8f
        cmp     word ptr [cnt], 2048
        jne     8f
        movzx   eax, bl
        shl     eax, 24
        or      eax, 0x00544443         # 'CDT' + the tag
        cmp     eax, es:[0]
        jne     8f
        cmp     dword ptr es:[4], 0
        jne     8f
        pop     eax
        clc
        ret
8:      pop     eax
        stc
        ret
# CMOS AL -> AH; CMOS AL := AH
cmos_rd:
        out     0x70, al
        push    ax
        in      al, 0x71
        mov     ah, al
        pop     dx
        mov     al, dl
        ret
cmos_wr:
        out     0x70, al
        xchg    al, ah
        out     0x71, al
        xchg    al, ah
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

m_hello:   .asciz "menutest: the CD-ROM disc menu\r\n"
m_stat:    .asciz "port 8898h "
m_prompt:  .asciz "menutest: disc A ready - the menu now, not Setup"
m_ua:      .asciz "\r\nmenutest: UNIT ATTENTION after the menu's change\r\n"
m_restart: .asciz "menutest: disc B in the drive - restart\r\n"
m_pass:    .asciz "menutest: PASS\r\n"
m_fail:    .asciz "menutest: FAIL "
        .p2align 2
pk_tur:  .byte   0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
pk_cap:  .byte   0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
pk_rd:   .byte   0x28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0
dap:     .byte   16, 0
         .word   0, 0, 0
         .long   0, 0
cnt:     .word   0
err:     .byte   0
cur:     .byte   0
