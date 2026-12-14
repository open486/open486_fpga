# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Hard disk size test disk (sim/sysbios TEST=sizetest CARD=<card>; the cards: bios/sys/test/mksizedisk.py, which
# also writes what this program expects into sectors 17-18). Sector 0 (with the card's partition table at 446)
# loads sectors 1-4 to 0:7E00h and runs them. Checks, each against the expected values:
#   1 the expected values are there        2 INT 13h 48h: total sectors      3 INT 13h 08h: cylinders, heads, sectors
#   4 IDENTIFY from the drive (all 256 words, as tools/mkbootcfg.py builds them for that size)
#   5 CMOS 10h-2Fh and 39h (the disk's CMOS bytes, as mkbootcfg.py builds them)
#   6 READ NATIVE MAX ADDRESS (F8h): the drive's last sector     7 the last sector reads (INT 13h 42h)
#   8 the size port (8894h): CSD read / version 2 / locked bits  9 after POST the port is locked: a write of a
#     new total (mgmt 5) changes nothing (READ NATIVE MAX again)
# Console port 8888h, exit code port 888Ch (0 = PASS, else the check's number).
        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
        .set EXP, 0x9000                # sector 17: 'SZEX', total, cylinders, heads, sectors, port bits, CMOS
        .set EXP_ID, 0x9200             # sector 18: IDENTIFY
        .set ID, 0x9400                 # IDENTIFY as the drive gives it
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        cld
        mov     ax, 0x0204              # sectors 1-4 -> 0:7E00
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
        .org    446                     # (the partition table: mksizedisk.py)
        .org    510
        .byte   0x55, 0xAA

# ---------------------------------------------------------------- stage 2 at 0:7E00
stage2:
        lea     si, m_hello
        call    puts
        mov     ax, 0x0202              # sectors 17-18 (the expected values) -> 0:9000
        mov     cx, 0x0012
        mov     dx, 0x0080
        mov     bx, EXP
        int     0x13
        mov     al, 1
        jc      fail
        cmp     dword ptr [EXP], 0x58455A53     # 'SZEX'
        jne     fail
        # 2: INT 13h 48h
        mov     word ptr [buf48], 0x1E
        mov     ah, 0x48
        mov     dl, 0x80
        lea     si, buf48
        int     0x13
        mov     al, 2
        jc      fail
        lea     si, m_total
        call    puts
        mov     eax, [buf48 + 16]
        call    hex32
        call    nl
        mov     eax, [buf48 + 16]
        cmp     eax, [EXP + 4]
        mov     al, 2
        jne     fail
        cmp     dword ptr [buf48 + 20], 0
        jne     fail
        # 3: INT 13h 08h
        mov     ah, 0x08
        mov     dl, 0x80
        int     0x13
        mov     al, 3
        jc      fail
        movzx   ax, ch                  # cylinders
        movzx   bx, cl
        shr     bx, 6
        shl     bx, 8
        or      ax, bx
        inc     ax
        mov     [cyl], ax
        movzx   ax, dh
        inc     ax
        mov     [hds], ax
        and     cx, 0x3F
        mov     [spt], cx
        lea     si, m_geo
        call    puts
        mov     ax, [cyl]
        call    hex16
        mov     al, '/'
        call    putc
        mov     ax, [hds]
        call    hex16
        mov     al, '/'
        call    putc
        mov     ax, [spt]
        call    hex16
        call    nl
        mov     al, 3
        mov     bx, [cyl]
        cmp     bx, [EXP + 8]
        jne     fail
        mov     bx, [hds]
        cmp     bx, [EXP + 10]
        jne     fail
        mov     bx, [spt]
        cmp     bx, [EXP + 12]
        jne     fail
        # 4: IDENTIFY
        call    ide_bsy
        mov     dx, 0x1F6
        mov     al, 0xA0
        out     dx, al
        mov     dx, 0x1F7
        mov     al, 0xEC
        out     dx, al
        call    ide_bsy
        mov     al, 4
        test    byte ptr [st], 0x08
        jz      fail
        mov     dx, 0x1F0
        mov     di, ID
        mov     cx, 256
        rep insw
        mov     si, ID
        mov     di, EXP_ID
        mov     cx, 256
        repe cmpsw
        je      41f
        lea     si, m_word
        call    puts
        mov     ax, 255
        sub     ax, cx
        call    hex16
        call    nl
        mov     al, 4
        jmp     fail
41:     # 5: CMOS 10h-2Fh, 39h
        mov     bl, 0x10
        mov     si, EXP + 16
5:      mov     al, bl
        out     0x70, al
        in      al, 0x71
        cmp     al, [si]
        jne     51f
        inc     si
        inc     bl
        cmp     bl, 0x30
        jb      5b
        mov     al, 0x39
        out     0x70, al
        in      al, 0x71
        cmp     al, [EXP + 48]
        je      52f
        mov     bl, 0x39
51:     lea     si, m_cmos
        call    puts
        mov     al, bl
        call    hex8
        call    nl
        mov     al, 5
        jmp     fail
52:     # 6: READ NATIVE MAX ADDRESS
        call    native_max
        mov     ebx, [EXP + 4]
        dec     ebx
        cmp     eax, ebx
        mov     al, 6
        jne     fail
        # 7: the last sector (INT 13h 42h)
        mov     eax, [EXP + 4]
        dec     eax
        mov     [dap + 8], eax
        mov     word ptr [dap + 2], 1
        mov     word ptr [dap + 4], 0
        mov     word ptr [dap + 6], 0x3000
        mov     ah, 0x42
        mov     dl, 0x80
        lea     si, dap
        int     0x13
        mov     al, 7
        jc      fail
        # 8: the size port
        mov     dx, 0x8894
        in      eax, dx
        push    eax
        lea     si, m_port
        call    puts
        pop     eax
        push    eax
        call    hex32
        call    nl
        pop     eax
        shr     eax, 29
        cmp     al, [EXP + 14]
        mov     al, 8
        jne     fail
        # 9: locked: a new total through the port changes nothing
        mov     dx, 0x8890
        mov     eax, 5
        out     dx, eax
        mov     dx, 0x8894
        mov     eax, 1000
        out     dx, eax
        call    native_max
        mov     ebx, [EXP + 4]
        dec     ebx
        cmp     eax, ebx
        mov     al, 9
        jne     fail
        lea     si, m_pass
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

# BSY = 0 -> [st]
ide_bsy:
        mov     dx, 0x1F7
1:      in      al, dx
        test    al, 0x80
        jnz     1b
        mov     [st], al
        ret
# READ NATIVE MAX ADDRESS (LBA28) -> EAX
native_max:
        call    ide_bsy
        mov     dx, 0x1F6
        mov     al, 0xE0
        out     dx, al
        mov     dx, 0x1F7
        mov     al, 0xF8
        out     dx, al
        call    ide_bsy
        mov     dx, 0x1F6
        in      al, dx
        and     al, 0x0F
        movzx   eax, al
        mov     dx, 0x1F5
        mov     cx, 3
1:      shl     eax, 8
        in      al, dx
        dec     dx
        loop    1b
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

m_hello: .asciz "sizetest: the hard disk's size\r\n"
m_total: .asciz "INT 13h 48h sectors "
m_geo:   .asciz "INT 13h 08h C/H/S "
m_word:  .asciz "IDENTIFY differs at word "
m_cmos:  .asciz "CMOS differs at "
m_port:  .asciz "port 8894h "
m_pass:  .asciz "sizetest: PASS\r\n"
m_fail:  .asciz "sizetest: FAIL "
        .p2align 2
dap:     .byte   16, 0
         .word   0, 0, 0
         .long   0, 0
cyl:     .word   0
hds:     .word   0
spt:     .word   0
st:      .byte   0
         .p2align 2
buf48:   .space  0x20
