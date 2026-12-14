# Core 2: the TSS I/O permission bitmap at ring 3 outside V86 (IOPL 0) - how Windows checks a 16-bit
# driver's port I/O. Byte / word / dword OUTs (DX and imm8 forms) to harmless ports, some denied, one
# multi-byte OUT straddling a denied port, one port beyond the bitmap (TSS limit). The #GP handler
# counts the faults in ESI, keeps the error code in EBX and resumes at the address in [RESUME].
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_iopm3.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set RESUME, 0x6100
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

        .macro  TRY insn:vararg                 # one OUT with a resume address
        mov     dword ptr ds:[RESUME], OFFSET 9f + B
        \insn
9:
        .endm
r3:     mov     ax, 0x23
        mov     ds, ax
        mov     es, ax
        mov     eax, 0x12345678
        TRY     out     0x84, al                # allowed
        TRY     out     0x85, al                # denied
        mov     dx, 0x86
        TRY     out     dx, al                  # allowed
        mov     dx, 0x84
        TRY     out     dx, eax                 # 84h-87h: 85h denied
        mov     dx, 0x86
        TRY     out     dx, ax                  # 86h-87h: allowed
        mov     dx, 0x88
        TRY     out     dx, eax                 # 88h-8Bh: 8Ah denied
        mov     dx, 0x8B
        TRY     out     dx, al                  # allowed
        mov     dx, 0x3C8
        TRY     out     dx, al                  # allowed (above FFh: the port's high byte counts)
        TRY     out     dx, ax                  # 3C8h-3C9h: 3C9h denied
        mov     dx, 0x3C9
        TRY     out     dx, al                  # denied
        mov     dx, 0x2FF
        TRY     out     dx, al                  # denied
        mov     dx, 0x3FE
        TRY     out     dx, ax                  # 3FEh-3FFh: allowed
        mov     dx, 0x3FF
        TRY     out     dx, al                  # allowed
        mov     dx, 0x800
        TRY     out     dx, al                  # beyond the bitmap (the TSS limit): #GP
        mov     dx, 0x3FF
        TRY     out     dx, ax                  # 3FFh-400h: 400h beyond the limit: #GP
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
        .org    0x9000                          # #GP: count, keep the error code, resume
gp:     pop     ebx
        inc     esi
        mov     eax, ds:[RESUME]
        mov     [esp], eax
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
