# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# FBHIST.COM: the most common 16-bit pixel values in the linear framebuffer (E0000000h, DDR3 08000000h), for
# looking at what Windows left on the screen after "Restart in MS-DOS mode" (the text mode does not touch that
# memory). Plain DOS only (unreal mode; no EMM386).
#   FBHIST [width height]      default 640 480; the picture at the start of the framebuffer, 2 bytes a pixel
# Prints the 32 most frequent values: count (65535 = that many or more), the 5-6-5 value, and RRGGBB as the scanout
# shows it (the bits repeated: 5-6-5 C618h -> C6C3C6). Also on the debug UART (port 8888h).
#
# Build: as --32 -o fbhist.o fbhist.S && ld -m elf_i386 -Ttext=0x100 --oformat binary -o FBHIST.COM fbhist.o

        .intel_syntax noprefix
        .code16
        .arch i486

        .set LFB, 0xE0000000
        .set CPORT, 0x8888

        .text
        .globl  _start
_start: cld
        mov     si, 0x81                # optional "width height"
        call    getnum
        jc      1f
        mov     [w], ax
        call    getnum
        jc      1f
        mov     [h], ax
1:      smsw    ax
        test    al, 1
        jz      2f
        mov     dx, offset msg_v86
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21
2:      in      al, 0x92
        or      al, 2
        and     al, 0xFE
        out     0x92, al
        call    unreal
        # the counts: 65536 words in two 64 KB segments after ours
        mov     ax, cs
        add     ax, 0x1000
        mov     [seg0], ax
        add     ax, 0x1000
        mov     [seg1], ax
        mov     ax, [seg0]
        call    zero64
        mov     ax, [seg1]
        call    zero64
        movzx   eax, word ptr [w]
        movzx   ebx, word ptr [h]
        mul     ebx
        mov     ecx, eax                # pixels
        mov     esi, LFB
3:      movzx   ebx, word ptr fs:[esi]
        add     esi, 2
        mov     ax, [seg0]              # value v: segment v < 8000h ? seg0 : seg1, offset (v * 2) & FFFFh
        test    bh, 0x80
        jz      4f
        mov     ax, [seg1]
4:      mov     es, ax
        shl     bx, 1
        cmp     word ptr es:[bx], 0xFFFF
        je      5f
        inc     word ptr es:[bx]
5:      dec     ecx
        jnz     3b
        push    cs
        pop     es
        mov     si, offset msg_hdr
        call    puts
        mov     word ptr [nshow], 32
6:      xor     ebx, ebx                # find the largest count (and clear it)
        xor     di, di                  # best count
        xor     edx, edx                # best value
7:      mov     ax, [seg0]
        test    bh, 0x80
        jz      8f
        mov     ax, [seg1]
8:      mov     es, ax
        push    bx
        shl     bx, 1
        mov     ax, es:[bx]
        pop     bx
        cmp     ax, di
        jbe     9f
        mov     di, ax
        mov     edx, ebx
9:      inc     ebx
        cmp     ebx, 0x10000
        jb      7b
        test    di, di
        jz      20f
        mov     bx, dx                  # clear it
        mov     ax, [seg0]
        test    bh, 0x80
        jz      10f
        mov     ax, [seg1]
10:     mov     es, ax
        shl     bx, 1
        mov     word ptr es:[bx], 0
        push    cs
        pop     es
        mov     ax, di                  # count (FFFF = 65535 or more)
        call    dec5
        call    space
        mov     ax, dx                  # 5-6-5
        call    hex16
        call    space
        mov     ax, dx                  # R: bits 15-11, shown as r << 3 | r >> 2
        shr     ax, 11
        call    exp5
        call    hex8
        mov     ax, dx                  # G: bits 10-5
        shr     ax, 5
        and     ax, 0x3F
        mov     bl, al
        shl     al, 2
        shr     bl, 4
        or      al, bl
        call    hex8
        mov     ax, dx                  # B
        and     ax, 0x1F
        call    exp5
        call    hex8
        call    nl
        dec     word ptr [nshow]
        jnz     6b
20:     push    cs
        pop     es
        mov     ax, 0x4C00
        int     0x21

exp5:   mov     bl, al                  # AL (5 bits) -> 8 bits
        shl     al, 3
        shr     bl, 2
        or      al, bl
        ret

zero64: push    es
        mov     es, ax
        xor     di, di
        xor     ax, ax
        mov     cx, 0x8000
        rep     stosw
        pop     es
        ret

# AX := the decimal number at SI (spaces skipped); CF if none
getnum: lodsb
        cmp     al, ' '
        je      getnum
        cmp     al, '0'
        jb      9f
        cmp     al, '9'
        ja      9f
        xor     bx, bx
1:      sub     al, '0'
        movzx   ax, al
        imul    bx, bx, 10
        add     bx, ax
        lodsb
        cmp     al, '0'
        jb      2f
        cmp     al, '9'
        jbe     1b
2:      dec     si
        mov     ax, bx
        clc
        ret
9:      stc
        ret

unreal: pushf
        cli
        mov     ax, cs
        movzx   eax, ax
        shl     eax, 4
        add     eax, offset gdt
        mov     [gdtr + 2], eax
        lgdt    [gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     1f
1:      mov     bx, 8
        mov     fs, bx
        and     al, 0xFE
        mov     cr0, eax
        jmp     2f
2:      xor     ax, ax
        mov     fs, ax
        popf
        ret

puts:   lodsb
        test    al, al
        jz      1f
        call    putc
        jmp     puts
1:      ret

nl:     mov     al, 13
        call    putc
        mov     al, 10
        jmp     putc
space:  mov     al, ' '
        jmp     putc

dec5:   push    ax                      # AX, 5 columns
        push    bx
        push    cx
        push    dx
        mov     bx, 10
        mov     cx, 5
1:      xor     dx, dx
        div     bx
        push    dx
        loop    1b
        mov     cx, 5
        mov     bl, 0                   # leading zeros as spaces
2:      pop     ax
        test    al, al
        jnz     3f
        test    bl, bl
        jnz     3f
        cmp     cx, 1
        je      3f
        mov     al, ' '
        call    putc
        jmp     4f
3:      mov     bl, 1
        add     al, '0'
        call    putc
4:      loop    2b
        pop     dx
        pop     cx
        pop     bx
        pop     ax
        ret

hex16:  xchg    al, ah
        call    hex8
        xchg    al, ah
hex8:   push    ax
        shr     al, 4
        call    hexn
        pop     ax
        push    ax
        and     al, 15
        call    hexn
        pop     ax
        ret
hexn:   add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
putc:   push    ax                      # screen (DOS) and the debug UART
        push    dx
        mov     dx, CPORT
        out     dx, al
        mov     dl, al
        mov     ah, 2
        int     0x21
        pop     dx
        pop     ax
        ret

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF92000000FFFF
gdtr:   .word   15
        .long   0
w:      .word   640
h:      .word   480
seg0:   .word   0
seg1:   .word   0
nshow:  .word   0
msg_v86: .ascii "FBHIST: run it from plain DOS (no EMM386, not in Windows).\r\n$"
msg_hdr: .asciz "count  5-6-5 RRGGBB\r\n"
