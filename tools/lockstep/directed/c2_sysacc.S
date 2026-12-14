# Directed lockstep test (core 2, 23 Nov 2026, task 32): system accesses are supervisor accesses, and FWAIT's #NM.
# 1. CPU_DIFFERENCES T9: the GDT, IDT and TSS sit on supervisor-only pages (U/S = 0). From ring 3: MOV DS / ES
#    (descriptor read + accessed-bit write), LAR / LSL / VERR / VERW, INT 41h (IDT gate, TSS ESP0, CS descriptor).
#    A 486 (and QEMU) makes these as supervisor accesses: no #PF. Core 2 made them at CPL 3 and page-faulted
#    (the #PF handler records CR2 in EBP, the error code in EDX, and ends the test).
# 2. CPU_DIFFERENCES P4: FWAIT with CR0.MP = 1 and TS = 1 raises #NM (the handler counts in EDI, CLTS, retries);
#    TS alone, EM + TS with MP = 0, EM + MP without TS: no #NM.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_sysacc.S real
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
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        cld                                     # GDT -> 40000h, IDT -> 41000h, TSS -> 42000h
        mov     esi, B + 0x8100
        mov     edi, 0x40000
        mov     ecx, 0x100 / 4
        rep     movsd
        mov     esi, B + 0x8200
        mov     edi, 0x41000
        mov     ecx, 0x300 / 4
        rep     movsd
        mov     esi, B + 0x8000
        mov     edi, 0x42000
        mov     ecx, 0x68 / 4
        rep     movsd
        mov     edi, 0x10000                    # page directory: one table at 11000h
        xor     eax, eax
        mov     ecx, 0x400
        rep     stosd
        mov     dword ptr [0x10000], 0x11007
        mov     edi, 0x11000                    # identity 0-4 MB, user pages ...
        mov     eax, 0x00000007
        mov     ecx, 0x400
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     dword ptr [0x11000 + 0x40 * 4], 0x40003     # ... except the GDT, IDT, TSS: supervisor only
        mov     dword ptr [0x11000 + 0x41 * 4], 0x41003
        mov     dword ptr [0x11000 + 0x42 * 4], 0x42003
        mov     eax, 0x10000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      lgdt    [B + gdtr2]
        lidt    [B + idtr2]
        mov     ax, 0x10
        mov     ds, ax
        mov     ss, ax
        mov     ax, 0x28
        ltr     ax
        xor     ebp, ebp
        xor     edx, edx
        xor     edi, edi
        mov     esi, 0x11111111
        push    0x23                            # to ring 3: SS ESP EFLAGS CS EIP
        push    0x6000
        push    0x0002
        push    0x1B
        push    OFFSET r3 + B
        iretd
r3:     mov     ax, 0x43                        # ring-3 data, not yet accessed: read + accessed-bit write
        mov     ds, ax
        mov     ax, 0x4B
        mov     es, ax
        mov     esi, 0x22222222
        mov     ax, 0x53                        # (not accessed: LAR / LSL / VERR / VERW only read it)
        lar     ebx, eax
        lsl     ecx, eax
        verr    ax
        setz    dl
        verw    ax
        setz    dh
        mov     esi, 0x33333333
        int     0x41                            # DPL 3 gate: IDT read, TSS ESP0 read, CS descriptor read
        .org    0x7000
fwt:    mov     esi, 0x44444444                 # (ring 0, from INT 41h) FWAIT and CR0.EM / MP / TS
        mov     eax, cr0
        and     al, 0xF1
        or      al, 0x0A                        # MP + TS: #NM
        mov     cr0, eax
        fwait
        mov     eax, cr0
        and     al, 0xF1
        or      al, 0x08                        # TS alone: no #NM
        mov     cr0, eax
        fwait
        mov     eax, cr0
        and     al, 0xF1
        or      al, 0x0C                        # EM + TS, MP = 0: no #NM
        mov     cr0, eax
        fwait
        mov     eax, cr0
        and     al, 0xF1
        or      al, 0x06                        # EM + MP, no TS: no #NM
        mov     cr0, eax
        fwait
        mov     eax, cr0
        or      al, 0x0E                        # EM + MP + TS: #NM
        mov     cr0, eax
        wait
        mov     eax, cr0
        and     al, 0xF1
        mov     cr0, eax
        mov     esi, 0x55555555
fin:    mov     ax, 0x10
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

        .org    0x8000                          # the TSS: ESP0, SS0
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT (copied to 40000h)
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 1B code32 ring 3
        .quad   0x00CFF2000000FFFF              # 23 data32 ring 3
        .word   0x0067, 0x2000                  # 28 TSS (32-bit, available) at 42000h, limit 67h
        .byte   0x04, 0x89, 0x00, 0x00
        .quad   0x00009A0F0000FFFF              # 30 code16 ring 0, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
        .quad   0x00CFF2000000FFFF              # 43 data32 ring 3 (not accessed)
        .quad   0x00CFF2000000FFFF              # 4B data32 ring 3 (not accessed)
        .quad   0x00CFF2000000FFFF              # 53 data32 ring 3 (not accessed)
gdt_end:
        .org    0x8200                          # the IDT (copied to 41000h): 07 #NM, 08 #DF, 0D #GP, 0E #PF, 41
idt:    .org    idt + 7 * 8
        .word   0x9300, 0x08, 0x8E00, 0x000F
        .word   0x9200, 0x08, 0x8E00, 0x000F
        .org    idt + 13 * 8
        .word   0x9400, 0x08, 0x8E00, 0x000F
        .word   0x9000, 0x08, 0x8E00, 0x000F
        .org    idt + 0x41 * 8
        .word   0x7000, 0x08, 0xEE00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
gdtr2:  .word   gdt_end - gdt - 1
        .long   0x40000
idtr2:  .word   idt_end - idt - 1
        .long   0x41000
        .code32
        .org    0x9000                          # #PF (wrong): CR2, error code, end
pf:     pop     edx
        mov     ebp, cr2
        mov     edi, 0xBADBAD
        jmp     fin
        .org    0x9200                          # #DF (wrong): stop here
df:     mov     ecx, 0xDFDFDFDF
        jmp     df
        .org    0x9300                          # #NM: count, clear TS, retry
nm:     inc     edi
        clts
        iretd
        .org    0x9400                          # #GP (wrong): error code, end
gp:     pop     edx
        mov     edi, 0x6D6D6D
        jmp     fin
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
