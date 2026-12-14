# Directed lockstep test (core 2, 22 Nov 2026): hardware task switches, part 2.
# GDT in RAM (busy bits are written), paging on: PD1 (task A, C) and PD2 (task B) map linear 20000h to different pages.
#   1. A: JMP through a task gate in the GDT (0x28 -> TSS B). B's switch loads CR3 = PD2 and LDTR (DS is an LDT selector)
#   2. B: MOV ES, 7FF8h -> #GP(7FF8h) through an IDT task gate -> task C: the error code on C's stack; C skips the
#      instruction in B's saved EIP, IRET -> B; B: JMP 0x18 back to A (CR3 = PD1, no LDT)
#   3. A: CALL through the task gate -> B (nested, NT); B: JMP to the busy TSS A -> #GP(18h) -> C -> B; B: IRET -> A
#   4. A: the busy bits, CR0.TS, CLTS
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_task2.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set GDTRAM, 0x2000
        .set SKIP, 0x2F00
        .set TSSA, 0x3000
        .set TSSB, 0x3100
        .set TSSC, 0x3200
        .set LDTB, 0x3400
        .set STKB, 0x5000
        .set STKC, 0x5800
        .set PD1, 0x10000
        .set PD2, 0x11000
        .set PT1, 0x12000
        .set PT2, 0x13000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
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
        mov     fs, ax
        mov     gs, ax
        mov     esp, 0x7000
        cld
        # the GDT into RAM
        mov     esi, offset gdt + B
        mov     edi, GDTRAM
        mov     ecx, 0x10
        rep     movsd
        lgdt    [B + gdtr2]
        # TSSs, LDT, page tables: zero
        xor     eax, eax
        mov     edi, TSSA
        mov     ecx, 0x180
        rep     stosd
        mov     edi, PD1
        mov     ecx, 0x1000
        rep     stosd
        # PT1: identity, first 1 MB; PT2 = PT1 but 20000h -> 21000h
        mov     edi, PT1
        mov     eax, 7
        mov     ecx, 0x100
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     esi, PT1
        mov     edi, PT2
        mov     ecx, 0x100
        rep     movsd
        mov     dword ptr [PT2 + 0x20 * 4], 0x21007
        mov     dword ptr [PD1], PT1 + 7
        mov     dword ptr [PD2], PT2 + 7
        mov     dword ptr [0x20000], 0xAAAA0000
        mov     dword ptr [0x21000], 0xBBBB1111
        # LDT of B: entry 1 = flat data
        mov     dword ptr [LDTB + 8], 0x0000FFFF
        mov     dword ptr [LDTB + 12], 0x00CF9200
        # TSS A (only what the switch back reads besides the saved state: CR3, LDT)
        mov     dword ptr [TSSA + 0x1C], PD1
        mov     word ptr [TSSA + 0x66], 0x68
        # TSS B
        mov     dword ptr [TSSB + 0x1C], PD2
        mov     dword ptr [TSSB + 0x20], offset taskb + B
        mov     dword ptr [TSSB + 0x24], 0x00000002
        mov     dword ptr [TSSB + 0x28], 0x11111111
        mov     dword ptr [TSSB + 0x2C], 0x22222222
        mov     dword ptr [TSSB + 0x30], 0x33333333
        mov     dword ptr [TSSB + 0x34], 0x44444444
        mov     dword ptr [TSSB + 0x38], STKB
        mov     dword ptr [TSSB + 0x3C], 0x55555555
        mov     dword ptr [TSSB + 0x40], 0x66666666
        mov     dword ptr [TSSB + 0x44], 0x77777777
        mov     word ptr [TSSB + 0x48], 0x10                 # ES
        mov     word ptr [TSSB + 0x4C], 0x08                 # CS
        mov     word ptr [TSSB + 0x50], 0x10                 # SS
        mov     word ptr [TSSB + 0x54], 0x0C                 # DS: LDT entry 1
        mov     word ptr [TSSB + 0x58], 0x10                 # FS
        mov     word ptr [TSSB + 0x5C], 0x00                 # GS: null
        mov     word ptr [TSSB + 0x60], 0x30                 # LDT
        mov     word ptr [TSSB + 0x66], 0x68
        # TSS C: the #GP handler task
        mov     dword ptr [TSSC + 0x1C], PD1
        mov     dword ptr [TSSC + 0x20], offset taskc + B
        mov     dword ptr [TSSC + 0x24], 0x00000002
        mov     dword ptr [TSSC + 0x38], STKC
        mov     word ptr [TSSC + 0x48], 0x10
        mov     word ptr [TSSC + 0x4C], 0x08
        mov     word ptr [TSSC + 0x50], 0x10
        mov     word ptr [TSSC + 0x54], 0x10
        mov     word ptr [TSSC + 0x58], 0x10
        mov     word ptr [TSSC + 0x5C], 0x10
        mov     word ptr [TSSC + 0x66], 0x68
        mov     ax, 0x18
        ltr     ax
        mov     eax, PD1
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      mov     eax, 0xA0A0A0A0
        mov     ebx, [0x20000]          # (PD1)
        # 1. JMP through the task gate
        .byte   0xEA
        .long   0
        .word   0x28
back1:  mov     eax, cr3                # PD1 again
        mov     ebx, [0x20000]
        mov     ecx, [TSSB + 0x48]      # B's saved ES (the faulting load did not change it)
        mov     edx, [TSSB + 0x20]      # B's saved EIP
        movzx   esi, word ptr [TSSB + 0x54]
        sldt    di
        movzx   edi, di
        mov     ebp, [GDTRAM + 0x18 + 4]   # A busy again, B available
        mov     eax, [GDTRAM + 0x20 + 4]
        # 3. CALL through the task gate
        .byte   0x9A
        .long   0
        .word   0x28
        mov     ecx, [TSSB + 0x00]      # B's back link (= 0x18)
        mov     edx, [GDTRAM + 0x18 + 4]   # A busy, B available, C available
        mov     esi, [GDTRAM + 0x20 + 4]
        mov     edi, [GDTRAM + 0x38 + 4]
        str     bx
        movzx   ebx, bx
        mov     eax, cr0                # TS set
        clts
        mov     ebp, cr0
        pushfd
        pop     eax                     # NT clear
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        # ---- task B
taskb:  mov     eax, cr3                # PD2
        mov     ebx, [0x20000]          # (through DS = LDT data, PD2: BBBB1111)
        sldt    cx
        movzx   ecx, cx
        mov     dx, ds
        movzx   edx, dx
        str     si
        movzx   esi, si
        cmp     ebp, 0x55555555         # (first time: EBP from the TSS)
        jne     3f
        mov     ebp, 1
        mov     dword ptr [SKIP], 2
        mov     ax, 0x7FF8
        mov     es, ax                  # #GP(7FF8h) -> task C
        mov     di, es
        movzx   edi, di
        pushfd
        pop     esi                     # NT clear (entered by JMP)
        .byte   0xEA                    # 2. back to A
        .long   0
        .word   0x18
        jmp     taskb
3:      pushfd
        pop     edi                     # NT set (CALL)
        mov     dword ptr [SKIP], 7
        .byte   0xEA                    # JMP to the busy TSS A: #GP(18h) -> task C
        .long   0
        .word   0x18
        mov     eax, [GDTRAM + 0x18 + 4]
        iretd                           # back to A
        jmp     taskb

        # ---- task C: #GP through the task gate (error code on this task's stack)
taskc:  pop     eax                     # the error code
        mov     ebx, [TSSB + 0x20]      # B's saved EIP: the faulting instruction
        str     cx
        movzx   ecx, cx
        mov     edx, [TSSC + 0x00]      # back link (B)
        mov     esi, [SKIP]
        add     [TSSB + 0x20], esi      # skip it
        pushfd
        pop     edi                     # NT set
        mov     ebp, esp
        iretd
        jmp     taskc

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF      # 0x08 code 32
        .quad   0x00CF92000000FFFF      # 0x10 data 32
        .word   0x67, TSSA              # 0x18 TSS A
        .byte   0, 0x89, 0, 0
        .word   0x67, TSSB              # 0x20 TSS B
        .byte   0, 0x89, 0, 0
        .word   0, 0x20                 # 0x28 task gate -> TSS B
        .byte   0, 0x85, 0, 0
        .word   0x0F, LDTB              # 0x30 LDT of B
        .byte   0, 0x82, 0, 0
        .word   0x67, TSSC              # 0x38 TSS C
        .byte   0, 0x89, 0, 0
gdtr:   .word   0x3F
        .long   B + gdt
gdtr2:  .word   0x3F
        .long   GDTRAM
        .p2align 3
idt:    .fill   13, 8, 0
        .word   0, 0x38                 # 13 (#GP): task gate -> TSS C
        .byte   0, 0x85, 0, 0
idtr:   .word   14 * 8 - 1
        .long   B + idt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
