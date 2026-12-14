# Directed lockstep test (core 2, 21 Nov 2026): OUT through the TSS I/O permission bitmap in V86 mode - on the board
# a DOS VM's write of ASVGA ENABLE (OUT 1CEh / 1CFh, which Windows' VDD denies in the bitmap) reached the hardware.
# Ports 1CEh and 1CFh denied; byte / word / dword OUTs (DX form) allowed and denied around them; the #GP handler counts
# the faults in ESI, keeps the error code in EBX and resumes at [RESUME]; INT 41h from V86 (IOPL 0: #GP) ends it.
# PAGING: the TSS is at linear 30000h, which the page table maps to physical 20000h (bitmap: 1CEh / 1CFh denied);
# physical 30000h holds the same TSS with every port allowed - a CPU that read the bitmap without translating
# would let the OUTs through.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_iopm_out_pg.S real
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
        cld                                     # the TSS (with the bitmap) -> physical 20000h, and a copy with
        mov     esi, B + 0x8000                 # every port allowed at physical 30000h
        mov     edi, 0x20000
        mov     ecx, 0x40
        rep     movsd
        mov     esi, B + 0x8000
        mov     edi, 0x30000
        mov     ecx, 0x40
        rep     movsd
        mov     edi, 0x30000 + 0x68
        xor     eax, eax
        mov     ecx, 0x80 / 4
        rep     stosd
        mov     edi, 0x10000                    # page directory: one table at 11000h
        mov     ecx, 0x400
        rep     stosd
        mov     dword ptr [0x10000], 0x11007
        mov     edi, 0x11000                    # the table: identity 0-4 MB, but linear 30000h -> physical 20000h
        mov     eax, 0x00000007
        mov     ecx, 0x400
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     dword ptr [0x11000 + 0x30 * 4], 0x20007
        mov     eax, 0x10000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      mov     ax, 0x28
        ltr     ax
        xor     esi, esi
        xor     ebx, ebx
        # to V86: GS FS DS ES SS ESP EFLAGS(VM, IOPL 0) CS EIP
        push    0
        push    0
        push    0
        push    0
        push    0
        push    0x6000
        push    0x00020002
        push    0xF000
        push    OFFSET v86
        iretd

        .macro  TRY insn:vararg                 # one OUT with a resume address (V86: offset in F000)
        mov     word ptr ds:[RESUME], OFFSET 9f
        \insn
9:
        .endm
        .code16
v86:    xor     ax, ax
        mov     ds, ax
        mov     eax, 0x00000004                 # (index 4 = ASVGA ENABLE; data 0 = off: what the VGA BIOS writes)
        mov     dx, 0x1CC
        TRY     out     dx, al                  # allowed
        TRY     out     dx, ax                  # 1CCh-1CDh: allowed
        TRY     out     dx, eax                 # 1CCh-1CFh: 1CEh, 1CFh denied
        mov     dx, 0x1CD
        TRY     out     dx, ax                  # 1CDh-1CEh: 1CEh denied
        mov     dx, 0x1CE
        TRY     out     dx, al                  # denied
        TRY     out     dx, ax                  # denied (the VGA BIOS's form)
        TRY     out     dx, eax                 # denied
        mov     dx, 0x1CF
        TRY     out     dx, al                  # denied
        TRY     out     dx, ax                  # 1CFh-1D0h: denied
        mov     dx, 0x1D0
        TRY     out     dx, al                  # allowed
        TRY     out     dx, ax                  # allowed
        mov     dx, 0x1CE                       # the same with the immediate-index pair the BIOS uses
        mov     ax, 4
        TRY     out     dx, ax                  # denied
        inc     dx
        xor     ax, ax
        TRY     out     dx, ax                  # denied
        mov     ecx, 0x22222222
        mov     word ptr ds:[RESUME], 0xFFFF    # (the handler: the end)
        int     0x41                            # IOPL 0 in V86: #GP(0) - the handler ends the test
        .code32
v86end: mov     ax, 0x10                        # (from the #GP handler, ring 0)
        mov     ds, ax
        .byte   0xEA
        .long   rm16
        .word   0x30
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     eax, 0x7FFFFFFE                 # paging and protection off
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
        .org    tss + 0x68                      # the bitmap: 1CEh and 1CFh denied (byte 39h, bits 6 and 7)
        .fill   0x39, 1, 0
        .byte   0xC0
        .fill   0x80 - 0x3A, 1, 0
        .byte   0xFF
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 1B code32 ring 3
        .quad   0x00CFF2000000FFFF              # 23 data32 ring 3
        .word   0x00E8, 0x0000                  # 28 TSS (32-bit, available) at linear 30000h, limit E8h
        .byte   0x03, 0x89, 0x00, 0x00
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
gp:     pop     ebx                             # (from V86: DS is null here - load our own)
        mov     ax, 0x10
        mov     ds, ax
        cmp     word ptr ds:[RESUME], 0xFFFF    # INT 41h in V86 (IOPL 0: #GP(0)): the end
        je      v86end
        inc     esi
        movzx   eax, word ptr ds:[RESUME]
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
