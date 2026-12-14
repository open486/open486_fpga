# Directed lockstep test (core 2, 23 Nov 2026): MUL / IMUL / DIV / IDIV with a memory operand whose load misses the
# cache (it leaves A with its read in flight and waits in X). C3r4 started the multiply/divide unit before the data
# was in: DOS showed "-1 KBytes available", Windows hung at the splash, Wolf3D / Prince / Quake failed.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_mdmiss.S pm32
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
        mov     edi, 0x100000                   # fresh area: dword j = j * 2654435761 | 1 (never 0: divisors)
        xor     ecx, ecx
1:      imul    eax, ecx, 0x9E3779B1
        or      eax, 0x10001
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x10000
        jb      1b
        xor     ebx, ebx
        mov     esi, 0x100000
        xor     ecx, ecx
2:      mov     eax, ecx
        add     eax, 12345
        xor     edx, edx
        div     dword ptr [esi]                 # a missing load
        add     ebx, eax
        add     ebx, edx
        mov     ax, 0x4321
        mov     dx, 0x0012
        div     word ptr [esi + 0x44]
        add     ebx, eax
        mov     eax, ecx
        mul     dword ptr [esi + 0x88]
        add     ebx, eax
        xor     ebx, edx
        mov     eax, 0x7FFF1234
        imul    dword ptr [esi + 0xCC]
        add     ebx, edx
        mov     al, 200
        mul     byte ptr [esi + 0x111]
        add     ebx, eax
        mov     eax, ecx
        cdq
        idiv    dword ptr [esi + 0x154]
        add     ebx, eax
        rol     ebx, 3
        add     esi, 0x198
        and     esi, 0x13FFFC
        inc     ecx
        cmp     ecx, 300
        jb      2b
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
