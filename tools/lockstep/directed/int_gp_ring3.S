# Directed lockstep test: INT n from ring 3 through a DPL 0 gate raises #GP (error code
# vector*8+2, EIP at the INT) and nothing more - not a double fault (Windows 95 does this and
# handles the #GP; our core turned every fault during delivery into #DF).
# Run: tools/lockstep/run.sh tools/lockstep/directed/int_gp_ring3.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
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
        .byte   0x66, 0xEA                      # ljmp 0x08:(B + pm32), 32-bit offset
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
        push    0x23                            # to ring 3: SS ESP EFLAGS(IOPL 3) CS EIP
        push    0x6000
        push    0x3002
        push    0x1B
        push    OFFSET r3 + B
        iretd
r3:     mov     ax, 0x23
        mov     ds, ax
        mov     es, ax
        mov     ecx, 0x11111111
        int     0x40                            # DPL 0 gate: #GP(0x202)
        mov     ecx, 0x22222222                 # the #GP handler resumes here
        mov     ebx, edx                        # (the error code it saw)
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

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 1B code32 ring 3
        .quad   0x00CFF2000000FFFF              # 23 data32 ring 3
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x00009A0F0000FFFF              # 30 code16 ring 0, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
gdt_end:
        .org    0x8200                          # the IDT: 08 #DF, 0D #GP, 40 (DPL 0), 41 (DPL 3)
idt:    .org    idt + 8 * 8
        .word   0x9200, 0x08, 0x8E00, 0x000F
        .org    idt + 13 * 8
        .word   0x9000, 0x08, 0x8E00, 0x000F
        .org    idt + 0x40 * 8
        .word   0x9100, 0x08, 0x8E00, 0x000F
        .word   0x9100, 0x08, 0xEE00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .code32
        .org    0x9000                          # #GP: take the error code, step over the INT n
gp:     pop     edx
        add     dword ptr [esp], 2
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
