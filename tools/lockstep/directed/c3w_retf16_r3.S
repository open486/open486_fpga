# Core 3 (stallw): Explorer's GDI #GP on C3w5 at 040F:5D89 `retf 4` (16-bit ring-3 code, 16-bit SS with ESP high bits
# set: ESP 000089D0, EBX 00595D89). Ring 3, 16-bit code segments, a 16-bit stack (B = 0) whose ESP has high bits set;
# far CALLs (direct, through a 16-bit call gate, same selector) to callees that make near calls and return with
# RETF 4, near RET 2 between them - the return stack / BTB across far returns; a 32-bit call gate to ring 0 that
# returns with RETF 4 and INT 42h / IRETD (outer returns to the 16-bit SS: SP only, ESP[31:16] keeps ring 0's).
# Ends with INT 41h (DPL 3 gate). Before the stallw fix the outer returns loaded all of ESP.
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
        mov     ax, 0x28
        ltr     ax
        push    0x53                            # to ring 3: 16-bit SS, ESP with high bits set
        push    0x005989D0
        push    0x0202
        push    0x43                            # 16-bit code, ring 3
        push    OFFSET r3
        iretd
gate0:  mov     eax, [esp + 4]                  # (ring 0, 32-bit: the caller's CS)
        add     eax, [esp + 8]                  # ... ESP
        retf    4
int42:  mov     eax, [esp + 12]                 # (the ring-3 ESP in the frame)
        iretd
fin:    mov     al, 0xEE                        # INT 41h from ring 3 lands here
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
r3:     mov     ax, 0x53
        mov     ds, ax
        mov     es, ax
        xor     di, di
        xor     si, si
        mov     cx, 300
1:      mov     eax, esp                        # ESP[31:16] nonzero again (the outer returns left ring 0's)
        and     eax, 0x0000FFFF
        or      eax, 0x00AB0000
        mov     esp, eax
        push    cx
        push    0x1234
        lcall   0x4B, OFFSET callee             # far, another selector
        add     di, si
        push    cx
        push    0x5678
        lcall   0x5B, 0                         # through the 16-bit call gate
        add     di, si
        push    cx
        call    near2                           # near, RET 2
        add     di, si
        test    cl, 3
        jnz     2f
        push    di
        push    cx
        lcall   0x43, OFFSET callee2            # far, the same selector
        add     di, si
2:      mov     bx, cx
        and     bx, 7
        shl     bx, 1
        push    cx
        push    bx
        call    word ptr cs:[tbl + bx]          # indirect near, then a far call inside
        add     di, si
        push    cx
        push    0x2222
        lcall   0x63, 0                         # 32-bit call gate to ring 0; it returns with RETF 4 (outer, SP + 4)
        add     di, ax
        int     0x42                            # to ring 0 and IRETD back (outer, a 16-bit SS)
        add     di, ax
        loop    1b
        mov     eax, esp
        int     0x41
callee: push    bp
        mov     bp, sp
        mov     bx, [bp + 6]
        add     bx, [bp + 8]
        call    helper
        mov     si, bx
        pop     bp
        retf    4
callee2:enter   6, 0                            # (B = 0: SP / BP only)
        mov     si, [bp + 6]
        xor     si, [bp + 8]
        mov     [bp - 2], si
        pushad
        popad
        pushf
        popf
        leave
        retf    4
helper: rol     bx, 3
        ret
near2:  push    bp
        mov     bp, sp
        mov     si, [bp + 4]
        inc     si
        pop     bp
        ret     2
ind:    push    bp
        mov     bp, sp
        push    word ptr [bp + 6]
        push    word ptr [bp + 4]
        lcall   0x4B, OFFSET callee
        pop     bp
        ret     4
tbl:    .word   ind, ind, ind, ind, ind, ind, ind, ind
        .code32

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 18 code32 ring 3
        .quad   0x00CFF2000000FFFF              # 20 data32 ring 3
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x00009A0F0000FFFF              # 30 code16 ring 0
        .quad   0x000092000000FFFF              # 38 data16 ring 0
        .quad   0x0000FA0F0000FFFF              # 40 (43) code16 ring 3, base F0000
        .quad   0x0000FA0F0000FFFF              # 48 (4B) code16 ring 3, the same
        .quad   0x0000F2050000FFFF              # 50 (53) data16 ring 3, base 50000h, B = 0
        .word   callee, 0x4B, 0xE400, 0         # 58 (5B) 16-bit call gate, DPL 3, to 4B:callee
        .word   gate0, 0x08, 0xEC01, 0x000F     # 60 (63) 32-bit call gate, DPL 3, 1 dword copied, to 08:gate0
gdt_end:
        .org    0x8200                          # the IDT: 41h (DPL 3) to fin, 42h (DPL 3) to int42
idt:    .org    idt + 0x41 * 8
        .word   fin, 0x08, 0xEE00, 0x000F
        .word   int42, 0x08, 0xEE00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   idt_end - idt - 1
        .long   B + idt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
