# BLTTEXT.COM: the blitter's mono -> colour expansion (text, blitter version 5) on the board. Plain DOS, real mode
# (no EMM386): unreal mode gives FS a 4 GB limit for the framebuffer (E0000000h) and the blitter's memory-mapped
# registers (E0FFF000h) and bit buffer (E0FFF800h) - the paths the Windows driver uses.
# 640x480 at 16 bpp, then at 8 bpp; each test: a CPU pattern on the screen, new random bits into the bit buffer,
# one expansion, then every pixel of the screen compared with what the CPU expects.
# Each result line: bpp, test, wrong pixels inside, wrong pixels outside, polls (FFFFFFFF = timed out).
# Build: as --32 -o blttext.o blttext.S && ld -m elf_i386 -Ttext=0x100 --oformat binary -o BLTTEXT.COM blttext.o
        .intel_syntax noprefix
        .code16
        .set FB, 0xE0000000
        .set REGS, 0xE0FFF000
        .set MONO, 0xE0FFF800
        .text
        .globl  _start
_start: cld
        call    unreal
        jc      no_unreal
        mov     ebx, REGS
        mov     eax, fs:[ebx]                   # ID / version
        mov     [idv], eax
        shr     eax, 16
        cmp     ax, 0x2D42
        jne     no_blt
        cmp     byte ptr [idv+1], 5
        jb      no_blt
        mov     di, offset res
        mov     word ptr [bpp], 16
        call    setmode
        call    run_tests
        mov     word ptr [bpp], 8
        call    setmode
        call    run_tests
        xor     ah, ah                          # look at the last picture, then a key
        int     0x16
        mov     bx, 4
        xor     ax, ax
        call    asvga
        mov     ax, 3
        int     0x10
        mov     dx, offset msg_hdr
        mov     ah, 9
        int     0x21
        mov     si, offset res
        mov     cx, NTESTS * 2
1:      push    cx
        mov     cx, 5
2:      push    cx
        mov     eax, [si]
        call    hex32
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        add     si, 4
        pop     cx
        loop    2b
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        pop     cx
        loop    1b
        mov     ax, 0x4C00
        int     0x21
no_unreal:
        mov     dx, offset msg_v86
        jmp     1f
no_blt: mov     dx, offset msg_noblt
1:      mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21

# run_tests: every test of the table at [bpp]; 5 dwords of results each at DI
run_tests:
        mov     si, offset tests
        mov     word ptr [tno], 1
1:      cmp     word ptr [si], 0xFFFF
        je      9f
        call    pattern
        call    gen_mono
        call    expand
        push    si
        mov     bp, si
        call    verify
        pop     si
        add     si, TSIZE
        inc     word ptr [tno]
        jmp     1b
9:      ret

setmode:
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
        mov     ax, [bpp]
        call    asvga
        mov     bx, 4
        mov     ax, 0x41
        call    asvga
        ret

# pattern: pixel i of the screen = pat(i) (16 or 8 bits)
pattern:
        xor     esi, esi
        mov     ecx, 307200
        cmp     word ptr [bpp], 16
        jne     2f
1:      call    pat
        .byte   0x64, 0x67, 0x89, 0x04, 0x75   # mov fs:[esi*2 + FB], ax
        .long   FB
        inc     esi
        dec     ecx
        jnz     1b
        ret
2:      call    pat
        .byte   0x64, 0x67, 0x88, 0x04, 0x35   # mov fs:[esi + FB], al
        .long   FB
        inc     esi
        dec     ecx
        jnz     2b
        ret
pat:    mov     eax, esi                        # AX = pat(ESI)
        imul    eax, eax, 0x9E37
        add     eax, 0x1234
        ret

# gen_mono: 2 KB of new random bits -> monob (here) and the blitter's buffer (dword stores, then the second KB again
# with byte stores)
gen_mono:
        push    si
        push    di
        xor     ebx, ebx
1:      imul    ebp, [seed], 1103515245
        add     ebp, 12345
        mov     [seed], ebp
        mov     eax, ebp
        rol     eax, 11
        mov     [monob+bx], eax
        .byte   0x64, 0x67, 0x66, 0x89, 0x83   # mov fs:[ebx + MONO], eax
        .long   MONO
        add     bx, 4
        cmp     bx, 2048
        jb      1b
        mov     bx, 1024
2:      mov     al, [monob+bx]
        .byte   0x64, 0x67, 0x88, 0x83         # mov fs:[ebx + MONO], al
        .long   MONO
        inc     bx
        cmp     bx, 2048
        jb      2b
        pop     di
        pop     si
        ret

# test entry: +0 x, +2 y, +4 w, +6 h, +8 fg, +10 bg, +12 opaque, +14 src bit, +16 source stride (bytes)
        .set TSIZE, 18
expand: mov     ebx, REGS
        movzx   eax, word ptr [si+2]            # DST = y * pitch + x * bytes
        imul    eax, eax, 640
        movzx   ecx, word ptr [si]
        add     eax, ecx
        cmp     word ptr [bpp], 16
        jne     1f
        shl     eax, 1
1:      mov     fs:[ebx+4], eax
        movzx   eax, word ptr [si+14]
        mov     fs:[ebx+8], eax                # SRC (bit address)
        mov     ax, [si+16]
        shl     eax, 16
        mov     ax, 640
        cmp     word ptr [bpp], 16
        jne     2f
        mov     ax, 1280
2:      mov     fs:[ebx+12], eax               # PITCH { source, destination }
        mov     ax, [si+6]
        shl     eax, 16
        mov     ax, [si+4]
        mov     fs:[ebx+16], eax               # SIZE
        movzx   eax, word ptr [si+8]
        mov     fs:[ebx+20], eax               # COLOR
        movzx   eax, word ptr [si+10]
        mov     fs:[ebx+24], eax               # BG
        mov     eax, 3                          # CMD
        cmp     word ptr [bpp], 16
        jne     3f
        or      al, 4
3:      cmp     word ptr [si+12], 0
        je      4f
        or      al, 8
4:      mov     fs:[ebx], eax
        xor     ebp, ebp
5:      mov     eax, fs:[ebx]
        inc     ebp
        test    al, 1
        jz      6f
        cmp     ebp, 0x00400000
        jb      5b
        mov     ebp, 0xFFFFFFFF                 # (timed out)
6:      mov     [polls], ebp
        ret

# verify: (BP = the test entry) every pixel against the expected picture -> [di] { bpp, test, wrong inside, wrong outside, polls }, di += 20
verify: xor     esi, esi                        # pixel index
        xor     ecx, ecx                        # y
        mov     dword ptr [bad_in], 0
        mov     dword ptr [bad_out], 0
1:      xor     edx, edx                        # x
2:      call    pat                             # expected: the pattern ...
        mov     bl, 0                           # (BL = 1: inside)
        cmp     dx, [bp]
        jb      5f
        mov     bx, [bp]
        add     bx, [bp+4]
        cmp     dx, bx
        mov     bl, 0
        jae     5f
        cmp     cx, [bp+2]
        jb      5f
        mov     bx, [bp+2]
        add     bx, [bp+6]
        cmp     cx, bx
        mov     bl, 0
        jae     5f
        mov     bl, 1
        push    eax                             # ... inside: the bit at src + (y - y0) * stride * 8 + (x - x0)
        push    ecx
        push    edx
        sub     cx, [bp+2]
        movzx   eax, word ptr [bp+16]
        imul    eax, ecx
        shl     eax, 3
        movzx   ecx, word ptr [bp+14]
        add     eax, ecx
        sub     dx, [bp]
        add     eax, edx
        mov     ecx, eax
        shr     eax, 3
        and     cl, 7
        xor     cl, 7
        push    bx
        mov     bx, ax
        mov     al, [monob+bx]
        pop     bx
        shr     al, cl
        test    al, 1
        pop     edx
        pop     ecx
        pop     eax
        jz      3f
        mov     ax, [bp+8]                    # 1: FG
        jmp     5f
3:      cmp     word ptr [bp+12], 0
        je      5f
        mov     ax, [bp+10]                   # 0, opaque: BG
5:      cmp     word ptr [bpp], 16
        jne     6f
        .byte   0x64, 0x67, 0x3B, 0x04, 0x75   # cmp ax, fs:[esi*2 + FB]
        .long   FB
        jmp     7f
6:      .byte   0x64, 0x67, 0x3A, 0x04, 0x35   # cmp al, fs:[esi + FB]
        .long   FB
7:      je      8f
        test    bl, bl
        jz      9f
        inc     dword ptr [bad_in]
        jmp     8f
9:      inc     dword ptr [bad_out]
8:      inc     esi
        inc     dx
        cmp     dx, 640
        jb      2b
        inc     cx
        cmp     cx, 480
        jb      1b
        movzx   eax, word ptr [bpp]
        mov     [di], eax
        movzx   eax, word ptr [tno]
        mov     [di+4], eax
        mov     eax, [bad_in]
        mov     [di+8], eax
        mov     eax, [bad_out]
        mov     [di+12], eax
        mov     eax, [polls]
        mov     [di+16], eax
        add     di, 20
        ret

# unreal: FS with a 4 GB limit (CF = 1 if in V86 mode)
unreal: smsw    ax
        test    al, 1
        stc
        jnz     9f
        cli
        xor     eax, eax
        mov     ax, cs
        shl     eax, 4
        add     eax, offset gdt
        mov     [gdtr+2], eax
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
        sti
        clc
9:      ret

asvga:  push    ax
        mov     dx, 0x1CE
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, 0x1CF
        out     dx, ax
        ret

hex32:  mov     cx, 8
1:      rol     eax, 4
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dl, al
        mov     ah, 2
        int     0x21
        pop     eax
        loop    1b
        ret

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF92000000FFFF              # 08: data, base 0, 4 GB
gdtr:   .word   15
        .long   0
#               x    y    w    h    fg      bg      opq src stride
tests:  .word   0,   0,   64,  16, 0xF800, 0x001F, 0,  0,   8      # aligned, transparent
        .word   101, 40,  75,  12, 0x07E0, 0x1234, 1,  13,  12     # opaque, odd source bit
        .word   3,   100, 37,  9,  0xABAB, 0xCDCD, 1,  5,   6      # misaligned
        .word   317, 200, 300, 40, 0x1111, 0x2222, 0,  3,   40     # wide, 1600 source bytes
        .word   639, 470, 1,   10, 0xEEEE, 0xFFFF, 1,  31,  5      # last column
        .word   0,   300, 640, 25, 0x7E0F, 0x0000, 1,  0,   80     # whole rows, 2000 source bytes
        .word   0xFFFF
        .set NTESTS, 6
seed:   .long   0x9E3779B9
idv:    .long   0
bpp:    .word   16
tno:    .word   0
polls:  .long   0
bad_in: .long   0
bad_out: .long  0
msg_hdr: .ascii "BLTTEXT: bpp test wrong-inside wrong-outside polls (all wrong counts 0 = pass)\r\n$"
msg_nl:  .ascii "\r\n$"
msg_v86: .ascii "BLTTEXT needs real mode (boot to the command prompt without EMM386).\r\n$"
msg_noblt: .ascii "BLTTEXT: no blitter with mono expansion (version 5) at E0FFF000h.\r\n$"
res:    .fill   20 * NTESTS * 2, 1, 0
monob:  .fill   2048, 1, 0
