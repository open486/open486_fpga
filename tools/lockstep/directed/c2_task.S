# Directed lockstep test (core 2, 22 Nov 2026): hardware task switches (Quake's CWSDPMI uses them - plain DOS reset).
# 32-bit TSSs A (0x18, the current task after LTR) and B (0x20). Steps, each checked against QEMU:
#   1. JMP 0x20:0  - A -> B (A's busy bit cleared, B's set; B runs from its TSS EIP with its own registers)
#   2. B: JMP 0x18:0 back to A (A resumes after its JMP)
#   3. CALL 0x20:0 - nested: B's back link = A, NT set in B; B: IRET -> back to A (NT clear again)
#   4. INT 0x40 through a task gate (IDT entry -> TSS B); B: IRET -> back to A
#   5. HLT
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_task.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set TSSA, 0x3000              # TSSs in RAM (they are written)
        .set TSSB, 0x3100
        .set STKB, 0x5000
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
        # TSS B: zero, then EIP / EFLAGS / registers / segments
        mov     edi, TSSB
        mov     ecx, 0x1A
        xor     eax, eax
        rep     stosd
        mov     edi, TSSA
        mov     ecx, 0x1A
        rep     stosd
        mov     dword ptr [TSSB + 0x20], offset taskb + B          # EIP
        mov     dword ptr [TSSB + 0x24], 0x00000002          # EFLAGS
        mov     dword ptr [TSSB + 0x28], 0x11111111          # EAX
        mov     dword ptr [TSSB + 0x2C], 0x22222222          # ECX
        mov     dword ptr [TSSB + 0x30], 0x33333333          # EDX
        mov     dword ptr [TSSB + 0x34], 0x44444444          # EBX
        mov     dword ptr [TSSB + 0x38], STKB                # ESP
        mov     dword ptr [TSSB + 0x3C], 0x55555555          # EBP
        mov     dword ptr [TSSB + 0x40], 0x66666666          # ESI
        mov     dword ptr [TSSB + 0x44], 0x77777777          # EDI
        mov     word ptr [TSSB + 0x48], 0x10                 # ES
        mov     word ptr [TSSB + 0x4C], 0x08                 # CS
        mov     word ptr [TSSB + 0x50], 0x10                 # SS
        mov     word ptr [TSSB + 0x54], 0x10                 # DS
        mov     word ptr [TSSB + 0x58], 0x10                 # FS
        mov     word ptr [TSSB + 0x5C], 0x10                 # GS
        mov     word ptr [TSSB + 0x66], 0x68                 # I/O map base: none
        mov     word ptr [TSSA + 0x66], 0x68
        mov     ax, 0x18
        ltr     ax                      # the current task: A
        mov     eax, 0xA0A0A0A0
        mov     ebx, 0xA1A1A1A1
        # 1. JMP to task B
        .byte   0xEA
        .long   0
        .word   0x20
back1:  mov     ecx, [TSSA + 0x20]      # (A's saved EIP, written by the switch)
        mov     edx, [TSSB + 0x28]      # (B's saved EAX)
        add     eax, 1                  # A's registers were restored
        # 3. CALL task B
        .byte   0x9A
        .long   0
        .word   0x20
        mov     ecx, [TSSB + 0x00]      # B's back link (= 0x18)
        pushfd
        pop     edx                     # NT clear in A
        # 4. INT 0x40 through a task gate
        int     0x40
        mov     esi, [TSSB + 0x24]      # B's saved EFLAGS
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        # ---- task B
taskb:  add     eax, 0x100              # B's own registers
        mov     ebp, [TSSA + 0x20]
        # 2. JMP back to A (first time only: a flag in ESI)
        cmp     esi, 0x66666666
        jne     1f
        mov     esi, 0x12345678
        .byte   0xEA
        .long   0
        .word   0x18
        jmp     taskb
1:      pushfd
        pop     edi                     # NT set (CALL / task gate)
        iretd                           # back to A through the back link
        jmp     taskb                   # (the next switch to B resumes here)

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF      # 0x08 code 32
        .quad   0x00CF92000000FFFF      # 0x10 data 32
        .word   0x67, TSSA              # 0x18 TSS A: available 32-bit (type 9)
        .byte   0, 0x89, 0, 0
        .word   0x67, TSSB              # 0x20 TSS B
        .byte   0, 0x89, 0, 0
gdtr:   .word   0x27
        .long   B + gdt
        .p2align 3
idt:    .fill   0x40, 8, 0
        .word   0, 0x20                 # 0x40: task gate -> TSS B (type 5, P, DPL 0)
        .byte   0, 0x85, 0, 0
idtr:   .word   0x41 * 8 - 1
        .long   B + idt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
