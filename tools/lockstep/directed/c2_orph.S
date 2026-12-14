# Directed lockstep test (core 2, 23 Nov 2026): a load whose read misses the cache is flushed while it waits in X
# (it sits behind a mispredicted branch); the read completes unowned. The right path's load must get its own data.
# C3r4 gave the next load the orphaned read's data (Windows hung at the splash, Quake / SI 8 failed).
# Wrong-path loads walk fresh lines (1 MB+, step 64) so they miss; right-path loads read a table whose values differ.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_orph.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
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
        # table at 0x2000: dword i = i * 0x01010101 + 0x11; fresh area at 0x100000: dword j = 0xDEAD0000 + j
        mov     edi, 0x2000
        xor     ecx, ecx
1:      imul    eax, ecx, 0x01010101
        add     eax, 0x11
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 64
        jb      1b
        mov     edi, 0x100000
        xor     ecx, ecx
2:      lea     eax, [ecx + 0xDEAD0000]
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x4000
        jb      2b
        wbinvd                                  # (no-op on ours; the fresh lines are cold in L1 anyway: 64 KB > 8 KB)
        xor     ebx, ebx                        # checksum
        mov     esi, 0x100000                   # wrong-path pointer (fresh lines)
        xor     ecx, ecx                        # i
        mov     edx, 0x5A5A5A5A                 # branch pattern
3:      ror     edx, 1                          # taken / not taken in an irregular pattern
        jc      4f
        mov     eax, [esi]                      # (path A: a missing load)
        add     esi, 64
        add     ebx, eax
        jmp     5f
4:      mov     eax, [esi + 0x8000]             # (path B: another missing load)
        add     esi, 64
        xor     ebx, eax
5:      mov     edi, ecx
        and     edi, 63
        mov     eax, [0x2000 + edi * 4]         # the right path's load (hit)
        add     ebx, eax
        rol     ebx, 3
        mov     eax, [esi + 4]                  # a load right after (may miss)
        sub     ebx, eax
        inc     ecx
        cmp     ecx, 400
        jb      3b
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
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
