# blt_soc.S: the 2D blitter in the whole SoC (sim/pc_soc, ROM=cpu_smoke ROM_SRC=../blt2d/blt_soc.S).
# Protected mode, flat. The CPU writes a pattern to the framebuffer (E0000000h), reads it (so the L1 would hold
# it if the framebuffer were cached), the blitter fills rectangles over it, and the CPU checks every byte of the
# area against what it expects. POST 0xB0 = pass, 0xBF = fail (EBX = the first bad address).
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set FB, 0xE0000000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     al, 0xB1
        out     0x80, al
        # ID
        mov     dx, 0x2A0
        in      eax, dx
        mov     ebx, eax
        shr     eax, 16
        cmp     ax, 0x2D42
        jne     idbad
        # the display on: 640x480x16 (the scanout reads the framebuffer meanwhile)
        mov     bx, 4
        xor     ax, ax
        call    asvga
        mov     bx, 1
        mov     ax, 640
        call    asvga
        mov     bx, 2
        mov     ax, 480
        call    asvga
        mov     bx, 3
        mov     ax, 16
        call    asvga
        mov     bx, 4
        mov     ax, 0x41
        call    asvga
        # the old contents: a pattern in the framebuffer and in the reference copy at 200000h
        mov     edi, FB
        mov     esi, 0x200000
        xor     eax, eax
        mov     ecx, 153600
1:      mov     [edi], eax
        mov     [esi], eax
        add     eax, 0x01030507
        add     edi, 4
        add     esi, 4
        loop    1b
        mov     al, 0xB2
        out     0x80, al
        mov     esi, OFFSET fills + B
3:      cmp     dword ptr [esi], -1
        je      5f
        call    blt_fill
        call    ref_fill
        add     esi, 24
        jmp     3b
5:      mov     al, 0xB3
        out     0x80, al
        # compare all 614400 bytes, dwords
        mov     esi, FB
        mov     edi, 0x200000
        mov     ecx, 153600
        xor     ebp, ebp                # mismatches
6:      mov     eax, [esi]
        cmp     eax, [edi]
        je      7f
        test    ebp, ebp
        jnz     8f
        mov     ebx, esi                # the first bad address
8:      inc     ebp
7:      add     esi, 4
        add     edi, 4
        loop    6b
        test    ebp, ebp
        jnz     bad
        mov     al, 0xB0
        out     0x80, al
        jmp     done
bad:    mov     ecx, 4                  # the first bad address, then the count, on POST (high byte first)
9:      rol     ebx, 8
        mov     al, bl
        out     0x80, al
        loop    9b
        mov     ecx, 4
9:      rol     ebp, 8
        mov     eax, ebp
        out     0x80, al
        loop    9b
idbad:
fail:   mov     al, 0xBF
        out     0x80, al
done:   xor     al, al
        mov     dx, 0x888C
        out     dx, al
7:      hlt
        jmp     7b
asvga:  mov     dx, 0x1CE
        push    ax
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, 0x1CF
        out     dx, ax
        ret

# blt_fill: [esi] dst, [esi+4] pitch, [esi+8] w, [esi+12] h, [esi+16] colour, [esi+20] cmd
blt_fill:
        mov     dx, 0x2A4
        mov     eax, [esi]
        out     dx, eax
        mov     dx, 0x2AC
        mov     eax, [esi+4]
        out     dx, eax
        mov     dx, 0x2B0
        mov     eax, [esi+12]
        shl     eax, 16
        mov     ax, [esi+8]
        out     dx, eax
        mov     dx, 0x2B4
        mov     eax, [esi+16]
        out     dx, eax
        mov     dx, 0x2A0
        mov     eax, [esi+20]
        out     dx, eax
1:      in      eax, dx
        test    al, 1
        jnz     1b
        ret
# ref_fill: the same rectangle into the RAM copy
ref_fill:
        pushad
        mov     edi, [esi]
        add     edi, 0x200000
        mov     edx, [esi+12]           # rows
        mov     eax, [esi+16]
1:      push    edi
        mov     ecx, [esi+8]
        test    byte ptr [esi+20], 4
        jnz     3f
2:      mov     [edi], al
        inc     edi
        loop    2b
        jmp     4f
3:      mov     [edi], ax
        add     edi, 2
        loop    3b
4:      pop     edi
        add     edi, [esi+4]
        dec     edx
        jnz     1b
        popad
        ret

        .p2align 2
fills:  .long   0, 1280, 640, 480, 0x001F, 5                 # BLTTEST's fills: blue screen
        .long   0, 1280, 640, 40, 0xF800, 5                  # red bar
        .long   100*1280+200, 1280, 200, 200, 0x07E0, 5      # green square
        .long   100*1280+680, 1280, 200, 200, 0xFFFF, 5      # white square
        .long   333*1280+202, 1280, 437, 77, 0x8410, 5       # grey
        .long   -1

        .org    0x8100
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
