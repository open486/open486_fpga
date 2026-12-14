# blt_pgread.S: read the blitter's ID register (physical E0FFF000h) the way the Windows driver does - through a
# paged mapping (DPMI 0800h gives a high linear address) - and also flat. Each EAX goes out byte by byte to POST
# (port 80h, low byte first) after a marker: C1 flat, C2 paged (no PCD), C3 paged + PCD, C4 paged again after a
# cached read of RAM at the same cache index. Expected each time: 00 05 42 2D.
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set PD, 0x10000
        .set PT0, 0x11000
        .set PT1, 0x12000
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
        mov     al, 0xC1
        out     0x80, al
        mov     eax, ds:[0xE0FFF000]
        call    post32
        # page tables: 0-4 MB identity; linear 80000000h -> E0FFF000h, 80001000h -> E0FFF000h with PCD
        mov     edi, PD
        xor     eax, eax
        mov     ecx, 3072
        rep     stosd
        mov     dword ptr [PD], PT0 + 7
        mov     dword ptr [PD + 0x200 * 4], PT1 + 7
        mov     edi, PT0
        mov     eax, 7
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     dword ptr [PT1], 0xE0FFF007
        mov     dword ptr [PT1 + 4], 0xE0FFF017
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      mov     al, 0xC2
        out     0x80, al
        mov     eax, ds:[0x80000000]
        call    post32
        mov     al, 0xC3
        out     0x80, al
        mov     eax, ds:[0x80001000]
        call    post32
        mov     eax, ds:[0x00300000]            # RAM, same cache index (cached)
        mov     eax, ds:[0x00300000]
        mov     al, 0xC4
        out     0x80, al
        mov     eax, ds:[0x80000000]
        call    post32
        mov     al, 0xC5                        # 8 reads in a row (DIB code polls the status)
        out     0x80, al
        mov     ecx, 8
3:      mov     eax, ds:[0x80000000]
        call    post32
        loop    3b
        # C6: linear 80002000h first maps RAM 00300000h (read: TLB filled), then is remapped to the blitter and
        # flushed with INVLPG; C7: the same with a CR3 reload (80003000h); C8: INVLPG of a 4-entry-old page
        mov     dword ptr [PT1 + 8], 0x00300007
        mov     eax, ds:[0x80002000]
        mov     dword ptr [PT1 + 8], 0xE0FFF007
        invlpg  ds:[0x80002000]
        mov     al, 0xC6
        out     0x80, al
        mov     eax, ds:[0x80002000]
        call    post32
        mov     dword ptr [PT1 + 12], 0x00301007
        mov     eax, ds:[0x80003000]
        mov     dword ptr [PT1 + 12], 0xE0FFF007
        mov     eax, cr3
        mov     cr3, eax
        mov     al, 0xC7
        out     0x80, al
        mov     eax, ds:[0x80003000]
        call    post32
        mov     dword ptr [PT1 + 16], 0x00302007
        mov     eax, ds:[0x80004000]
        mov     eax, ds:[0x00200000]
        mov     eax, ds:[0x00201000]
        mov     eax, ds:[0x00202000]
        mov     eax, ds:[0x00203000]
        mov     dword ptr [PT1 + 16], 0xE0FFF007
        invlpg  ds:[0x80004000]
        mov     al, 0xC8
        out     0x80, al
        mov     eax, ds:[0x80004000]
        call    post32
        mov     al, 0xB0
        out     0x80, al
4:      hlt
        jmp     4b
post32: push    ecx
        mov     ecx, 4
1:      out     0x80, al
        ror     eax, 8
        loop    1b
        pop     ecx
        ret
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   0x17
        .long   B + gdt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
