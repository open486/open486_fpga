# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# CD boot test (sim/sysbios TEST=boottest CARD=<card>; the cards: bios/sys/test/mkcddisk.py, the discs:
# bios/sys/test/mkiso.py). One program for every way it can be started: from the hard disk (the card's sector 0,
# sectors 1-16), or from a disc in the CD-ROM drive - a no-emulation boot image, the boot sector of an emulated floppy
# or of an emulated hard disk (sectors 1-16 of the drive then hold the rest of it). It finds out how it was started
# (DL, INT 13h 4Bh 01h) and compares that with what the card expects (the real hard disk's sector 17: 'CDBT', the
# boot - FFh the hard disk, else the El Torito media type -, the drive number, the emulated geometry, the disc's
# size, the image's sector, load segment and count, the disc's data file). Then, by the kind of boot:
#   no emulation      INT 13h 41h, 48h (2048-byte sectors, the disc's size), 42h of known sectors (2048 bytes each),
#                     42h past the disc's end fails, 80h is still the hard disk
#   floppy emulation  INT 13h 08h (type, geometry, one drive), INT 11h's floppy bit, 02h of known sectors by CHS, a
#                     sector outside the geometry fails, a write fails (write protected), 4Bh 00h ends the emulation:
#                     drive 00h is gone, INT 11h without the floppy, 80h still the hard disk
#   hard disk         INT 13h 08h (the image's geometry, two disks), 02h of known sectors, the real disk is 81h (its
#                     sector 17 is the header) and 80h's sector 17 is the image's; 4Bh 00h: 80h is the real disk again
# Console port 8888h, exit code port 888Ch (0 = PASS, else the check's number).
        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
        .set HDR, 0x1000                # segment: the expected values (the real hard disk's sector 17)
        .set BUF, 0x2000                # segment: sectors read
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        .byte   0xEA                    # jmp 0000:norm (a no-emulation image may start at 07C0:0000)
        .word   norm, 0
norm:   mov     [bootdl], dl
        cmp     dl, 0xE0                # no emulation: all of it is loaded (the catalog's count)
        jae     stage2
        mov     ax, 0x0210              # else sectors 2-17 of the boot drive -> 0:7E00
        mov     cx, 0x0002
        xor     dh, dh
        mov     bx, 0x7E00
        int     0x13
        jnc     stage2
        mov     al, 0xEE
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt
bootdl: .byte   0                       # (in the first sector: the rest is loaded over its file's copy)
        .org    446                     # (a partition table: mkcddisk.py, mkiso.py)
        .org    510
        .byte   0x55, 0xAA

# ---------------------------------------------------------------- stage 2 at 0:7E00
stage2:
        lea     si, m_hello
        call    puts
        mov     al, [bootdl]
        call    hex8
        call    nl
        mov     ax, 0x4B01              # booted from a CD?
        mov     dl, [bootdl]
        lea     si, spec
        int     0x13
        mov     byte ptr [realdl], 0x80
        jc      1f
        mov     al, [bootdl]            # (some BIOSes answer 4Bh after any boot: then for another drive)
        cmp     al, [spec + 2]
        jne     1f
        mov     byte ptr [cdboot], 1
        lea     si, m_spec
        call    puts
        mov     si, offset spec
        mov     cx, 19
11:     lodsb
        call    hex8
        loop    11b
        call    nl
        cmp     byte ptr [spec + 1], 4  # hard disk emulation: the real disk is 81h
        jne     1f
        mov     byte ptr [realdl], 0x81
        # 1: the expected values
1:      push    HDR
        pop     es
        xor     bx, bx
        mov     ax, 0x0201
        mov     cx, 0x0012              # sector 17
        xor     dh, dh
        mov     dl, [realdl]
        int     0x13
        mov     al, 1
        jc      fail
        push    HDR
        pop     fs
        cmp     dword ptr fs:[0], 0x54424443    # 'CDBT'
        jne     fail
        # 2: the kind of boot
        mov     al, 0xFF
        cmp     byte ptr [cdboot], 0
        je      2f
        mov     al, [spec + 1]
2:      push    ax
        lea     si, m_kind
        call    puts
        pop     ax
        push    ax
        call    hex8
        call    nl
        pop     ax
        cmp     al, fs:[4]
        mov     al, 2
        jne     fail
        cmp     byte ptr fs:[4], 0xFF
        je      pass
        # 3: the specification packet
        mov     al, 3
        cmp     byte ptr [spec], 0x13
        jne     fail
        mov     ah, [bootdl]
        cmp     ah, fs:[5]
        jne     fail
        cmp     ah, [spec + 2]
        jne     fail
        mov     ebx, [spec + 4]
        cmp     ebx, fs:[16]
        jne     fail
        mov     bx, [spec + 12]
        cmp     bx, fs:[20]
        jne     fail
        mov     bx, [spec + 14]
        cmp     bx, fs:[22]
        jne     fail
        mov     al, [spec + 1]
        test    al, al
        jz      noemu
        cmp     al, 4
        je      hdemu

# ---------------------------------------------------------------- floppy emulation
floppy:
        mov     ah, 0x08                # 4: parameters
        xor     dl, dl
        push    es
        int     0x13
        pop     es
        mov     al, 4
        jc      fail
        call    regs
        mov     ah, [spec + 1]
        shl     ah, 1
        cmp     bl, ah
        jne     fail
        cmp     ch, 79
        jne     fail
        cmp     dx, 0x0101
        jne     fail
        and     cl, 0x3F
        cmp     cl, fs:[9]
        jne     fail
        int     0x11                    # 5: INT 11h: a floppy
        test    al, 0x01
        mov     al, 5
        jz      fail
        movzx   eax, byte ptr fs:[9]    # 6: cylinder 2, head 1, sector 11: 5 x spt + 10
        imul    eax, eax, 5
        add     eax, 10
        mov     ebp, eax
        mov     ax, 0x0202
        mov     cx, 0x020B
        mov     dx, 0x0100
        call    rd
        mov     al, 6
        jc      fail
        mov     ebx, 0x53504C46         # 'FLPS'
        mov     cx, 2
        call    tags
        mov     al, 6
        jc      fail
        mov     ax, 0x0201              # 7: sector spt + 1
        mov     cl, fs:[9]
        inc     cl
        mov     ch, 0
        xor     dx, dx
        call    rd
        mov     al, 7
        jnc     fail
        push    BUF                     # 8: a write
        pop     es
        xor     bx, bx
        mov     ax, 0x0301
        mov     cx, 0x0001
        xor     dx, dx
        int     0x13
        mov     al, 8
        jnc     fail
        cmp     ah, 0x03
        jne     fail
        mov     ax, 0x4B00              # 9: the emulation ends
        xor     dl, dl
        lea     si, spec
        int     0x13
        mov     al, 9
        jc      fail
        mov     ax, 0x0201
        mov     cx, 0x0001
        xor     dx, dx
        call    rd
        mov     al, 9
        jnc     fail
        int     0x11
        test    al, 0x01
        mov     al, 9
        jnz     fail
        call    hd17                    # 80h: the real disk
        mov     al, 9
        jc      fail
        jmp     pass

# ---------------------------------------------------------------- hard disk emulation
hdemu:
        mov     ah, 0x08                # 4: parameters
        mov     dl, 0x80
        push    es
        int     0x13
        pop     es
        mov     al, 4
        jc      fail
        call    regs
        cmp     dl, 2
        jne     fail
        inc     dh
        cmp     dh, fs:[8]
        jne     fail
        mov     al, cl
        and     al, 0x3F
        cmp     al, fs:[9]
        mov     al, 4
        jne     fail
        shr     cl, 6
        xchg    cl, ch
        inc     cx
        cmp     cx, fs:[6]
        jne     fail
        movzx   eax, byte ptr fs:[9]    # 5: cylinder 0, head 3, sector 5: 3 x spt + 4
        imul    eax, eax, 3
        add     eax, 4
        mov     ebp, eax
        mov     ax, 0x0202
        mov     cx, 0x0005
        mov     dx, 0x0380
        call    rd
        mov     al, 5
        jc      fail
        mov     ebx, 0x53494448         # 'HDIS'
        mov     cx, 2
        call    tags
        mov     al, 5
        jc      fail
        mov     ax, 0x0201              # 6: 80h's sector 17 is the image's
        mov     cx, 0x0012
        mov     dx, 0x0080
        mov     ebp, 17
        call    rd
        mov     al, 6
        jc      fail
        mov     ebx, 0x53494448
        mov     cx, 1
        call    tags
        mov     al, 6
        jc      fail
        mov     ax, 0x4B00              # 7: the emulation ends: 80h the real disk, no 81h
        mov     dl, 0x80
        lea     si, spec
        int     0x13
        mov     al, 7
        jc      fail
        call    hd17
        mov     al, 7
        jc      fail
        mov     ax, 0x0201
        mov     cx, 0x0012
        mov     dx, 0x0081
        call    rd
        mov     al, 7
        jnc     fail
        jmp     pass

# ---------------------------------------------------------------- no emulation
noemu:
        mov     ah, 0x41                # 4: extensions
        mov     bx, 0x55AA
        mov     dl, 0xE0
        int     0x13
        mov     al, 4
        jc      fail
        cmp     bx, 0xAA55
        jne     fail
        test    cl, 0x01
        jz      fail
        mov     word ptr [dpt], 0x1E    # 5: parameters
        mov     ah, 0x48
        mov     dl, 0xE0
        lea     si, dpt
        int     0x13
        mov     al, 5
        jc      fail
        lea     si, m_dpt
        call    puts
        mov     si, offset dpt
        mov     cx, 30
51:     lodsb
        call    hex8
        loop    51b
        call    nl
        mov     al, 5
        cmp     word ptr [dpt + 24], 2048
        jne     fail
        mov     ebx, [dpt + 16]
        cmp     ebx, fs:[12]
        jne     fail
        cmp     dword ptr [dpt + 20], 0
        jne     fail
        mov     ebp, fs:[24]            # 6: two sectors of the data file (its second and third)
        inc     ebp
        mov     cx, 2
        call    xrd
        mov     al, 6
        jc      fail
        cmp     word ptr [dap + 2], 2
        jne     fail
        mov     ebx, 0x444F5349         # 'ISOD'
        mov     cx, 8
        call    tags2k
        mov     al, 6
        jc      fail
        mov     ebp, fs:[12]            # 7: across the disc's end
        dec     ebp
        mov     cx, 2
        call    xrd
        mov     al, 7
        jnc     fail
        mov     ah, 0x08                # 8: 80h is still the only hard disk
        mov     dl, 0x80
        push    es
        int     0x13
        pop     es
        mov     al, 8
        jc      fail
        cmp     dl, 1
        jne     fail
        call    hd17
        mov     al, 8
        jc      fail
        jmp     pass

# ---------------------------------------------------------------- helpers
# INT 13h AX at CX / DX -> BUF:0 (CF as it returns)
rd:     push    es
        push    BUF
        pop     es
        xor     bx, bx
        int     0x13
        pop     es
        ret
# INT 13h 42h on E0h: CX sectors from EBP -> BUF:0 (CF as it returns)
xrd:    mov     word ptr [dap + 2], cx
        mov     word ptr [dap + 4], 0
        mov     word ptr [dap + 6], BUF
        mov     [dap + 8], ebp
        mov     dword ptr [dap + 12], 0
        mov     ah, 0x42
        mov     dl, 0xE0
        lea     si, dap
        int     0x13
        ret
# 80h's sector 17 is the header (the real disk). CF: no
hd17:   mov     ax, 0x0201
        mov     cx, 0x0012
        mov     dx, 0x0080
        call    rd
        jc      9f
        push    es
        push    BUF
        pop     es
        cmp     dword ptr es:[0], 0x54424443
        pop     es
        je      9f
        stc
9:      ret
# BUF holds CX 512-byte sectors tagged EBX, numbered from EBP. CF: one is not (says which)
tags:   push    es
        push    BUF
        pop     es
        xor     di, di
1:      cmp     es:[di], ebx
        jne     8f
        cmp     es:[di + 4], ebp
        jne     8f
        inc     ebp
        add     di, 512
        loop    1b
        pop     es
        clc
        ret
8:
tagbad: lea     si, m_tag
        call    puts
        mov     eax, es:[di]
        call    hex32
        mov     al, ' '
        call    putc
        mov     eax, es:[di + 4]
        call    hex32
        mov     al, ' '
        call    putc
        mov     eax, ebp
        call    hex32
        call    nl
        pop     es
        stc
        ret
# BUF holds CX 512-byte blocks of disc sectors from EBP: tag EBX, the sector, the block in it
tags2k: push    es
        push    BUF
        pop     es
        xor     di, di
        xor     edx, edx
1:      cmp     es:[di], ebx
        jne     8f
        cmp     es:[di + 4], ebp
        jne     8f
        cmp     es:[di + 8], edx
        jne     8f
        inc     edx
        cmp     dl, 4
        jb      2f
        xor     edx, edx
        inc     ebp
2:      add     di, 512
        loop    1b
        pop     es
        clc
        ret
8:      jmp     tagbad

# BX CX DX on the console (INT 13h 08h's answer)
regs:   pushad
        lea     si, m_regs
        call    puts
        mov     ax, bx
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, cx
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, dx
        call    hex16
        call    nl
        popad
        ret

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
hexd:   push    ax
        and     al, 15
        add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      call    putc
        pop     ax
        ret

m_hello: .asciz "boottest: DL="
m_spec:  .asciz "4Bh "
m_kind:  .asciz "boot "
m_regs:  .asciz "08h BX CX DX "
m_dpt:   .asciz "48h "
m_tag:   .asciz "sector differs: have, want "
m_pass:  .asciz "boottest: PASS\r\n"
m_fail:  .asciz "boottest: FAIL "
realdl:  .byte   0
cdboot:  .byte   0
         .p2align 2
spec:    .space  20
dap:     .byte   16, 0
         .word   0, 0, 0
         .long   0, 0
dpt:     .space  32
