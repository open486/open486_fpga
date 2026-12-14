# Core 3 (lar4): loading CS or SS sets the descriptor's accessed bit (A, bit 8 of the high dword), as on a 486 and
# core 2 - far JMP / CALL (direct and through a call gate, with its inner SS), RETF and IRET (same level and to an
# outer level: CS and SS), an interrupt through an IDT gate (CS, and the inner SS from the TSS). Core 3 set A only
# for data-segment loads. The GDT is in RAM (1000h) with A clear; after each transfer the descriptor's high dword is
# read back into a register. `lockstep-expect` checks the 486 values; `lockstep-accept` lines list where QEMU leaves
# A clear (it sets A on some of these loads only).
# tools/lockstep/run.sh tools/lockstep/directed/c3x_accbit.S pm32
# lockstep-expect: eax 00cf9b00 a1
# lockstep-expect: eax 00cf9b00 a2
# lockstep-expect: eax 00cf9b00 a3
# lockstep-expect: eax 00cf9b00 a4
# lockstep-expect: eax 00cffb00 a5
# lockstep-expect: ecx 00cff300 a5
# lockstep-expect: eax 00cf9b00 a6
# lockstep-expect: ecx 00cf9300 a6
# lockstep-expect: eax 00cf9b00 a7
# lockstep-expect: eax 00cffb00 a8
# lockstep-expect: ecx 00cff300 a8
# lockstep-expect: eax 00cf9b00 a9
# lockstep-expect: ecx 00cf9300 a9
# lockstep-accept: eax cf9b00 cf9a00    (QEMU: no A on the far JMP's CS)
# lockstep-accept: ecx cff300 cff200    (QEMU: no A on the SS of a RETF to an outer level)
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set G, 0x1000                          # the GDT in RAM
        .set I, 0x2000                          # the IDT in RAM
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr0]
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
        mov     esi, OFFSET B + gdt                    # the GDT and the IDT into RAM
        mov     edi, G
        mov     ecx, (gdt_end - gdt) / 4
        rep movsd
        mov     esi, OFFSET B + idt
        mov     edi, I
        mov     ecx, (idt_end - idt) / 4
        rep movsd
        mov     eax, OFFSET B + t8
        mov     [G + 0x70], ax
        shr     eax, 16
        mov     [G + 0x76], ax
        mov     eax, OFFSET B + h90
        mov     [G + 0x90], ax
        shr     eax, 16
        mov     [G + 0x96], ax
        mov     eax, OFFSET B + h20
        mov     [I + 0x20 * 8], ax
        shr     eax, 16
        mov     [I + 0x20 * 8 + 6], ax
        mov     eax, OFFSET B + h21
        mov     [I + 0x21 * 8], ax
        shr     eax, 16
        mov     [I + 0x21 * 8 + 6], ax
        mov     dword ptr [0x3004], 0x7000      # the TSS: ESP0, SS0 58h
        mov     dword ptr [0x3008], 0x58
        lgdt    [B + gdtr]
        lidt    [B + idtr]
        mov     ax, 0x60
        ltr     ax
        xor     eax, eax
        xor     ecx, ecx
        .byte   0xEA                            # far JMP to 18h
        .long   B + t1
        .word   0x18
t1:     mov     eax, [G + 0x18 + 4]
a1:     .byte   0x9A                            # far CALL to 20h (RETF back to 18h)
        .long   B + t2
        .word   0x20
        jmp     t3
t2:     mov     eax, [G + 0x20 + 4]
a2:     retf
t3:     pushfd                                  # IRET to 28h (same level)
        push    0x28
        push    OFFSET B + t4
        iretd
t4:     mov     eax, [G + 0x28 + 4]
a3:     int     0x21                            # an interrupt gate to 30h (same level); IRET back to 28h
        mov     ebx, eax
        push    0x43                            # RETF to ring 3: SS 40h | 3, CS 38h | 3
        push    0x6000
        push    0x3B
        push    OFFSET B + r3
        retf
r3:     mov     eax, ss:[G + 0x38 + 4]
        mov     ecx, ss:[G + 0x40 + 4]
a5:     int     0x20                            # from ring 3 through a DPL 3 gate to 50h, inner SS 58h (the TSS)
h20:    mov     eax, ss:[G + 0x50 + 4]          # (ring 0)
        mov     ecx, ss:[G + 0x58 + 4]
a6:     mov     ax, 0x10
        mov     ds, ax
        mov     ss, ax
        mov     esp, 0x7000
        .byte   0x9A                            # far CALL through a call gate (70h) to 68h, same level
        .long   0
        .word   0x70
        jmp     t9
t8:     mov     eax, [G + 0x68 + 4]
a7:     retf
t9:     mov     dword ptr [0x3004], 0x6800      # the TSS's ring 0 stack: 98h
        mov     dword ptr [0x3008], 0x98
        push    0x83                            # RETF to ring 3 again: SS 80h | 3, CS 78h | 3
        push    0x6000
        push    0x7B
        push    OFFSET B + r4
        retf
r4:     mov     eax, ss:[G + 0x78 + 4]
        mov     ecx, ss:[G + 0x80 + 4]
a8:     .byte   0x9A                            # far CALL through a DPL 3 call gate (90h) to ring 0: 88h, SS 98h
        .long   0
        .word   0x93
h90:    mov     eax, ss:[G + 0x88 + 4]
        mov     ecx, ss:[G + 0x98 + 4]
a9:     mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done
h21:    mov     eax, [G + 0x30 + 4]             # INT 21h (ring 0, 30h)
a4:     iretd

        .p2align 4
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code32 (A set)
        .quad   0x00CF93000000FFFF              # 10 data32 (A set)
        .quad   0x00CF9A000000FFFF              # 18 code32, A clear: far JMP
        .quad   0x00CF9A000000FFFF              # 20 far CALL
        .quad   0x00CF9A000000FFFF              # 28 IRET
        .quad   0x00CF9A000000FFFF              # 30 INT 21h's gate
        .quad   0x00CFFA000000FFFF              # 38 ring 3 code: RETF to an outer level
        .quad   0x00CFF2000000FFFF              # 40 ring 3 data: its SS
        .quad   0x00CF9B000000FFFF              # 48 (A set, unused)
        .quad   0x00CF9A000000FFFF              # 50 INT 20h's gate (from ring 3)
        .quad   0x00CF92000000FFFF              # 58 ring 0 stack from the TSS (INT 20h)
        .word   0x0067, 0x3000                  # 60 TSS (32-bit, available) at 3000h
        .byte   0x00, 0x89, 0x00, 0x00
        .quad   0x00CF9A000000FFFF              # 68 a call gate's target (same level)
        .word   0, 0x68, 0x8C00, 0              # 70 call gate (DPL 0) to 68:t8 (the offset written above)
        .quad   0x00CFFA000000FFFF              # 78 ring 3 code (second RETF)
        .quad   0x00CFF2000000FFFF              # 80 ring 3 data
        .quad   0x00CF9A000000FFFF              # 88 ring 0 code: the DPL 3 call gate's target
        .word   0, 0x88, 0xEC00, 0              # 90 call gate (DPL 3) to 88:h90
        .quad   0x00CF92000000FFFF              # 98 ring 0 stack for the call gate (TSS SS0 after INT 20h)
gdt_end:
        .p2align 4
idt:    .org    idt + 0x20 * 8
        .word   0, 0x50, 0xEE00, 0              # 20: DPL 3 interrupt gate to 50h:h20
        .word   0, 0x30, 0x8E00, 0              # 21: to 30h:h21
idt_end:
gdtr0:  .word   gdt_end - gdt - 1
        .long   B + gdt
gdtr:   .word   gdt_end - gdt - 1
        .long   G
idtr:   .word   idt_end - idt - 1
        .long   I
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
