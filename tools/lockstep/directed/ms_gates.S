# Directed lockstep test (mode switching): 16-bit (D=0) and 32-bit protected-mode code mixed, as DOS extenders run
# their kernels. INT n through 286 / 386 interrupt and trap gates (a 386 gate to a 16-bit segment, a 286 gate to a
# 32-bit one), from 16-bit and 32-bit code, on 16-bit (B=0) and 32-bit (B=1) stacks; far CALL / RET between the
# sizes, direct and through m16:16 / m16:32 pointers (with and without operand-size prefixes); far JMP through
# memory; IRET / IRETD at the same level into the other size; PUSHF(D) / POPF(D) / CLI / STI in each; then LIDT back
# to the real-mode IVT (base 0, limit 3FFh) and INT n in real mode. Repeated 3 times.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_gates.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
        .set IDT, 0x1000
        .set B, 0xF0000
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
        # IDT: every vector not present (an unexpected event stops the comparison quickly)
        mov     di, IDT
        mov     cx, 0x400
        rep stosw
        # gate(vec, offset, selector, type)
        .macro  gate v, o, s, t
        mov     word ptr [IDT + \v * 8], OFFSET \o
        mov     word ptr [IDT + \v * 8 + 2], \s
        mov     word ptr [IDT + \v * 8 + 4], \t
        mov     word ptr [IDT + \v * 8 + 6], 0
        .endm
        gate    0x40, h16, 0x18, 0x8600          # 286 interrupt gate -> 16-bit code
        gate    0x41, h16, 0x18, 0x8700          # 286 trap gate
        gate    0x42, h32, 0x48, 0x8E00          # 386 interrupt gate -> 32-bit code
        gate    0x43, h32, 0x48, 0x8F00          # 386 trap gate
        gate    0x44, h16d, 0x18, 0x8E00         # 386 gate -> 16-bit code (32-bit frame: IRETD)
        gate    0x45, h32w, 0x48, 0x8600         # 286 gate -> 32-bit code (16-bit frame: IRETW)
        # the real-mode IVT entries used after LIDT back
        mov     word ptr [0x40 * 4], OFFSET rm40
        mov     word ptr [0x40 * 4 + 2], 0xF000
        mov     word ptr [0x42 * 4], OFFSET rm42
        mov     word ptr [0x42 * 4 + 2], 0xF000
        # far pointers in RAM
        mov     word ptr [0x600], OFFSET s32w           # m16:16 -> 48:s32w
        mov     word ptr [0x602], 0x48
        mov     dword ptr [0x610], OFFSET s32           # m16:32 -> 48:s32
        mov     word ptr [0x614], 0x48
        mov     dword ptr [0x620], OFFSET s16d          # m16:32 -> 18:s16d
        mov     word ptr [0x624], 0x18
        mov     word ptr [0x630], OFFSET s16            # m16:16 -> 18:s16
        mov     word ptr [0x632], 0x18
        mov     word ptr [0x640], OFFSET j16b           # m16:16 -> 18:j16b (JMP)
        mov     word ptr [0x642], 0x18
        mov     dword ptr [0x650], OFFSET j32b          # m16:32 -> 48:j32b (JMP)
        mov     word ptr [0x654], 0x48
        mov     bp, 3
round:  lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET p16
# ---------------- 16-bit protected mode
p16:    mov     ax, 0x20
        mov     ss, ax                          # 16-bit stack
        mov     esp, 0x3C3C7000
        mov     ds, ax
        mov     es, ax
        xor     esi, esi
        sti
        int     0x40
        int     0x41
        int     0x42
        int     0x43
        int     0x44
        int     0x45
        cli
        int     0x40
        int     0x41
        int     0x42
        int     0x43
        pushf
        pop     bx
        pushfd
        pop     ecx
        push    0x0256                          # IF, ZF, PF, AF... CF clear
        popf
        pushf
        pop     dx
        pushd   0x00000097
        popfd
        pushfd
        pop     edx
        cli
        lcall   0x48, OFFSET s32w               # 16-bit far call into 32-bit code (16-bit frame)
        .byte   0x66, 0x9A                      # 32-bit far call into 32-bit code
        .long   OFFSET s32
        .word   0x48
        .byte   0xFF, 0x1E                      # CALL FAR m16:16 [600h]
        .word   0x600
        .byte   0x66, 0xFF, 0x1E                # CALL FAR m16:32 [610h]
        .word   0x610
        .byte   0x66, 0xFF, 0x1E                # CALL FAR m16:32 [620h] -> 16-bit code with RETFD
        .word   0x620
        .byte   0xFF, 0x1E                      # CALL FAR m16:16 [630h] -> 16-bit code
        .word   0x630
        .byte   0xFF, 0x2E                      # JMP FAR m16:16 [640h]
        .word   0x640
        hlt
j16b:   .byte   0x66, 0xFF, 0x2E                # JMP FAR m16:32 [650h] into 32-bit code (base F0000h)
        .word   0x650
        hlt
        .code32
j32b:   mov     ax, 0x10
        mov     ss, ax                          # 32-bit stack
        mov     esp, 0x8000
        mov     ds, ax
        mov     es, ax
        sti
        int     0x40
        int     0x41
        int     0x42
        int     0x43
        int     0x44
        int     0x45
        cli
        pushfd
        pop     ebx
        pushf                                   # (66) PUSHF in 32-bit code
        pop     cx
        push    0x00000CD7
        popfd
        pushfd
        pop     edx
        .byte   0x66
        push    0x0002
        .byte   0x66
        popf
        cld
        lcall   0x18, OFFSET s16d               # 32-bit far call into 16-bit code (RETFD there)
        .byte   0x66, 0x9A                      # 16-bit far call into 16-bit code
        .word   OFFSET s16
        .word   0x18
        .byte   0xFF, 0x1D                      # CALL FAR m16:32 [620h]
        .long   0x620
        .byte   0x66, 0xFF, 0x1D                # (66) CALL FAR m16:16 [0x630]
        .long   0x630
        .byte   0x66, 0xFF, 0x1D                # (66) CALL FAR m16:16 [0x600] -> 32-bit code, RETFW
        .long   0x600
        .byte   0xFF, 0x1D                      # CALL FAR m16:32 [610h]
        .long   0x610
        # 32-bit code on a 16-bit stack
        mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x77777000
        int     0x42
        int     0x40
        lcall   0x18, OFFSET s16d
        mov     ebx, esp
        mov     ax, 0x10
        mov     ss, ax
        mov     esp, 0x8000
        # IRETD at the same level into 16-bit code
        pushfd
        push    0x18
        push    OFFSET p16b
        iretd
        .code16
p16b:   # 16-bit code on a 32-bit stack (ESP)
        mov     esp, 0x00012000
        int     0x40
        int     0x42
        int     0x44
        lcall   0x48, OFFSET s32w
        mov     ebx, esp
        mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x7000
        # IRET (16) at the same level into 32-bit code (base F0000h)
        pushf
        push    0x48
        push    OFFSET p32c
        iret
        .code32
p32c:   mov     ecx, 0xC32C32C3
        ljmp    0x08, B + OFFSET flat1          # flat 32-bit code: 386 gates only (a 286 frame drops EIP's high half)
flat1:  sti
        int     0x42
        int     0x43
        int     0x44
        cli
        lcall   0x18, OFFSET s16d
        .byte   0xFF, 0x1D                      # CALL FAR m16:32 [610h]
        .long   0x610
        ljmp    0x18, OFFSET torm
        .code16
torm:   mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rm1
rm1:    xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     sp, 0x7000
        lidt    cs:[ivtr]
        sti
        int     0x40
        int     0x42
        cli
        pushf
        pop     bx
        dec     bp
        jnz     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# ---- handlers
h16:    pushf
        pop     di
        add     si, 0x40
        iret
h16d:   pushfd
        pop     edi
        add     si, 0x44
        iretd
        .code32
h32:    pushfd
        pop     edi
        add     esi, 0x420000
        iretd
h32w:   pushfd
        pop     edi
        add     esi, 0x450000
        .byte   0x66
        iret
s32w:   add     eax, 0x11
        .byte   0x66, 0xCB                      # RETF (16-bit frame)
s32:    add     eax, 0x1100
        retf
        .code16
s16:    add     eax, 0x110000
        retf
s16d:   add     eax, 0x11000000
        .byte   0x66, 0xCB                      # RETFD
rm40:   add     si, 0x4000
        iret
rm42:   pushf
        pop     di
        add     si, 0x4200
        iret

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
        .quad   0x000092010000FFFF              # 28: 16-bit data, base 10000h
        .quad   0x0000960200000FFF              # 30: expand-down, base 20000h, limit 0FFFh
        .quad   0x008F92000000FFFF              # 38: 16-bit data, 4G
        .quad   0x000092100000FFFF              # 40: base 100000h, 64K
        .quad   0x00CF9A0F0000FFFF              # 48: 32-bit code, base F0000h
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
idtr:   .word   0x7FF
        .long   IDT
ivtr:   .word   0x3FF
        .long   0
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
