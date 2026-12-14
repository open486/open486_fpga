# memlat.S (memlat): memory-bound workloads for the memory-latency study (64 KB ROM at 0xF0000, no BIOS).
# 32-bit protected mode, flat, caches on. Each workload is framed by POST codes (port 80h); the testbench's memlat
# probe prints its counters at every POST code (sim/memlat/report_memlat.py takes the differences).
#   10/11  pointer chase, 128 KB (L1 misses, L2 hits): build + one pass / chase
#   12/13  pointer chase, 4 MB (L2 misses: DDR3 latency): build / chase
#   14     streaming read, 512 KB (2x the L2), 4 loads per line
#   15     memcpy: REP MOVSD 512 KB -> 512 KB
#   16     REP STOSD 256 KB
#   17     3DBench-like span renderer: 320x200 back buffer in RAM, textured + flat spans (VGA mode, its scanout on)
#   18     ... the back buffer to A0000 (REP MOVSD, the VGA window)
#   19     ASVGA 640x480x8 on (LFB scanout): the same renderer
#   1A     ... the back buffer to the LFB (E0000000, REP MOVSD)
#   EE     end
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set IDX, 0x01CE
        .set DAT, 0x01CF
        .set L2C_BASE, 0x00100000       # 128 KB, 16-byte elements
        .set L2C_N,    8192
        .set L2C_HOPS, 16384
        .set DDC_BASE, 0x00400000       # 4 MB, 64-byte elements
        .set DDC_N,    65536
        .set DDC_HOPS, 8192
        .set STR_BASE, 0x00900000
        .set STR_LEN,  0x80000
        .set CPY_SRC,  0x00A00000
        .set CPY_DST,  0x00B00000
        .set CPY_LEN,  0x80000
        .set STO_BASE, 0x00C00000
        .set STO_LEN,  0x40000
        .set TEX,      0x00D00000       # 64 KB texture
        .set BACK,     0x00D80000       # 320x200 back buffer
        .ifndef FRAMES
        .set FRAMES, 2
        .endif
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     al, 1
        out     0x80, al
        # VGA attribute controller: identity palette, graphics 8-bit, video on (the VGA resets into 320x200x256)
        mov     dx, 0x3DA
        in      al, dx
        mov     dx, 0x3C0
        xor     cl, cl
1:      mov     al, cl
        out     dx, al
        out     dx, al
        inc     cl
        cmp     cl, 16
        jb      1b
        mov     al, 0x10
        out     dx, al
        mov     al, 0x41
        out     dx, al
        mov     al, 0x20
        out     dx, al

# ---- 10/11: pointer chase in 128 KB
        mov     al, 0x10
        out     0x80, al
        mov     ebx, L2C_BASE
        mov     ebp, L2C_N - 1
        mov     cl, 4
        call    build
        mov     esi, L2C_BASE           # one pass first: the lines into the L2
        mov     ecx, L2C_N / 8
        call    chase
        mov     al, 0x11
        out     0x80, al
        mov     esi, L2C_BASE
        mov     ecx, L2C_HOPS / 8
        call    chase
# ---- 12/13: pointer chase in 4 MB
        mov     al, 0x12
        out     0x80, al
        mov     ebx, DDC_BASE
        mov     ebp, DDC_N - 1
        mov     cl, 6
        call    build
        mov     al, 0x13
        out     0x80, al
        mov     esi, DDC_BASE
        mov     ecx, DDC_HOPS / 8
        call    chase
# ---- 14: streaming read
        mov     al, 0x14
        out     0x80, al
        mov     esi, STR_BASE
        mov     ecx, STR_LEN / 64
        xor     eax, eax
1:      add     eax, [esi]
        add     eax, [esi+4]
        add     eax, [esi+8]
        add     eax, [esi+12]
        add     eax, [esi+16]
        add     eax, [esi+20]
        add     eax, [esi+24]
        add     eax, [esi+28]
        add     eax, [esi+32]
        add     eax, [esi+36]
        add     eax, [esi+40]
        add     eax, [esi+44]
        add     eax, [esi+48]
        add     eax, [esi+52]
        add     eax, [esi+56]
        add     eax, [esi+60]
        add     esi, 64
        dec     ecx
        jnz     1b
# ---- 15: memcpy
        mov     al, 0x15
        out     0x80, al
        mov     esi, CPY_SRC
        mov     edi, CPY_DST
        mov     ecx, CPY_LEN / 4
        rep     movsd
# ---- 16: stosd
        mov     al, 0x16
        out     0x80, al
        mov     edi, STO_BASE
        mov     ecx, STO_LEN / 4
        mov     eax, 0x5A5A5A5A
        rep     stosd
# ---- 17/18: renderer, VGA
        mov     al, 0x17
        out     0x80, al
        call    render
        mov     al, 0x18
        out     0x80, al
        mov     esi, BACK
        mov     edi, 0xA0000
        mov     ecx, 16000
        rep     movsd
# ---- 19/1A: renderer, ASVGA 640x480x8 (LFB scanout)
        mov     bx, 4
        xor     ax, ax
        call    wr_reg
        mov     bx, 1
        mov     ax, 640
        call    wr_reg
        mov     bx, 2
        mov     ax, 480
        call    wr_reg
        mov     bx, 3
        mov     ax, 8
        call    wr_reg
        mov     bx, 6
        mov     ax, 640
        call    wr_reg
        mov     bx, 4
        mov     ax, 0x41
        call    wr_reg
        mov     al, 0x19
        out     0x80, al
        call    render
        mov     al, 0x1A
        out     0x80, al
        mov     esi, BACK
        mov     edi, 0xE0000000
        mov     edx, 200
2:      mov     ecx, 80
        rep     movsd
        add     edi, 640 - 320
        dec     edx
        jnz     2b
# ---- end
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

# build: ebx = base, ebp = N - 1, cl = log2(element size). Element x holds the address of element
# (1103515245 x + 12345) mod N: one cycle through all N elements (an LCG of full period).
build:
        xor     edi, edi
1:      mov     eax, edi
        imul    eax, eax, 1103515245
        add     eax, 12345
        and     eax, ebp
        shl     eax, cl
        add     eax, ebx
        mov     edx, edi
        shl     edx, cl
        mov     [ebx+edx], eax
        inc     edi
        cmp     edi, ebp
        jbe     1b
        ret
# chase: esi = start, ecx = hops / 8
chase:
1:      mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        mov     esi, [esi]
        dec     ecx
        jnz     1b
        ret

# render: FRAMES frames of 200 rows into BACK. Each row: a textured span of 192 pixels (texture row (y + f) & 255
# of a 256x256 texture at TEX, u stepping 1.25 texels a pixel) and a flat span of 96 pixels (REP STOSB).
render:
        push    ebp
        xor     ebp, ebp                # frame
1:      xor     ebx, ebx                # y
2:      mov     eax, ebx
        imul    eax, eax, 320
        lea     edi, [BACK + eax]
        mov     eax, ebx
        add     eax, ebp
        and     eax, 255
        shl     eax, 8
        lea     esi, [TEX + eax]
        mov     edx, ebp
        shl     edx, 20                 # u0 (16.16)
        mov     ecx, 192
3:      mov     eax, edx
        shr     eax, 16
        movzx   eax, al
        mov     al, [esi+eax]
        mov     [edi], al
        inc     edi
        add     edx, 0x14000
        dec     ecx
        jnz     3b
        mov     al, bl
        add     al, 7
        mov     ecx, 96
        rep     stosb
        inc     ebx
        cmp     ebx, 200
        jb      2b
        inc     ebp
        cmp     ebp, FRAMES
        jb      1b
        pop     ebp
        ret

wr_reg:
        push    dx
        push    ax
        mov     dx, IDX
        mov     ax, bx
        out     dx, ax
        pop     ax
        mov     dx, DAT
        out     dx, ax
        pop     dx
        ret

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
