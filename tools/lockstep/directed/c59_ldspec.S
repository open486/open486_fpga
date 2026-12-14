# T59 LDSPEC: a load whose address is being added goes ahead of a plain store (MOV / PUSH) in X without the overlap
# compare; on an overlap W refetches after the store. Each store is followed at once by a load of the same, a
# partly overlapping, a neighbouring or a page-aliased address through another base register (no forwarding by
# register), and the store's value changes every pass: a stale read shows in the sums.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c59_ldspec.S pm32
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
        mov     ecx, 64
        # clear the buffers
        xor     edi, edi
2:      mov     dword ptr [BUF + edi * 4], 0
        mov     dword ptr [BUF + 0x1000 + edi * 4], 0
        inc     edi
        cmp     edi, 16
        jne     2b
1:      add     eax, 0x01010101
        rol     eax, 3
        mov     [ebx], eax                      # exact overlap
        mov     edi, [esi]
        add     edx, edi
        mov     [ebx + 1], al                   # byte inside the dword
        mov     edi, [esi]
        xor     edx, edi
        mov     [ebx + 3], ax                   # word crossing into the next dword
        mov     edi, [esi + 4]
        add     edx, edi
        mov     [ebx + 8], eax                  # the next dword but one: no overlap
        mov     edi, [esi + 4]
        add     edx, edi
        mov     [ebx + 6], ax                   # word ending in the next dword: load of the dword before
        mov     edi, [esi + 4]
        sub     edx, edi
        mov     [ebp], eax                      # another page, same offset (no overlap; the compare says yes)
        mov     edi, [esi]
        add     edx, edi
        mov     edi, [ebp]
        add     edx, edi
        mov     [ebx + 2], eax                  # dword load after a dword store, both unaligned
        mov     edi, [esi + 1]
        xor     edx, edi
        mov     [ebx], eax
        add     edx, [esi]                      # an ALU load (issues early, does not pass X)
        mov     [ebx + 12], al
        movzx   edi, byte ptr [esi + 12]
        add     edx, edi
        mov     [ebx + 12], ax
        mov     di, [esi + 12]                  # 16-bit load
        add     edx, edi
        push    eax                             # PUSH then a load of its slot through another register
        lea     edi, [esp]
        push    edx
        mov     edi, [esp + 4 - 4]
        add     edx, edi
        pop     edi
        pop     edi
        sub     esp, 4
        mov     edi, esp
        add     esp, 4
        push    eax
        mov     edi, [edi]                      # (the slot PUSH writes)
        add     edx, edi
        pop     edi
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
