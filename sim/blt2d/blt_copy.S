# blt_copy.S: the blitter's copy engine in the whole SoC (memory-mapped registers): screen-to-screen copies, overlapping
# both ways, misaligned - each checked against the same copy done by the CPU in RAM (through a temporary buffer) (sim/pc_soc, ROM=cpu_smoke ROM_SRC=../blt2d/blt_soc.S).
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
        call    blt_copy
        call    ref_copy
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

blt_copy:                               # [esi] dst, [esi+4] src, [esi+8] pitch, [esi+12] w, [esi+16] h, [esi+20] cmd
        mov     eax, [esi]
        mov     ds:[0xE0FFF004], eax
        mov     eax, [esi+4]
        mov     ds:[0xE0FFF008], eax
        mov     eax, [esi+8]
        shl     eax, 16
        mov     ax, [esi+8]
        mov     ds:[0xE0FFF00C], eax
        mov     eax, [esi+16]
        shl     eax, 16
        mov     ax, [esi+12]
        mov     ds:[0xE0FFF010], eax
        mov     eax, [esi+20]
        mov     ds:[0xE0FFF000], eax
1:      mov     eax, ds:[0xE0FFF000]
        test    al, 1
        jnz     1b
        ret
# ref_copy: the same in the RAM copy at 100000h, through a buffer at 300000h (BitBlt: as if read first)
ref_copy:
        pushad
        mov     ecx, [esi+12]           # bytes per row
        test    byte ptr [esi+20], 4
        jz      1f
        shl     ecx, 1
1:      mov     ebp, ecx
        mov     edx, [esi+16]           # rows: source -> buffer
        mov     ebx, [esi+4]
        add     ebx, 0x100000
        mov     edi, 0x300000
2:      push    esi
        mov     esi, ebx
        mov     ecx, ebp
        rep     movsb
        pop     esi
        add     ebx, [esi+8]
        dec     edx
        jnz     2b
        mov     edx, [esi+16]           # buffer -> destination
        mov     ebx, [esi]
        add     ebx, 0x100000
        mov     eax, 0x300000
3:      push    esi
        mov     edi, ebx
        mov     esi, eax
        mov     ecx, ebp
        rep     movsb
        mov     eax, esi
        pop     esi
        add     ebx, [esi+8]
        dec     edx
        jnz     3b
        popad
        ret

        .p2align 2
fills:  .long   0x0100, 0x0000, 1280, 200, 6, 6           # right 256 bytes, overlapping (backwards), 16 bpp
        .long   0x2000, 0x2506, 1280, 77, 5, 6            # left, overlapping (forwards), misaligned
        .long   0x4003, 0x6001, 640, 301, 3, 2            # 8 bpp, different alignments, 2 chunks per row
        .long   0x8500, 0x8000, 1280, 100, 8, 6           # one row down (backwards)
        .long   0xA000, 0xAA06, 1280, 130, 6, 6           # two rows up, left (forwards)
        .long   0xC001, 0xC002, 512, 1, 4, 2              # one byte
        .long   0xD000, 0xD805, 2048, 1000, 2, 2          # long rows (4 chunks), 8 bpp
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
