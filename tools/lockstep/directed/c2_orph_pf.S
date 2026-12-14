# Self-checking test (core 2, 23 Nov 2026): a store page-faults in W while the next load (a cache miss) waits in X.
# The fault flushes X with the read in flight; the #PF handler's own loads must get their own data. Demand paging:
# the handler marks the page present and returns (the store restarts). POST B0 = pass, BF = a handler load was wrong,
# BE = the main checksum is wrong. Run in sim/pc_soc (Verilator) with +c2orph to see the flushed loads.
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set PD, 0x10000
        .set PT0, 0x11000
        .set PT1, 0x12000                       # 4-8 MB: the demand-paged stores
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
        mov     eax, offset pf14 + B            # IDT at 0x7800: vector 14
        mov     word ptr [0x7800 + 14 * 8], ax
        mov     word ptr [0x7800 + 14 * 8 + 2], 0x08
        mov     word ptr [0x7800 + 14 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x7800 + 14 * 8 + 6], ax
        lidt    [B + idtr]
        mov     dword ptr [0x6000], 0x13572468
        mov     dword ptr [0x6004], 0x9ABCDEF0
        mov     dword ptr [0x6008], 0
        mov     dword ptr [0x600C], 0
        mov     edi, 0x100000                   # fresh area (0-4 MB identity): dword j = j * 3 + 7
        xor     ecx, ecx
1:      lea     eax, [ecx + ecx * 2 + 7]
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x10000
        jb      1b
        mov     edi, PD                         # page tables: 0-4 MB present; 4-8 MB all not present (frames 4 MB+)
        xor     eax, eax
        mov     ecx, 3072
        rep     stosd
        mov     dword ptr [PD], PT0 + 7
        mov     dword ptr [PD + 4], PT1 + 7
        mov     edi, PT0
        mov     eax, 7
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     edi, PT1
        mov     eax, 0x400006                   # (P clear)
        mov     ecx, 1024
3:      stosd
        add     eax, 0x1000
        loop    3b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     4f
4:      xor     ebx, ebx
        mov     esi, 0x100000
        mov     edi, 0x400000
        xor     ecx, ecx
5:      mov     [edi], ecx                      # a store to a new page: #PF (the first time per page)
        mov     eax, [esi]                      # the next load: a cache miss, waits in X
        add     ebx, eax
        mov     eax, [esi + 0x40]
        xor     ebx, eax
        rol     ebx, 5
        add     esi, 0x84
        and     esi, 0x13FFFC
        add     edi, 0x1000                     # next page
        inc     ecx
        cmp     ecx, 1000
        jb      5b
        cmp     dword ptr [0x6008], 0
        jne     bad
        # expected checksum: the same walk without stores (no faults now matter: just recompute)
        mov     edx, ebx
        xor     ebx, ebx
        mov     esi, 0x100000
        xor     ecx, ecx
6:      mov     eax, [esi]
        add     ebx, eax
        mov     eax, [esi + 0x40]
        xor     ebx, eax
        rol     ebx, 5
        add     esi, 0x84
        and     esi, 0x13FFFC
        inc     ecx
        cmp     ecx, 1000
        jb      6b
        cmp     ebx, edx
        jne     badsum
        mov     al, 0xB0
        out     0x80, al
done:   hlt
        jmp     done
bad:    mov     ebx, [0x6008]
        mov     al, 0xBF
        out     0x80, al
        jmp     done
badsum: mov     al, 0xBE
        out     0x80, al
        jmp     done
pf14:   push    eax
        push    edx
        mov     eax, [0x6000]                   # the first loads after the flush
        mov     edx, [0x6004]
        cmp     eax, 0x13572468
        jne     7f
        cmp     edx, 0x9ABCDEF0
        je      8f
7:      inc     dword ptr [0x6008]
        mov     [0x6010], eax
        mov     [0x6014], edx
8:      inc     dword ptr [0x600C]
        mov     eax, cr2                        # map the page: PTE |= P
        shr     eax, 12
        and     eax, 0x3FF
        or      dword ptr [PT1 + eax * 4], 1
        mov     eax, cr2
        invlpg  [eax]
        pop     edx
        pop     eax
        add     esp, 4                          # the error code
        iretd
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   0x17
        .long   B + gdt
idtr:   .word   15 * 8 - 1
        .long   0x7800
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
