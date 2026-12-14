# Directed lockstep test (core 2, 22 Nov 2026): hardware task switches, part 3.
#   1. JMP to TSS B whose DS is a not-present descriptor: the switch completes CS SS ES, then #NP(28h) in task B's
#      context (IDT interrupt gate, B's stack). The handler drops the frame (QEMU pushes the JMP's EIP, a 486 B's EIP),
#      checks the raw selectors (DS = 28h, FS / GS from the TSS), reloads them and jumps back to A
#   2. JMP to a V86 task V (EFLAGS.VM in its TSS, IOPL 3): real-style segments; V: INT 41h through a DPL-3 task gate ->
#      A (nested: back link, NT); A: IRET -> V (V86 again); V: INT 41h -> A again
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_task3.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set GDTRAM, 0x2000
        .set TSSA, 0x3000
        .set TSSB, 0x3100
        .set TSSV, 0x3200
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
        cld
        mov     esi, offset gdt + B
        mov     edi, GDTRAM
        mov     ecx, 0x10
        rep     movsd
        lgdt    [B + gdtr2]
        xor     eax, eax
        mov     edi, TSSA
        mov     ecx, 0x100
        rep     stosd
        mov     word ptr [TSSA + 0x66], 0x68
        # TSS B: DS = 0x28 (not present)
        mov     dword ptr [TSSB + 0x20], offset taskb + B
        mov     dword ptr [TSSB + 0x24], 0x00000002
        mov     dword ptr [TSSB + 0x28], 0x11111111
        mov     dword ptr [TSSB + 0x2C], 0x22222222
        mov     dword ptr [TSSB + 0x38], STKB
        mov     dword ptr [TSSB + 0x3C], 0x55555555
        mov     word ptr [TSSB + 0x48], 0x10                 # ES
        mov     word ptr [TSSB + 0x4C], 0x08                 # CS
        mov     word ptr [TSSB + 0x50], 0x10                 # SS
        mov     word ptr [TSSB + 0x54], 0x28                 # DS: not present
        mov     word ptr [TSSB + 0x58], 0x10                 # FS
        mov     word ptr [TSSB + 0x5C], 0x10                 # GS
        mov     word ptr [TSSB + 0x66], 0x68
        # TSS V: a V86 task (CS F000, code in this ROM; DS 0100h; SS:SP 0000:6000)
        mov     dword ptr [TSSV + 0x20], offset v86code
        mov     dword ptr [TSSV + 0x24], 0x00023002          # VM, IOPL 3
        mov     dword ptr [TSSV + 0x28], 0x0000AAAA
        mov     dword ptr [TSSV + 0x38], 0x6000
        mov     word ptr [TSSV + 0x48], 0x0000               # ES
        mov     word ptr [TSSV + 0x4C], 0xF000               # CS
        mov     word ptr [TSSV + 0x50], 0x0000               # SS
        mov     word ptr [TSSV + 0x54], 0x0100               # DS
        mov     word ptr [TSSV + 0x58], 0x0200               # FS
        mov     word ptr [TSSV + 0x5C], 0x0300               # GS
        mov     word ptr [TSSV + 0x66], 0x68
        mov     dword ptr [0x1010], 0x13572468               # (V reads DS:10h)
        mov     ax, 0x18
        ltr     ax
        mov     eax, 0xA0A0A0A0
        # 1. JMP to B: #NP(28h) in B
        .byte   0xEA
        .long   0
        .word   0x20
back1:  mov     ecx, [TSSB + 0x20]      # B's saved EIP
        mov     edx, [GDTRAM + 0x20 + 4]   # B available again
        mov     esi, [GDTRAM + 0x18 + 4]   # A busy
        # 2. JMP to the V86 task
        .byte   0xEA
        .long   0
        .word   0x30
        mov     eax, [TSSV + 0x24]      # V's saved EFLAGS (VM)
        mov     ebx, [TSSV + 0x20]      # its EIP (after INT 41h)
        movzx   ecx, word ptr [TSSV + 0x4C]
        movzx   edx, word ptr [TSSV + 0x54]
        mov     esi, [TSSA + 0x00]      # (A's back link: V)
        pushfd
        pop     edi                     # NT set
        iretd                           # back to V (V86)
        mov     eax, [TSSV + 0x28]      # V's EAX
        mov     ebx, [TSSV + 0x34]
        mov     ecx, [TSSV + 0x2C]
        mov     edx, [TSSV + 0x30]
        mov     esi, [TSSV + 0x38]      # V's ESP
        mov     edi, [GDTRAM + 0x30 + 4]   # V busy (A was called from it)
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        # ---- task B: faults on its DS load; the #NP handler runs in B
taskb:  hlt                             # (not reached)
        jmp     taskb
np_handler:
        pop     eax                     # error code: 0x28
        add     esp, 12                 # (drop EIP CS EFLAGS: QEMU pushes another EIP)
        mov     bx, ds                  # the raw selectors
        movzx   ebx, bx
        mov     cx, fs
        movzx   ecx, cx
        mov     dx, gs
        movzx   edx, dx
        str     si
        movzx   esi, si
        mov     di, 0x10
        mov     ds, di
        mov     fs, di
        mov     gs, di
        mov     ebp, esp
        .byte   0xEA                    # back to A
        .long   0
        .word   0x18
        hlt

        # ---- task V (V86)
        .code16
v86code:
        mov     ebx, [0x10]             # DS:10h = 1010h
        mov     cx, ds
        mov     dx, fs
        push    bx
        pop     si
        int     0x41                    # -> task A
        mov     ax, 0x5678
        mov     bx, ss
        mov     cx, gs
        pushfd
        pop     edx                     # (VM is not visible)
        int     0x41                    # -> task A again
        hlt
        .code32

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF      # 0x08 code 32
        .quad   0x00CF92000000FFFF      # 0x10 data 32
        .word   0x67, TSSA              # 0x18 TSS A
        .byte   0, 0x89, 0, 0
        .word   0x67, TSSB              # 0x20 TSS B
        .byte   0, 0x89, 0, 0
        .quad   0x00CF12000000FFFF      # 0x28 data 32, not present
        .word   0x67, TSSV              # 0x30 TSS V
        .byte   0, 0x89, 0, 0
gdtr:   .word   0x37
        .long   B + gdt
gdtr2:  .word   0x37
        .long   GDTRAM
        .p2align 3
idt:    .fill   11, 8, 0
        .word   np_handler, 0x08        # 11 (#NP): 32-bit interrupt gate
        .byte   0, 0x8E
        .word   0x000F
        .fill   0x41 - 12, 8, 0
        .word   0, 0x18                 # 41h: task gate -> TSS A, DPL 3
        .byte   0, 0xE5, 0, 0
idtr:   .word   0x42 * 8 - 1
        .long   B + idt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
