# Core 3 (14 Dec 2026): string I/O (REP OUTS / REP INS) through the TSS I/O permission bitmap at ring 3, IOPL 0 -
# a DOS extender's program under Windows 95 (Mortal Kombat 2's palette load to 3C9h: the screens it fades in stayed
# black under Windows only). Port 3C9h (and 85h) denied: every repeat faults (#GP, error 0), and the #GP handler does
# what Windows' VMM does: one iteration of the instruction at ring 0 (ESI / EDI and ECX stepped, DF honoured), then
# back to the same instruction, or past it when ECX reaches 0. Allowed ports run the string through without a fault.
# Byte / word / dword, DF 0 and 1, 32- and 16-bit addressing (ESI vs SI, ECX vs CX), no REP. (REP with ECX 0 to a
# denied port faults on both the model and QEMU; not tested.)
# Before each instruction the test stores what it is in [OPD] (size 1/2/4, bit 3 IN, bit 4 16-bit addressing,
# bit 5 REP) and the address after it in [RESUME]; the handler counts the faults in [FAULTS] (EBP at the end).
# Run: tools/lockstep/run.sh tools/lockstep/directed/c3_iopm_rep.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set RESUME, 0x6100
        .set LASTEIP, 0x6104
        .set BUF, 0x5000
        .set OPD, 0x6108
        .set FAULTS, 0x610C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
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
        mov     ax, 0x28
        ltr     ax
        xor     esi, esi
        xor     ebx, ebx
        push    0x23                            # to ring 3: SS ESP EFLAGS(IOPL 0) CS EIP
        push    0x6000
        push    0x0002
        push    0x1B
        push    OFFSET r3 + B
        iretd

        .macro  T opd, insn:vararg              # one string I/O instruction, described for the handler
        mov     dword ptr ds:[OPD], \opd
        mov     dword ptr ds:[RESUME], OFFSET 9f + B
        \insn
9:
        .endm
        .set IN, 8
        .set A16, 16
        .set REP, 32
r3:     mov     ax, 0x23
        mov     ds, ax
        mov     es, ax
        mov     dword ptr ds:[FAULTS], 0
        mov     edi, BUF                        # the data to send: 00 01 02 ... 3F, 00 01 ... (DAC values are
        mov     ecx, 64                         #  6 bits: QEMU's DAC returns 8, a VGA 6)
        mov     eax, 0x03020100
1:      mov     [edi], eax
        add     eax, 0x04040404
        and     eax, 0x3F3F3F3F
        add     edi, 4
        loop    1b
        cld
        mov     dx, 0x3C8
        mov     al, 0x10
        out     dx, al                          # allowed: DAC write index 10h
        mov     dx, 0x3C9
        mov     esi, BUF
        mov     ecx, 12
        T 1+REP, rep outsb                      # 3C9h denied: 12 faults (4 palette entries)
        mov     dx, 0x85
        mov     esi, BUF + 3
        mov     ecx, 5
        T 2+REP, rep outsw                      # 85h-86h: 85h denied
        mov     dx, 0x88
        mov     esi, BUF + 1
        mov     ecx, 3
        T 4+REP, rep outsd                      # 88h-8Bh: 8Ah denied
        mov     dx, 0x84
        mov     esi, BUF
        mov     ecx, 7
        T 1+REP, rep outsb                      # 84h allowed: no fault
        mov     dx, 0x85
        mov     ecx, 4
        T 1, outsb                              # no REP: one fault, ECX kept
        std
        mov     dx, 0x3C9
        mov     esi, BUF + 40
        mov     ecx, 6
        T 1+REP, rep outsb                      # DF 1: ESI goes down (2 entries)
        cld
        mov     esi, 0xABCD0000 + BUF + 20      # 16-bit addressing: SI and CX only
        mov     ecx, 0x12340006
        T 1+REP+A16, addr16 rep outsb           # (2 entries)
        mov     dx, 0x3C7
        mov     al, 0x10
        out     dx, al                          # allowed: DAC read index 10h
        mov     dx, 0x3C9
        mov     edi, BUF + 0x100
        mov     ecx, 9
        T 1+REP+IN, rep insb                    # denied: 9 faults, entries 10h-12h back
        mov     edi, 0x55AA0000 + BUF + 0x110
        mov     ecx, 0x00010003
        T 1+REP+IN+A16, addr16 rep insb         # entry 13h, 16-bit addressing
        mov     eax, [BUF + 0x100]
        mov     ebx, [BUF + 0x104]
        mov     ebp, ds:[FAULTS]
        mov     edx, [BUF + 0x108]
        mov     ecx, 0x22222222
        int     0x41                            # DPL 3 gate: back to ring 0, then real mode
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .org    0x8000                          # the TSS: ESP0, SS0, I/O map base 68h; ports 0-3FFh
tss:    .long   0, 0x7000, 0x10
        .fill   22, 4, 0
        .word   0, 0x68
        .org    tss + 0x68                      # the bitmap: 85h 8Ah 2FFh 3C9h denied
        .fill   0x10, 1, 0
        .byte   0x20, 0x04
        .fill   0x5F - 0x12, 1, 0
        .byte   0x80
        .fill   0x79 - 0x60, 1, 0
        .byte   0x02
        .fill   0x80 - 0x7A, 1, 0
        .byte   0xFF
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 1B code32 ring 3
        .quad   0x00CFF2000000FFFF              # 23 data32 ring 3
        .word   0x00E8, 0x8000                  # 28 TSS (32-bit, available) at F8000, limit E8h
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x00009A0F0000FFFF              # 30 code16 ring 0, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
gdt_end:
        .org    0x8200                          # the IDT: 08 #DF, 0D #GP, 41 (DPL 3)
idt:    .org    idt + 8 * 8
        .word   0x9200, 0x08, 0x8E00, 0x000F
        .org    idt + 13 * 8
        .word   0x9000, 0x08, 0x8E00, 0x000F
        .org    idt + 0x41 * 8
        .word   0x9100, 0x08, 0xEE00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .code32
        .org    0x9000                          # #GP: one iteration of the string I/O at ring 0, as the VMM
gp:     add     esp, 4                          # (the error code)
        pushad                                  # EDI +0, ESI +4, ECX +24, EDX +20; EIP +32, EFLAGS +40
        inc     dword ptr ds:[FAULTS]
        mov     eax, [esp + 32]
        mov     ds:[LASTEIP], eax
        mov     ecx, ds:[OPD]
        test    cl, A16                         # the memory address: ESI / EDI, or SI / DI
        jz      1f
        movzx   esi, si
        movzx   edi, di
1:      test    cl, IN
        jnz     in1
        mov     eax, [esi]                      # OUTS: send 1, 2 or 4 bytes from [ESI]
        test    cl, 1
        jz      2f
        out     dx, al
        jmp     3f
2:      test    cl, 2
        jz      21f
        out     dx, ax
        jmp     3f
21:     out     dx, eax
3:      lea     ebx, [esp + 4]                  # the register to step: the saved ESI
        jmp     step
in1:    in      al, dx                          # INS (bytes only here)
        mov     [edi], al
        mov     ebx, esp                        # the saved EDI
step:   mov     eax, ecx
        and     eax, 7                          # the size
        test    dword ptr [esp + 40], 0x400     # DF
        jz      4f
        neg     eax
4:      test    cl, A16
        jz      5f
        add     [ebx], ax
        jmp     6f
5:      add     [ebx], eax
6:      test    cl, REP
        jz      past
        test    cl, A16
        jz      7f
        dec     word ptr [esp + 24]
        jnz     same
        jmp     past
7:      dec     dword ptr [esp + 24]
        jnz     same
past:   mov     eax, ds:[RESUME]
        mov     [esp + 32], eax
same:   popad
        iretd
        .org    0x9100                          # INT 41h: to the 16-bit code segment, then real mode
fin:    .byte   0xEA
        .long   rm16
        .word   0x30
        .org    0x9200                          # #DF (wrong): stop here
df:     mov     ecx, 0xDFDFDFDF
        jmp     df
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
