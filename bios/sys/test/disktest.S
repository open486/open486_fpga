# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# INT 13h test disk (QEMU and the sim/sysbios simulation). Sector 0 loads sectors 1-4 (this
# file's second part) to 0:7E00h with AH=02h and runs them. Sectors from LBA 32 on hold their
# own LBA in the first dword (from LBA 32) and (LBA * 7 + i) & FFh in byte i >= 4 (bios/sys/test/mkdisk.py). The test: AH=08h geometry, AH=41h, CHS reads of 1..127 sectors
# across track / head boundaries with odd buffer offsets, AH=42h, AH=03h write + read back,
# AH=48h, and reports on the console port 8888h; exit code (port 888Ch): 0 = PASS.

        .intel_syntax noprefix
        .code16
        .arch i486
        .text
        .globl _start
_start:
        cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7C00
        sti
        mov     ax, 0x0210              # sectors 1-16 -> 0:7E00 (right after this one)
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
        .org    510
        .byte   0x55, 0xAA

# ---------------------------------------------------------------- stage 2 at 0:7E00
stage2:
        lea     si, m_hello
        call    puts
        # geometry
        mov     ah, 0x08
        mov     dl, 0x80
        int     0x13
        mov     al, 1
        jc      fail
        movzx   ax, dh
        inc     ax
        mov     [heads], ax
        mov     ax, cx
        and     ax, 0x3F
        mov     [spt], ax
        lea     si, m_geo
        call    puts
        mov     ax, [heads]
        call    hex16
        mov     ax, [spt]
        call    hex16
        call    nl
        # extensions present?
        mov     ah, 0x41
        mov     bx, 0x55AA
        mov     dl, 0x80
        int     0x13
        mov     al, 2
        jc      fail
        cmp     bx, 0xAA55
        jne     fail
        # CHS reads: { LBA, count, buffer offset }
        lea     di, tests
3:      mov     eax, [di]
        test    eax, eax
        jz      4f
        mov     [lba], eax
        mov     ax, [di + 4]
        mov     [cnt], ax
        mov     ax, [di + 6]
        mov     [off], ax
        push    di
        call    chs_read
        pop     di
        mov     al, 3
        jc      fail
        push    di
        call    verify
        pop     di
        mov     al, 4
        jc      fail
        add     di, 8
        jmp     3b
4:      # AH=42h: 100 sectors from LBA 500 to 3000:0001
        mov     dword ptr [lba], 500
        mov     word ptr [cnt], 100
        mov     word ptr [off], 1
        mov     word ptr [dap + 2], 100
        mov     word ptr [dap + 4], 1
        mov     word ptr [dap + 6], 0x3000
        mov     dword ptr [dap + 8], 500
        mov     ah, 0x42
        mov     dl, 0x80
        lea     si, dap
        int     0x13
        mov     al, 5
        jc      fail
        call    verify
        mov     al, 6
        jc      fail
        # AH=03h: write LBA 9 with a new pattern, read it back
        mov     ax, 0x3000
        mov     es, ax
        xor     di, di
        mov     cx, 512
5:      mov     al, cl
        xor     al, 0xA5
        stosb
        loop    5b
        mov     eax, 40
        call    lba_chs
        mov     ax, 0x0301
        xor     bx, bx
        int     0x13
        mov     al, 7
        jc      fail
        mov     ax, 0x4000
        mov     es, ax
        mov     eax, 40
        call    lba_chs
        mov     ax, 0x0201
        xor     bx, bx
        int     0x13
        mov     al, 8
        jc      fail
        push    ds
        mov     ax, 0x3000
        mov     ds, ax
        xor     si, si
        xor     di, di
        mov     cx, 256
        repe cmpsw
        pop     ds
        mov     al, 9
        jne     fail
        # AH=48h
        mov     word ptr [buf48], 0x1E
        mov     ah, 0x48
        mov     dl, 0x80
        lea     si, buf48
        int     0x13
        mov     al, 10
        jc      fail
        lea     si, m_size
        call    puts
        mov     ax, [buf48 + 18]
        call    hex16
        mov     ax, [buf48 + 16]
        call    hex16
        call    nl
        call    sys_tests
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
        call    hex16
        call    nl
        pop     ax
        mov     dx, 0x888C
        out     dx, al
        cli
        hlt

# EAX = LBA -> CX, DH for AH=02h/03h (DL = 80h)
lba_chs:
        xor     edx, edx
        movzx   ebx, word ptr [spt]
        div     ebx
        inc     dx
        mov     cx, dx                  # sector
        xor     edx, edx
        movzx   ebx, word ptr [heads]
        div     ebx                     # AX = cylinder, DX = head
        mov     dh, dl
        mov     dl, 0x80
        mov     ch, al
        shl     ah, 6
        or      cl, ah
        ret

# [lba], [cnt], [off]: read with AH=02h in pieces that stay inside one track
chs_read:
        mov     eax, [lba]
        mov     [cur], eax
        mov     cx, [cnt]
        mov     [left], cx
        mov     ax, 0x3000
        mov     [seg], ax
        mov     ax, [off]
        mov     [bufo], ax
1:      cmp     word ptr [left], 0
        je      9f
        mov     eax, [cur]
        xor     edx, edx
        movzx   ebx, word ptr [spt]
        div     ebx
        mov     ax, [spt]
        sub     ax, dx                  # sectors to the end of this track
        cmp     ax, [left]
        jbe     2f
        mov     ax, [left]
2:      mov     [n], ax
        mov     eax, [cur]
        call    lba_chs
        mov     es, [seg]
        mov     bx, [bufo]
        mov     al, [n]
        mov     ah, 0x02
        int     0x13
        jc      8f
        movzx   eax, word ptr [n]
        add     [cur], eax
        sub     [left], ax
        shl     ax, 5                   # paragraphs
        add     [seg], ax
        jmp     1b
8:      stc
        ret
9:      clc
        ret

# compare 3000:[off] onwards (one sector per 20h paragraphs) with sectors [lba].. [cnt]:
# dword 0 = LBA, byte i >= 4 = (LBA * 7 + i) & FFh
verify:
        push    ds
        mov     eax, [lba]
        mov     cx, [cnt]
        mov     si, [off]
        mov     bx, 0x3000
1:      mov     ds, bx
        cmp     [si], eax
        jne     8f
        movzx   dx, al
        imul    dx, dx, 7               # DL = base
        mov     di, 4
2:      push    ax
        push    si
        mov     ax, di
        add     al, dl
        add     si, di
        cmp     [si], al
        pop     si
        pop     ax
        jne     8f
        inc     di
        cmp     di, 512
        jb      2b
        add     bx, 0x20
        inc     eax
        loop    1b
        pop     ds
        clc
        ret
8:      pop     ds
        stc
        ret

# ---------------------------------------------------------------- INT 15h / 16h / 1Ah
sys_tests:
        # E820: at least 3 entries; the length of the last one is printed
        xor     ebx, ebx
        xor     bp, bp
1:      mov     eax, 0xE820
        mov     ecx, 20
        mov     edx, 0x534D4150
        push    ds
        pop     es
        lea     di, e820buf
        int     0x15
        jc      7f
        cmp     eax, 0x534D4150
        jne     7f
        inc     bp
        test    ebx, ebx
        jnz     1b
        mov     al, 0x21
        cmp     bp, 3                   # (ours: 4 entries; SeaBIOS: more)
        jb      fail
        jmp     8f
7:      mov     al, 0x20
        jmp     fail
8:
        lea     si, m_e820
        call    puts
        mov     eax, [e820buf + 8]
        shr     eax, 16
        call    hex16
        call    nl
        # 88h, E801h
        mov     ah, 0x88
        int     0x15
        mov     [t88], ax
        mov     ax, 0xE801
        int     0x15
        mov     al, 0x22
        jc      fail
        lea     si, m_e801
        call    puts
        mov     ax, [t88]
        call    hex16
        mov     ax, cx
        call    hex16
        mov     ax, dx
        call    hex16
        call    nl
        # C0h: model byte
        mov     ah, 0xC0
        int     0x15
        mov     al, 0x23
        jc      fail
        cmp     byte ptr es:[bx + 2], 0xFC
        jne     fail
        # 87h: 512 bytes 30000h -> 200000h -> 40000h, compare
        push    ds
        pop     es
        mov     dword ptr [gdt + 0x12], 0x93030000      # source 030000h
        mov     word ptr [gdt + 0x10], 0xFFFF
        mov     dword ptr [gdt + 0x1A], 0x93200000      # dest 200000h
        mov     word ptr [gdt + 0x18], 0xFFFF
        lea     si, gdt
        mov     cx, 256
        mov     ah, 0x87
        int     0x15
        mov     al, 0x24
        jc      fail
        mov     dword ptr [gdt + 0x12], 0x93200000
        mov     dword ptr [gdt + 0x1A], 0x93040000
        lea     si, gdt
        mov     cx, 256
        mov     ah, 0x87
        int     0x15
        mov     al, 0x25
        jc      fail
        push    ds
        mov     ax, 0x3000
        mov     ds, ax
        mov     ax, 0x4000
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, 256
        repe cmpsw
        pop     ds
        mov     al, 0x26
        jne     fail
        # 86h: 110 ms -> 1..4 ticks
        push    ds
        push    0x40
        pop     ds
        mov     ebx, ds:[0x6C]
        pop     ds
        mov     ah, 0x86
        mov     cx, 0x0001
        mov     dx, 0xADB0              # 110000 us
        int     0x15
        mov     al, 0x27
        jc      fail
        push    ds
        push    0x40
        pop     ds
        mov     eax, ds:[0x6C]
        pop     ds
        sub     eax, ebx
        mov     [t88], ax
        mov     al, 0x28
        cmp     word ptr [t88], 1
        jb      fail
        cmp     word ptr [t88], 4
        ja      fail
        # 1Ah: time and date
        mov     ah, 0x02
        int     0x1A
        mov     al, 0x29
        jc      fail
        lea     si, m_time
        call    puts
        mov     ax, cx
        call    hex16
        mov     al, dh
        call    hex8
        call    nl
        # 16h: 05h push, 01h peek, 00h read
        mov     ah, 0x05
        mov     cx, 0x1E61
        int     0x16
        mov     ah, 0x01
        int     0x16
        mov     dx, ax
        mov     al, 0x2A
        jz      fail
        cmp     dx, 0x1E61
        jne     fail
        xor     ah, ah
        int     0x16
        mov     dx, ax
        mov     al, 0x2B
        cmp     dx, 0x1E61
        jne     fail
        mov     ah, 0x01
        int     0x16
        mov     al, 0x2C
        jnz     fail
        # C2h: PS/2 mouse reset, handler, enable, disable (only if INT 11h reports one)
        int     0x11
        test    al, 0x04
        jz      9f
        mov     ax, 0xC205              # 3-byte packets
        mov     bh, 3
        int     0x15
        mov     al, 0x2D
        jc      fail
        mov     ax, 0xC201
        int     0x15
        mov     al, 0x2E
        jc      fail
        push    cs
        pop     es
        lea     bx, mouse_handler
        mov     ax, 0xC207
        int     0x15
        mov     ax, 0xC200
        mov     bh, 1
        int     0x15
        mov     al, 0x2F
        jc      fail
        mov     ax, 0xC200
        mov     bh, 0
        int     0x15
        mov     al, 0x30
        jc      fail
        lea     si, m_mouse
        call    puts
9:      # game port: INT 11h bit 12, INT 15h AH=84h (no pad in the sim: buttons F0, both sticks absent = 0)
        int     0x11
        test    ax, 0x1000
        mov     al, 0x31
        jz      fail
        mov     ah, 0x84
        xor     dx, dx
        int     0x15
        jc      8f
        cmp     al, 0xF0
        mov     al, 0x32
        jne     fail
        mov     ah, 0x84
        mov     dx, 1
        mov     cx, 0x5555
        int     0x15
        jc      7f
        push    dx
        push    cx
        push    bx
        push    ax
        lea     si, m_jpos
        call    puts
        pop     ax
        push    ax
        call    hex16
        mov     ax, bx
        call    hex16
        mov     ax, cx
        call    hex16
        mov     ax, dx
        call    hex16
        call    nl
        pop     ax
        pop     bx
        pop     cx
        pop     dx
        or      ax, bx
        or      ax, cx
        or      ax, dx
        mov     al, 0x34
        jnz     fail
        mov     ah, 0x84
        mov     dx, 2
        int     0x15
        mov     al, 0x35
        jnc     fail
        lea     si, m_joy
        call    puts
        ret
8:      mov     al, 0x36
        jmp     fail
7:      mov     al, 0x33
        jmp     fail

mouse_handler:
        retf

puts:   lodsb
        test    al, al
        jz      1f
        call    putc
        jmp     puts
1:      ret
putc:   push    dx
        mov     dx, 0x8888
        out     dx, al
        push    ax
        push    bx
        mov     ah, 0x0E
        mov     bx, 7
        int     0x10
        pop     bx
        pop     ax
        pop     dx
        ret
nl:     mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc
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

m_hello: .asciz "INT 13h / 15h / 16h / 1Ah test\r\n"
m_geo:   .asciz "heads/spt "
m_size:  .asciz "sectors "
m_pass:  .asciz "PASS\r\n"
m_e820:  .asciz "E820 last entry length (64 KB units) "
m_e801:  .asciz "88h E801h CX DX "
m_time:  .asciz "time "
m_mouse: .asciz "mouse OK\r\n"
m_joy:   .asciz "joystick OK\r\n"
m_jpos:  .asciz "84h DX=1 AX BX CX DX "
m_fail:  .asciz "FAIL "
        .p2align 2
tests:   # LBA, count, buffer offset
        .long   32
        .word   1, 0
        .long   33
        .word   54, 0
        .long   60
        .word   7, 3
        .long   61
        .word   127, 0x10
        .long   1000
        .word   200, 0
        .long   0
dap:     .byte   16, 0
         .word   0, 0, 0
         .long   0, 0
heads:   .word   0
spt:     .word   0
lba:     .long   0
cur:     .long   0
cnt:     .word   0
left:    .word   0
off:     .word   0
bufo:    .word   0
seg:     .word   0
n:       .word   0
buf48:   .space  0x20
t88:     .word   0
e820buf: .space  20
gdt:     .space  48
