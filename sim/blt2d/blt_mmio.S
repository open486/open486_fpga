# blt_mmio.S: the 2D blitter in the whole SoC, programmed through its memory-mapped registers (E0FFF000h) (sim/pc_soc, ROM=cpu_smoke ROM_SRC=../blt2d/blt_soc.S).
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
        mov     eax, ds:[0xE0FFF000]            # ID / STATUS, memory mapped
        mov     ebx, eax
        shr     eax, 16
        cmp     ax, 0x2D42
        jne     idbad
        # pattern: 64 KB of the framebuffer, and a copy in RAM (the expected picture) at 100000h
        mov     edi, FB
        mov     esi, 0x100000
        xor     eax, eax
        mov     ecx, 16384
1:      mov     [edi], eax
        mov     [esi], eax
        add     eax, 0x01030507
        add     edi, 4
        add     esi, 4
        loop    1b
        # read it all back once (would fill the L1 with framebuffer lines)
        mov     esi, FB
        mov     ecx, 16384
        xor     edx, edx
2:      add     edx, [esi]
        add     esi, 4
        loop    2b
        mov     al, 0xB2
        out     0x80, al
        # fills: (dst, pitch, w, h, colour, cmd) - the same into the RAM copy by the CPU
        mov     esi, OFFSET fills + B
3:      cmp     dword ptr [esi], -1
        je      5f
        call    blt_fill
        call    ref_fill
        add     esi, 24
        jmp     3b
5:      mov     al, 0xB3
        out     0x80, al
        # compare
        mov     esi, FB
        mov     edi, 0x100000
        mov     ecx, 65536
6:      mov     al, [esi]
        cmp     al, [edi]
        jne     bad
        inc     esi
        inc     edi
        loop    6b
        mov     al, 0xB0
        out     0x80, al
        jmp     done
idbad:  mov     ecx, 4                  # the value read, byte by byte (high first) on POST
8:      rol     ebx, 8
        mov     al, bl
        out     0x80, al
        loop    8b
        jmp     fail
bad:    mov     ebx, esi
fail:   mov     al, 0xBF
        out     0x80, al
done:   xor     al, al
        mov     dx, 0x888C
        out     dx, al
7:      hlt
        jmp     7b

blt_fill:                               # (the registers memory mapped at E0FFF000h)
        mov     eax, [esi]
        mov     ds:[0xE0FFF004], eax
        mov     eax, [esi+4]
        mov     ds:[0xE0FFF00C], eax
        mov     eax, [esi+12]
        shl     eax, 16
        mov     ax, [esi+8]
        mov     ds:[0xE0FFF010], eax
        mov     eax, [esi+16]
        mov     ds:[0xE0FFF014], eax
        mov     eax, [esi+20]
        mov     ds:[0xE0FFF000], eax
1:      mov     eax, ds:[0xE0FFF000]
        test    al, 1
        jnz     1b
        ret
# ref_fill: the same rectangle into the RAM copy
ref_fill:
        pushad
        mov     edi, [esi]
        add     edi, 0x100000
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
fills:  .long   0x0000, 1280, 640, 4, 0xF81F, 5         # 16 bpp, whole rows
        .long   0x1403, 256, 7, 9, 0x00AB, 1            # 8 bpp, odd start / width
        .long   0x2002, 320, 1, 5, 0x1234, 5            # one 16-bit pixel per row
        .long   0x3001, 100, 2, 3, 0x00CD, 1            # inside one dword
        .long   0x5006, 1024, 33, 9, 0x7E0F, 5          # misaligned 16 bpp
        .long   0x8000, 2048, 1024, 3, 0x0042, 1        # long rows
        .long   0xE7FF, 64, 1, 1, 0x00EF, 1             # one byte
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
