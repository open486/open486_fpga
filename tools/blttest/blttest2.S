# BLTTEST2.COM: which blitter writes reach the framebuffer. Plain DOS, real mode (no EMM386): unreal mode gives
# FS / ES a 4 GB limit so the CPU can read and write the framebuffer at E0000000h.
# Tests (640x480x16 on), each starting from a known pattern written by the CPU (dword i = i * 01010101h ^ A5A5A5A5h):
#   1 CPU fills the whole screen (control)       2 blitter fills the whole screen
#   3 blitter fills a 200x200 square at (100,100) 4 blitter fills 640x40 rows at the top
# Each line: test, wrong dwords inside, wrong dwords outside, first wrong offset, last wrong offset, polls.
        .intel_syntax noprefix
        .code16
        .set FB, 0xE0000000
        .text
        .globl  _start
_start: cld
        call    unreal
        jc      no_unreal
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
        mov     di, offset res
        # 1: CPU fill (control)
        call    pattern
        push    di
        mov     edi, FB
        mov     eax, 0x001F001F
        mov     ecx, 153600
        .byte   0x67, 0xF3, 0x66, 0xAB          # addr32 rep stosd (ES:EDI)
        pop     di
        xor     ebp, ebp
        mov     dword ptr [rect], 0
        mov     dword ptr [rect+4], 0x01E00280  # h 480, w 640
        mov     dword ptr [col], 0x001F001F
        call    verify
        # 2: blitter, whole screen
        call    pattern
        mov     dword ptr [rect], 0
        mov     dword ptr [rect+4], 0x01E00280
        mov     dword ptr [col], 0x001F001F
        call    blit
        call    verify
        # 3: blitter, 200x200 at (100,100)
        call    pattern
        mov     dword ptr [rect], 0x00640064    # y 100, x 100
        mov     dword ptr [rect+4], 0x00C800C8
        mov     dword ptr [col], 0x07E007E0
        call    blit
        call    verify
        # 4: blitter, 640x40 at the top
        call    pattern
        mov     dword ptr [rect], 0
        mov     dword ptr [rect+4], 0x00280280
        mov     dword ptr [col], 0xF800F800
        call    blit
        call    verify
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
        mov     cx, 4
1:      push    cx
        mov     al, 5
        sub     al, cl
        add     al, '0'
        mov     dl, al
        mov     ah, 2
        int     0x21
        mov     cx, 5
2:      push    cx
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        mov     eax, [si]
        call    hex32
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
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21

# pattern: dword i of the screen = i * 01010101h ^ A5A5A5A5h
pattern:
        xor     esi, esi
1:      mov     eax, esi
        imul    eax, eax, 0x01010101
        xor     eax, 0xA5A5A5A5
        .byte   0x64, 0x67, 0x66, 0x89, 0x04, 0xB5   # mov fs:[esi*4 + FB], eax
        .long   FB
        inc     esi
        cmp     esi, 153600
        jb      1b
        ret

# blit: fill rect ([rect] y:x, [rect+4] h:w) with [col]; polls -> EBP
blit:   movzx   eax, word ptr [rect+2]
        imul    eax, eax, 1280
        movzx   ebx, word ptr [rect]
        shl     ebx, 1
        add     eax, ebx
        mov     dx, 0x2A4
        out     dx, eax
        mov     eax, 1280
        mov     dx, 0x2AC
        out     dx, eax
        mov     eax, [rect+4]
        mov     dx, 0x2B0
        out     dx, eax
        mov     eax, [col]
        mov     dx, 0x2B4
        out     dx, eax
        mov     eax, 5
        mov     dx, 0x2A0
        out     dx, eax
        xor     ebp, ebp
1:      in      eax, dx
        inc     ebp
        test    al, 1
        jz      2f
        cmp     ebp, 0x00400000
        jb      1b
        mov     ebp, 0xFFFFFFFF                 # (timed out)
2:      ret

# verify: count wrong dwords inside / outside rect, the first / last wrong offset. -> [di] 5 dwords, di += 20
verify: xor     esi, esi                        # dword index
        xor     ecx, ecx                        # wrong inside
        xor     ebx, ebx                        # wrong outside
        mov     dword ptr [first], 0xFFFFFFFF
        mov     dword ptr [last], 0
1:      mov     eax, esi                        # pixel x = (i * 2) mod 640, y = (i * 2) / 640
        shl     eax, 1
        xor     edx, edx
        push    ecx
        mov     ecx, 640
        div     ecx
        pop     ecx                             # EAX = y, EDX = x (even)
        movzx   edx, dx
        push    ebx
        mov     bx, [rect]                      # inside: x >= rx && x < rx + w && y >= ry && y < ry + h
        cmp     dx, bx
        jb      3f
        add     bx, [rect+4]
        cmp     dx, bx
        jae     3f
        mov     bx, [rect+2]
        cmp     ax, bx
        jb      3f
        add     bx, [rect+6]
        cmp     ax, bx
        jae     3f
        pop     ebx
        mov     eax, [col]                      # expected: the colour
        jmp     4f
3:      pop     ebx
        mov     eax, esi                        # expected: the pattern
        imul    eax, eax, 0x01010101
        xor     eax, 0xA5A5A5A5
        or      ebx, 0x80000000                 # (mark: outside)
4:      .byte   0x64, 0x67, 0x66, 0x3B, 0x04, 0xB5   # cmp eax, fs:[esi*4 + FB]
        .long   FB
        je      6f
        test    ebx, ebx
        js      5f
        inc     ecx
        jmp     7f
5:      inc     ebx
7:      cmp     dword ptr [first], 0xFFFFFFFF
        jne     8f
        mov     [first], esi
8:      mov     [last], esi
6:      and     ebx, 0x7FFFFFFF
        inc     esi
        cmp     esi, 153600
        jb      1b
        mov     [di], ecx
        mov     [di+4], ebx
        mov     eax, [first]
        shl     eax, 2
        mov     [di+8], eax
        mov     eax, [last]
        shl     eax, 2
        mov     [di+12], eax
        mov     [di+16], ebp
        add     di, 20
        ret

# unreal: FS and ES with a 4 GB limit (CF = 1 if in V86 mode)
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
        push    ds
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     1f
1:      mov     bx, 8
        mov     fs, bx
        mov     es, bx
        and     al, 0xFE
        mov     cr0, eax
        jmp     2f
2:      xor     ax, ax
        mov     fs, ax
        mov     es, ax
        pop     ds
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
rect:   .long   0, 0
col:    .long   0
first:  .long   0
last:   .long   0
msg_hdr: .ascii "BLTTEST2: test  wrong-inside  wrong-outside  first-bad-offset  last-bad-offset  polls\r\n"
         .ascii "  (1 CPU full screen, 2 blitter full screen, 3 blitter 200x200 at 100,100, 4 blitter 640x40 top)\r\n$"
msg_nl:  .ascii "\r\n$"
msg_v86: .ascii "BLTTEST2 needs real mode (boot to the command prompt without EMM386).\r\n$"
res:    .fill   80, 1, 0
