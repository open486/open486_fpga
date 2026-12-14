# blt_text.S: the blitter's mono -> colour expansion (operation 3, text) in the whole SoC: the CPU writes 1-bpp
# source bits into the blitter's bit buffer (E0FFF800h, dword and byte stores), programs the memory-mapped registers
# (E0FFF000h), and checks every byte of the framebuffer area against the same expansion done by the CPU in RAM.
# (sim/pc_soc_c: make verilator ROM=cpu_smoke ROM_SRC=../blt2d/blt_text.S DEFINES="...")
# Protected mode, flat. POST 0xB0 = pass, 0xBF = fail (EBX = the first bad address), 0xBE = no version-5 blitter.
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set FB, 0xE0000000
        .set REF, 0x100000                      # the expected picture (64 KB)
        .set MONO, 0x120000                     # the source bits (RAM copy, 2 KB)
        .set SEED, 0x7100                       # (RAM: the generator's state)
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
        mov     eax, ds:[0xE0FFF000]            # ID / STATUS: version 5 (mono expand)
        mov     ebx, eax
        shr     eax, 16
        cmp     ax, 0x2D42
        jne     nover
        cmp     bh, 5
        jb      nover
        # pattern: 64 KB of the framebuffer, and its copy in RAM
        mov     edi, FB
        mov     esi, REF
        mov     eax, 0x12345678
        mov     ecx, 16384
1:      mov     [edi], eax
        mov     [esi], eax
        add     eax, 0x01030507
        add     edi, 4
        add     esi, 4
        loop    1b
        mov     al, 0xB2
        out     0x80, al
        mov     dword ptr ds:[SEED], 0x9E3779B9 # the source bits' generator (each test gets new bits)
        mov     esi, OFFSET tests + B
3:      cmp     dword ptr [esi], -1
        je      5f
        call    gen_mono
        call    blt_expand
        call    ref_expand
        add     esi, 36
        jmp     3b
5:      mov     al, 0xB3
        out     0x80, al
        mov     esi, FB                         # compare
        mov     edi, REF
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
nover:  mov     ecx, 4                          # the value read, byte by byte (high first) on POST
8:      rol     ebx, 8
        mov     al, bl
        out     0x80, al
        loop    8b
        mov     al, 0xBE
        out     0x80, al
        jmp     done
bad:    mov     ebx, esi
        mov     al, 0xBF
        out     0x80, al
done:   xor     al, al
        mov     dx, 0x888C
        out     dx, al
7:      hlt
        jmp     7b

# test: +0 dst, +4 pitch, +8 w, +12 h, +16 fg, +20 bg, +24 cmd, +28 src (bit address), +32 source stride (bytes)
# gen_mono: 2 KB of new bits into MONO (RAM), then into the blitter's buffer as the driver does it: the first KB by
# rep movsd, the second by rep movsb (byte stores: the buffer's byte enables). Sparse in the tests with cmd bit 6
# (text-like: mostly zero bytes; the blitter ignores the bit).
gen_mono:
        pushad
        mov     ebp, ds:[SEED]
        mov     edi, MONO
        xor     ecx, ecx
1:      imul    ebp, ebp, 1103515245
        add     ebp, 12345
        mov     eax, ebp
        rol     eax, 13
        test    byte ptr [esi+24], 0x40
        jz      2f
        test    al, 0x30
        jz      2f
        and     eax, 0x0000FF00
2:      mov     [edi+ecx], eax
        add     ecx, 4
        cmp     ecx, 2048
        jb      1b
        mov     ds:[SEED], ebp
        cld
        mov     esi, MONO
        mov     edi, 0xE0FFF800
        mov     ecx, 256
        rep     movsd
        mov     ecx, 1024
        rep     movsb
        popad
        ret

blt_expand:                                     # (the registers memory mapped at E0FFF000h)
        mov     eax, [esi]
        mov     ds:[0xE0FFF004], eax            # DST
        mov     eax, [esi+28]
        mov     ds:[0xE0FFF008], eax            # SRC: bit address
        mov     eax, [esi+32]
        shl     eax, 16
        mov     ax, [esi+4]
        mov     ds:[0xE0FFF00C], eax            # PITCH: { source stride, destination pitch }
        mov     eax, [esi+12]
        shl     eax, 16
        mov     ax, [esi+8]
        mov     ds:[0xE0FFF010], eax            # SIZE
        mov     eax, [esi+16]
        mov     ds:[0xE0FFF014], eax            # COLOR
        mov     eax, [esi+20]
        mov     ds:[0xE0FFF018], eax            # BG
        mov     eax, [esi+24]
        mov     ds:[0xE0FFF000], eax            # CMD
1:      mov     eax, ds:[0xE0FFF000]
        test    al, 1
        jnz     1b
        ret

# ref_expand: the same into the RAM copy, pixel by pixel
ref_expand:
        pushad
        xor     edx, edx                        # y
1:      xor     ecx, ecx                        # x
2:      mov     eax, [esi+32]                   # bit address = src + y * stride * 8 + x
        imul    eax, edx
        shl     eax, 3
        add     eax, [esi+28]
        add     eax, ecx
        mov     ebx, eax
        shr     ebx, 3
        movzx   ebx, byte ptr [MONO+ebx]
        and     eax, 7
        xor     eax, 7
        bt      ebx, eax                        # CF = the pixel's bit
        mov     eax, [esi+16]
        jc      3f
        test    byte ptr [esi+24], 8            # 0: transparent - leave it, opaque - BG
        jz      5f
        mov     eax, [esi+20]
3:      mov     edi, [esi+4]                    # the pixel's address
        imul    edi, edx
        add     edi, [esi]
        add     edi, REF
        test    byte ptr [esi+24], 4
        jnz     4f
        mov     [edi+ecx], al
        jmp     5f
4:      mov     [edi+ecx*2], ax
5:      inc     ecx
        cmp     ecx, [esi+8]
        jb      2b
        inc     edx
        cmp     edx, [esi+12]
        jb      1b
        popad
        ret

        .p2align 2
#               dst     pitch  w    h   fg      bg      cmd   src  stride
tests:  .long   0x0000, 1280, 64,  16, 0xF800, 0x001F, 0x07, 0,   8      # 16 bpp, aligned, transparent
        .long   0x0002, 1280, 75,  12, 0x07E0, 0x1234, 0x0F, 13,  12     # 16 bpp, opaque, odd source bit
        .long   0x5003, 640,  37,  9,  0x00AB, 0x00CD, 0x0B, 5,   6      # 8 bpp, opaque, misaligned
        .long   0x6001, 640,  200, 10, 0x0011, 0x0022, 0x43, 3,   26     # 8 bpp, transparent, sparse
        .long   0x7FFF, 256,  1,   3,  0x00EE, 0x00FF, 0x0B, 31,  5      # one byte per row
        .long   0x8006, 1024, 333, 30, 0x7E0F, 0x0000, 0x47, 9,   44     # 16 bpp, sparse, 1320 source bytes
        .long   0xA000, 1024, 1000,16, 0x0042, 0x00BD, 0x0B, 0,   128    # 8 bpp, the whole 2 KB buffer
        .long   0xD002, 1280, 1,   5,  0xBEEF, 0xCAFE, 0x0F, 7,   1      # one 16-bit pixel per row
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
