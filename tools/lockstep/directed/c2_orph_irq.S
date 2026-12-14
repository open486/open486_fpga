# Self-checking test (core 2, 23 Nov 2026): timer interrupts land while loads that miss the cache wait in X.
# The interrupt flushes X with the read in flight; the handler's own loads must still get their own data.
# POST: B0 = pass; BF = a handler load saw a wrong value (EBX = count, [0x6010] = the bad value); BE = main loop's
# checksum differs between the IRQ-off and IRQ-on passes. Run in sim/pc_soc (Verilator), no lockstep (IRQ timing).
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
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
        mov     eax, offset irq0 + B            # the IDT in RAM (0x7800): vector 0x20 = irq0
        mov     word ptr [0x7800 + 0x20 * 8], ax
        mov     word ptr [0x7800 + 0x20 * 8 + 2], 0x08
        mov     word ptr [0x7800 + 0x20 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x7800 + 0x20 * 8 + 6], ax
        lidt    [B + idtr]
        mov     dword ptr [0x6000], 0x13572468  # the handler's constants
        mov     dword ptr [0x6004], 0x9ABCDEF0
        mov     dword ptr [0x6008], 0           # bad count
        mov     dword ptr [0x600C], 0           # IRQs taken
        mov     edi, 0x100000                   # fresh area: dword j = j * 3 + 7
        xor     ecx, ecx
1:      lea     eax, [ecx + ecx * 2 + 7]
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x10000
        jb      1b
        # PIC: IRQ0 -> vector 0x20, only IRQ0 unmasked; PIT channel 0: rate generator
        mov     al, 0x11
        out     0x20, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0xFF
        out     0xA1, al
        call    loop_main                       # pass 1: no interrupts
        mov     [0x6020], ebx
        mov     al, 0x34
        out     0x43, al
        mov     al, 37                          # (a short, odd period)
        out     0x40, al
        xor     al, al
        out     0x40, al
        sti
        call    loop_main                       # pass 2: interrupts
        cli
        mov     [0x6024], ebx
        cmp     dword ptr [0x6008], 0
        jne     bad
        mov     eax, [0x6020]
        cmp     eax, [0x6024]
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
loop_main:                                      # walks fresh lines (misses), checksum in EBX
        xor     ebx, ebx
        mov     esi, 0x100000
        xor     ecx, ecx
2:      mov     eax, [esi]
        add     ebx, eax
        mov     eax, [esi + 0x40]
        xor     ebx, eax
        rol     ebx, 5
        add     esi, 0x84
        and     esi, 0x13FFFC
        inc     ecx
        cmp     ecx, 6000
        jb      2b
        ret
irq0:   push    eax
        push    edx
        mov     eax, [0x6000]                   # the first loads after the flush: must be the constants
        mov     edx, [0x6004]
        cmp     eax, 0x13572468
        jne     3f
        cmp     edx, 0x9ABCDEF0
        je      4f
3:      inc     dword ptr [0x6008]
        mov     [0x6010], eax
        mov     [0x6014], edx
4:      inc     dword ptr [0x600C]
        mov     al, 0x20
        out     0x20, al
        pop     edx
        pop     eax
        iretd
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   0x17
        .long   B + gdt
        .p2align 3
idtr:   .word   0x21 * 8 - 1
        .long   0x7800
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
