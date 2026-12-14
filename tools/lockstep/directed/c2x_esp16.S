# An interrupt from ring 3 on a 16-bit stack pushes the whole old ESP (a 486, QEMU, core 3), not SP zero-extended.
# With a 16-bit SS only SP moves, and the upper half of ESP stays what it was (here: after a RETF to ring 3 it keeps
# the ring-0 value, 0001h). INT 20h through a 32-bit gate then pushes ESP = 0001_5FFCh; the handler reads it back.
# Found by the w95diff replay (VMM's Client_ESP: core 2 000001F4, core 3 C13F01F4, record #137727320).
# tools/lockstep/run.sh tools/lockstep/directed/c2x_esp16.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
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
        mov     esp, 0x17000                    # ring 0: ESP's upper half 0001h
        mov     eax, OFFSET B + h20
        mov     [0x2000 + 0x20 * 8], ax
        shr     eax, 16
        mov     [0x2000 + 0x20 * 8 + 6], ax
        mov     word ptr [0x2000 + 0x20 * 8 + 2], 0x08
        mov     word ptr [0x2000 + 0x20 * 8 + 4], 0xEE00
        mov     dword ptr [0x3004], 0x7000      # the TSS: ESP0 7000h, SS0 10h
        mov     dword ptr [0x3008], 0x10
        lidt    [B + idtr]
        mov     ax, 0x28
        ltr     ax
        push    0x23                            # RETF to ring 3: SS 20h | 3 (16-bit, base 20000h), CS 18h | 3
        push    0xABCD6000                      # (only SP is loaded: ESP = 0001_6000h)
        push    0x1B
        push    OFFSET B + r3
        retf
r3:     mov     ebx, esp
        int     0x20                            # through a 32-bit DPL 3 gate to ring 0
h20:    mov     eax, [esp + 12]                 # the pushed old ESP
        mov     ecx, [esp + 16]                 # ... and SS
e1:     mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done

        .p2align 4
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code32 ring 0
        .quad   0x00CF93000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFB000000FFFF              # 18 code32 ring 3
        .quad   0x0000F3020000FFFF              # 20 data16 ring 3: base 20000h, limit FFFFh, B = 0
        .word   0x0067, 0x3000                  # 28 TSS (32-bit, available) at 3000h
        .byte   0x00, 0x89, 0x00, 0x00
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   0x20 * 8 + 7
        .long   0x2000
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
