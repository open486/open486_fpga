# Directed lockstep test (mode switching): DOS extender interrupt reflection. A protected-mode kernel (flat 32-bit
# code, 32-bit stack) issues INT 31h / INT 21h / INT 22h; the PM handlers (386 gate -> 32-bit code at base F0000h; 286
# gate -> 16-bit code; 386 gate -> flat code) save the PM stack, drop to 16-bit PM code with 16-bit 64K segments,
# clear PE, far JMP to real mode, load the real-mode IVT (LIDT 0 / 3FFh) and segments, issue the same INT in real mode
# (the "DOS / BIOS" handler in the IVT changes registers and memory), then LIDT / MOV CR0 or LMSW back into PM, a far
# JMP to the handler's code size, reload the segments (MOV / LSS) and IRET(D) to the kernel. 6 rounds.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_reflect.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
        .set IDT, 0x1000
        .set B, 0xF0000
        .set SAVE, 0x6F0                        # the PM stack pointer while in real mode (m16:32 at 6F0h)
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
        mov     di, IDT
        mov     cx, 0x400
        rep stosw
        .macro  gate v, o, s, t
        mov     word ptr [IDT + \v * 8], OFFSET \o
        mov     word ptr [IDT + \v * 8 + 2], \s
        mov     word ptr [IDT + \v * 8 + 4], \t
        mov     word ptr [IDT + \v * 8 + 6], 0
        .endm
        gate    0x31, pm31, 0x48, 0x8E00                # 386 interrupt gate -> 32-bit code at F0000h
        gate    0x21, pm21, 0x18, 0x8E00                # 386 interrupt gate -> 16-bit code
        gate    0x24, pm24, 0x18, 0x8600                # 286 interrupt gate -> 16-bit code
        gate    0x32, pm31, 0x48, 0x8E00
        mov     word ptr [0x24 * 4], OFFSET rm21
        mov     word ptr [0x24 * 4 + 2], 0xF000
        mov     eax, B + OFFSET pm22                    # 386 trap gate -> flat code
        mov     [IDT + 0x22 * 8], ax
        mov     word ptr [IDT + 0x22 * 8 + 2], 0x08
        mov     word ptr [IDT + 0x22 * 8 + 4], 0x8F00
        shr     eax, 16
        mov     [IDT + 0x22 * 8 + 6], ax
        mov     word ptr [0x31 * 4], OFFSET rm31
        mov     word ptr [0x31 * 4 + 2], 0xF000
        mov     word ptr [0x21 * 4], OFFSET rm21
        mov     word ptr [0x21 * 4 + 2], 0xF000
        mov     word ptr [0x22 * 4], OFFSET rm22
        mov     word ptr [0x22 * 4 + 2], 0xF000
        mov     dword ptr [0x700], 0
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET kern
        .word   0x08
        .code32
# ---------------- the PM kernel (flat)
kern:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     esp, 0x9000
        mov     ebp, 6
1:      mov     ebx, 0x10000000
        mov     ecx, 0x31310000
        mov     eax, 0x12345678
        int     0x31
        add     ebx, 0x10
        mov     ah, 0x30
        int     0x21
        mov     esi, 0x22222222
        int     0x22
        mov     edx, [0x700]
        mov     edi, [0x704]
        dec     ebp
        jnz     1b
        ljmp    0x48, OFFSET kern2
kern2:  mov     ebp, 3                          # the same from 32-bit code at base F0000h (286 gate: EIP < 64K)
1:      mov     ebx, 0x20000000
        int     0x31
        mov     ah, 0x31
        int     0x24
        int     0x22
        mov     edx, [0x700]
        dec     ebp
        jnz     1b
        ljmp    0x18, OFFSET fin
        .code16
fin:    mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET fin2
fin2:   xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     sp, 0x7000
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# ---------------- INT 31h: 386 gate, 32-bit code at base F0000h; back by MOV CR0, LSS
        .code32
pm31:   push    ds
        push    es
        mov     [esp - 4], eax                  # (scratch)
        mov     ax, 0x10
        mov     ds, ax
        mov     [SAVE], esp
        mov     word ptr [SAVE + 4], ss
        mov     eax, [esp - 4]
        ljmp    0x18, OFFSET r31a
        .code16
r31a:   push    ax
        mov     ax, 0x20                        # 16-bit, 64K segments before leaving PM
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        pop     ax
        mov     esp, 0x6000
        push    eax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET r31b
r31b:   xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        lidt    cs:[ivtr]
        pop     eax
        int     0x31                            # the real-mode handler
        pushf
        pop     word ptr [0x704]
        cli
        lidt    cs:[idtr]
        push    eax
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        pop     eax
        .byte   0x66, 0xEA
        .long   OFFSET r31c
        .word   0x48
        .code32
r31c:   push    eax                             # (on the 16-bit SS still: SP)
        mov     ax, 0x10
        mov     ds, ax
        pop     eax
        lss     esp, [SAVE]
        pop     es
        pop     ds
        iretd

# ---------------- INT 21h: 386 gate, INT 24h: 286 gate (from code at F0000h), both to 16-bit code; back by LMSW, MOV SS / ESP
        .code16
.macro refl n, r
\n:   push    ds
        push    ax
        mov     ax, 0x10
        mov     ds, ax
        pop     ax
        mov     [0x6E0], ax
        mov     [SAVE], esp
        mov     word ptr [SAVE + 4], ss
        mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     esp, 0x6000
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET \n\()b
\n\()b:   xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        lidt    cs:[ivtr]
        mov     ax, [0x6E0]
        int     0x21
        cli
        lidt    cs:[idtr]
        mov     [0x6E0], ax
        smsw    ax
        or      al, 1
        lmsw    ax
        ljmp    0x18, OFFSET \n\()c
\n\()c:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, [SAVE + 4]
        mov     esp, [SAVE]
        mov     ax, [0x6E0]
        pop     ds
        \r
        .endm
        refl    pm21, iretd
        refl    pm24, iret

# ---------------- INT 22h: 386 trap gate, flat code; no 16-bit segments before clearing PE (the caches keep 4G)
        .code32
pm22:   mov     [SAVE], esp
        mov     word ptr [SAVE + 4], ss
        ljmp    0x18, OFFSET r22a
        .code16
r22a:   mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET r22b
r22b:   xor     ax, ax
        mov     ds, ax                          # (limits 4G, SS B=1 kept)
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x6000
        lidt    cs:[ivtr]
        int     0x22
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET r22c
        .word   0x08
        .code32
r22c:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        lss     esp, [SAVE]
        iretd
        .code16

# ---------------- the real-mode "DOS / BIOS" handlers
rm31:   add     ebx, 0x01010101
        inc     word ptr [0x700]
        xchg    ax, cx
        iret
rm21:   inc     word ptr [0x702]
        mov     al, 7
        push    bp
        mov     bp, sp
        or      word ptr [bp + 6], 1            # CF set in the returned flags
        pop     bp
        iret
rm22:   push    ds
        push    0x1000
        pop     ds
        mov     [0x10], esi
        mov     esi, [0x10]
        pop     ds
        not     esi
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
