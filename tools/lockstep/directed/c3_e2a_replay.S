# Core 3 E2a: G issues a load past older stores in A / X / W (registered addresses), checks a cycle later and, on an
# overlap, W refetches the load's instruction (replay). Stores followed - at once, one instruction later, two stores
# back - by loads of the same, a partly overlapping, a neighbouring, a page-aliased or a page-wrapped address through
# another base register (no forwarding by register); a pointer stored, loaded and followed (a stale pointer would read
# elsewhere). The values change every pass: a stale read shows in the sum. The loop runs past 65,536 cycles so the
# store-wait table (cleared then) lets the replaying loads speculate - and replay - again.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c3_e2a_replay.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set BUF, 0x5000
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
        mov     ebx, BUF
        mov     esi, BUF
        lea     ebp, [esi + 0x1000]
        xor     edx, edx
        mov     eax, 0x11223344
        mov     ecx, 700
        # clear the buffers (two pages)
        xor     edi, edi
2:      mov     dword ptr [BUF + edi * 4], 0
        inc     edi
        cmp     edi, 0x800
        jne     2b
1:      add     eax, 0x01010101
        rol     eax, 3
        # the store in A as the load is in G
        mov     [ebx], eax
        mov     edi, [esi]                      # exact overlap
        add     edx, edi
        mov     [ebx + 1], al
        mov     edi, [esi]                      # byte inside the dword
        xor     edx, edi
        mov     [ebx + 6], ax
        mov     edi, [esi + 4]                  # word ending in the next dword
        sub     edx, edi
        mov     [ebx + 8], eax
        mov     edi, [esi + 4]                  # no overlap
        add     edx, edi
        mov     [ebp], eax
        mov     edi, [esi]                      # another page, same offset (no overlap; the compare says yes)
        add     edx, edi
        # the store in X: one instruction between
        mov     [ebx + 16], eax
        lea     edi, [eax + 1]
        mov     edi, [esi + 16]
        add     edx, edi
        mov     [ebx + 18], ax
        not     edi
        mov     edi, [esi + 16]                 # partly
        xor     edx, edi
        # two stores back: the older one overlaps
        mov     [ebx + 24], eax
        mov     [ebx + 32], edx
        mov     edi, [esi + 24]
        add     edx, edi
        mov     [ebx + 40], ax
        mov     [ebx + 44], al
        mov     edi, [esi + 42]                 # unaligned, across the first store's end
        add     edx, edi
        # a store wrapping into the next page (its last bytes at offset 0 of BUF + 0x1000)
        mov     [ebx + 0xFFE], eax
        mov     edi, [ebp]
        add     edx, edi
        mov     edi, [esi + 0xFFC]
        sub     edx, edi
        # load-op and 16-bit / byte loads
        mov     [ebx + 48], eax
        add     edx, [esi + 48]
        mov     [ebx + 52], ax
        movzx   edi, word ptr [esi + 52]
        add     edx, edi
        mov     [ebx + 56], al
        movsx   edi, byte ptr [esi + 56]
        add     edx, edi
        # a pointer: stored, loaded, followed
        lea     edi, [ebx + 0x100]
        and     eax, 0x3C
        add     edi, eax
        mov     [edi], edx
        mov     [ebx + 60], edi
        mov     edi, [esi + 60]
        mov     edi, [edi]
        add     edx, edi
        mov     eax, edx
        # PUSH then a load of its slot through another register
        push    eax
        mov     edi, [esp]
        add     edx, edi
        mov     edi, esp
        push    edx
        mov     edi, [edi - 4]
        add     edx, edi
        pop     edi
        pop     edi
        rol     edx, 1
        dec     ecx
        jnz     1b
        mov     eax, edx
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
