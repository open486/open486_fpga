# Directed lockstep test: system instructions with memory operands, as extenders use them. LMSW m16 that sets PE (then
# the far JMP must reach the PM selector), LGDT / LIDT m16:24 (no 66: the base's high byte ignored) and m16:32 (66),
# SGDT / SIDT m (16- and 32-bit), LLDT m16, LTR m16, SLDT / STR m16, LAR / LSL r, m16, VERR / VERW m16, ARPL m16,
# MOV Sreg, m16 / MOV m16, Sreg, with the values read back into registers.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_sysmem.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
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
        mov     es, ax
        push    cs
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        mov     dword ptr [0x2000], 0x0000FFFF  # LDT entry 0: data, base 10000h
        mov     dword ptr [0x2004], 0x00009301
        # GDTR images: 16-bit LGDT with a garbage high byte, 32-bit LGDT
        mov     word ptr [0x600], gdt_end - gdt - 1
        mov     dword ptr [0x602], 0xAB000000 + GDT
        mov     word ptr [0x610], gdt_end - gdt - 1
        mov     dword ptr [0x612], GDT
        mov     word ptr [0x620], 0x3FF
        mov     dword ptr [0x622], 0x55000000
        lgdt    [0x600]                         # base 000800h (24 bits)
        sgdt    [0x630]
        mov     eax, [0x632]
        .byte   0x66
        sgdt    [0x640]
        mov     ebx, [0x642]
        .byte   0x66
        lgdt    [0x610]
        lidt    [0x620]                         # base 0 (24 bits)
        sidt    [0x650]
        mov     ecx, [0x652]
        .byte   0x66
        sidt    [0x660]
        mov     edx, [0x662]
        # LMSW m16 sets PE
        smsw    [0x670]
        or      word ptr [0x670], 1
        lmsw    [0x670]
        smsw    si
        ljmp    0x18, OFFSET p16                # (PE must be on: selector 18h, not segment 18h)
p16:    mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     word ptr [0x680], 0x28
        mov     ds, [0x680]                     # MOV DS, m16
        mov     ebx, [0x10]                     # base 10000h + 10h
        mov     ax, 0x20
        mov     ds, ax
        mov     [0x682], ds                     # MOV m16, DS
        mov     cx, [0x682]
        mov     word ptr [0x684], 0x30          # the LDT descriptor
        lldt    [0x684]
        sldt    [0x686]
        mov     dx, [0x686]
        mov     word ptr [0x688], 0x38          # the TSS descriptor
        ltr     [0x688]
        str     [0x68A]
        mov     di, [0x68A]
        mov     word ptr [0x68C], 0x28
        lar     eax, [0x68C]
        lsl     ebx, [0x68C]
        verr    [0x68C]
        setz    cl
        verw    [0x68C]
        setz    ch
        mov     word ptr [0x68E], 0x18
        verw    [0x68E]                         # code: not writable
        setz    dl
        verr    [0x68E]
        setz    dh
        mov     word ptr [0x690], 0x28
        mov     si, 0x0003
        arpl    [0x690], si
        setz    al
        mov     si, [0x690]
        mov     word ptr [0x692], 0x04          # the LDT's first entry (TI = 1, RPL 0)
        lar     eax, [0x692]
        mov     es, [0x692]
        mov     edi, es:[0x20]                  # LDT entry 0: base 10000h
        mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rm
rm:     xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
        .quad   0x000093010000FFFF              # 28: 16-bit data, base 10000h
        .quad   0x0000820020000007              # 30: LDT at 2000h, one entry
        .quad   0x0000890030000067              # 38: TSS at 3000h (available 386 TSS)
gdt_end:
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
