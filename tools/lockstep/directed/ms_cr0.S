# Directed lockstep test (mode switching): CR0's bits written and read back in real and protected mode. MOV CR0 with
# MP / EM / TS / NE / ET combinations (ET cleared: a 486 keeps it set), WP / AM, CD / NW; MOV r32,CR0,
# SMSW r16 / r32 / m16; LMSW (only bits 0-3, cannot clear PE); CLTS. #NM in real mode: ESC with EM, WAIT with MP and
# TS, ESC with TS (the IVT handler clears EM / TS and returns to the instruction).
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_cr0.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        cld
        mov     eax, cr0                        # CD / NW off: QEMU resets CR0 to 60000010h, our cores to 10h
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     word ptr [7 * 4], OFFSET nm
        mov     word ptr [7 * 4 + 2], 0xF000
        xor     bp, bp                          # #NM count
        push    cs
        pop     es
        mov     si, OFFSET vals
        # each value: MOV CR0, read back three ways
1:      mov     eax, es:[si]
        cmp     eax, 0xFFFFFFFF
        je      2f
        mov     cr0, eax
        mov     ebx, cr0
        smsw    cx
        smsw    edx
        smsw    word ptr [0x600]
        mov     di, [0x600]
        add     si, 4
        jmp     1b
2:      mov     eax, 0x00000010
        mov     cr0, eax
        # LMSW: low 4 bits only
        mov     ax, 0xFFFE
        lmsw    ax
        mov     ebx, cr0
        mov     ax, 0x0000
        lmsw    ax
        mov     ecx, cr0
        mov     word ptr [0x602], 0x000A
        lmsw    [0x602]
        mov     edx, cr0
        clts
        mov     esi, cr0
        mov     eax, 0x10
        mov     cr0, eax
        # #NM: ESC with EM
        mov     eax, 0x14
        mov     cr0, eax
        fninit
        mov     ebx, cr0
        # WAIT with MP + TS
        mov     eax, 0x1A
        mov     cr0, eax
        fwait
        mov     ecx, cr0
        # ESC with TS (MP clear)
        mov     eax, 0x18
        mov     cr0, eax
        fnstcw  [0x610]
        mov     edx, cr0
        # WAIT with TS only (MP clear): no #NM
        mov     eax, 0x18
        mov     cr0, eax
        fwait
        mov     esi, cr0
        clts
        # in protected mode: the same reads, LMSW cannot clear PE, CLTS
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      eax, 0x0000002B                 # PE MP TS NE
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + OFFSET pm
        .word   0x08
        .code32
pm:     mov     ebx, cr0
        smsw    cx
        smsw    edx
        mov     ax, 0x10
        mov     ds, ax
        smsw    word ptr [0x600]
        mov     di, [0x600]
        mov     ax, 0x0004
        lmsw    ax                              # PE stays, EM set, MP / TS cleared
        mov     esi, cr0
        clts
        mov     eax, cr0
        and     eax, 0xFFFFFFDB                 # EM / NE off
        mov     cr0, eax
        mov     ebp, cr0
        ljmp    0x18, OFFSET b16
        .code16
b16:    mov     eax, cr0
        and     eax, 0x7FFFFFFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rm
rm:     mov     ebx, cr0
        mov     ax, bp
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

nm:     inc     bp
        push    eax
        mov     eax, cr0
        and     al, 0xF3                        # EM, TS off
        mov     cr0, eax
        pop     eax
        iret

        .p2align 2
vals:   .long   0x00000010, 0x00000000, 0x00000002, 0x00000004, 0x00000008, 0x00000020, 0x0000002E, 0x0000003E
        .long   0x00010010, 0x00040010, 0x00050030, 0x60000010, 0x20000010, 0x00000010
        # (reserved bits 6-15 / 19-28: both cores read them back as 0, QEMU keeps them - left out)
        .long   0xFFFFFFFF
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   0xF0000 + gdt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
