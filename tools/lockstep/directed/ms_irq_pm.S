# Self-checking simulation test (not lockstep: timer interrupts), DOS/4GW raw / XMS style: the PIC remapped (master
# 50h, slave 70h) by ICW writes, IRQ 0 from the PIT, a flat 32-bit PM kernel with IF=1. The PM IRQ handler (386
# interrupt gate, vector 50h) reflects the interrupt to real mode: saves the PM stack, 16-bit PM code, PE off, far
# JMP, LIDT 0 / 3FFh, INT 08h (the real-mode "BIOS" handler counts and sends EOI), back to PM, IRETD. The kernel also
# makes "DOS calls" (INT 21h -> real mode with STI there: an IRQ then arrives in real mode as vector 50h, whose IVT
# entry chains to INT 08h). Checks: the kernel's work checksum is the same with and without interrupts, the kernel's
# registers survive, the real-mode work checksum too, at least NIRQ interrupts were taken.
# POST: B0 = pass; B1 = kernel checksum differs; B2 = a kernel register changed; B3 = DOS-call result differs;
# B4 = not enough interrupts after MAXP passes; B5 = unexpected PM vector. [0x700] = IRQ count, [0x708] = RM-arrived IRQs.
# Run (core 3): sim/pc_soc model built with DEFINES=CORE3; run Vtb_pc_soc in a directory with this ROM (see lsrun.sh),
# then grep '\[post\]' sim.log.
        .intel_syntax noprefix
        .code16
        .set GDT, 0x800
        .set IDT, 0x1000
        .set B, 0xF0000
        .set SAVE, 0x6F0
        .set NIRQ, 40
        .set MAXP, 400
        .text
_start: cli
        cld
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
        # IDT: every vector -> the "unexpected" handler; 50h -> pmirq; 21h -> pm21
        mov     di, IDT
        mov     cx, 256
1:      mov     eax, B + OFFSET unexp
        mov     [di], ax
        mov     word ptr [di + 2], 0x08
        mov     word ptr [di + 4], 0x8E00
        shr     eax, 16
        mov     [di + 6], ax
        add     di, 8
        loop    1b
        mov     eax, B + OFFSET pmirq
        mov     [IDT + 0x50 * 8], ax
        shr     eax, 16
        mov     [IDT + 0x50 * 8 + 6], ax
        mov     eax, B + OFFSET pm21
        mov     [IDT + 0x21 * 8], ax
        shr     eax, 16
        mov     [IDT + 0x21 * 8 + 6], ax
        # IVT
        mov     word ptr [0x08 * 4], OFFSET rm08
        mov     word ptr [0x08 * 4 + 2], 0xF000
        mov     word ptr [0x50 * 4], OFFSET rm50
        mov     word ptr [0x50 * 4 + 2], 0xF000
        mov     dword ptr [0x700], 0
        mov     dword ptr [0x708], 0
        # PIC: master 50h, slave 70h; only IRQ 0
        mov     al, 0x11
        out     0x20, al
        mov     al, 0x50
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0x11
        out     0xA0, al
        mov     al, 0x70
        out     0xA1, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0xA1, al
        mov     al, 0xFF
        out     0xA1, al
        mov     al, 0xFE
        out     0x21, al
        # PIT channel 0: rate generator, a short odd period
        mov     al, 0x34
        out     0x43, al
        mov     al, 97
        out     0x40, al
        xor     al, al
        out     0x40, al
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET kern
        .word   0x08
        .code32
kern:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     esp, 0x9000
        mov     edi, 0x100000                   # the work area: dword j = j * 3 + 7
        xor     ecx, ecx
1:      lea     eax, [ecx + ecx * 2 + 7]
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x4000
        jb      1b
        call    work                            # pass 1: IF = 0
        mov     [0x720], ebx
        mov     [0x724], eax                    # (the DOS-call results' sum)
        mov     dword ptr [0x728], 0            # passes
        sti
2:      call    work
        cmp     ebx, [0x720]
        jne     bad1
        cmp     eax, [0x724]
        jne     bad3
        inc     dword ptr [0x728]
        cmp     dword ptr [0x700], NIRQ
        jae     3f
        cmp     dword ptr [0x728], MAXP
        jb      2b
        cli
        mov     al, 0xB4
        jmp     fin
3:      cli
        mov     al, 0xB0
        jmp     fin
bad1:   cli
        mov     al, 0xB1
        jmp     fin
bad2:   cli
        mov     al, 0xB2
        jmp     fin
bad3:   cli
        mov     al, 0xB3
        jmp     fin
unexp:  cli
        mov     al, 0xB5
fin:    out     0x80, al
        mov     ebx, [0x700]
        mov     ecx, [0x708]
        mov     esi, [0x728]
        mov     dx, 0x888C                      # (the testbench's end port)
        xor     al, al
        out     dx, al
4:      hlt
        jmp     4b

# the kernel's work: checksum in EBX (fresh lines), a DOS call every 512 steps (sum of AX results in EAX); the other
# registers hold constants that are checked
work:   xor     ebx, ebx
        xor     eax, eax
        mov     esi, 0x100000
        xor     ecx, ecx
        mov     ebp, 0x5A5AA5A5
        mov     edi, 0x0F0F1234
        mov     edx, 0x77665544
2:      add     ebx, [esi]
        xor     ebx, [esi + 0x40]
        rol     ebx, 5
        add     esi, 0x84
        and     esi, 0x10FFFC
        inc     ecx
        test    ecx, 511
        jnz     5f
        push    eax
        mov     ax, cx
        int     0x21                            # "DOS call": AX = f(AX) in real mode
        mov     [0x730], ax
        pop     eax
        add     ax, [0x730]
5:      cmp     ebp, 0x5A5AA5A5
        jne     bad2
        cmp     edi, 0x0F0F1234
        jne     bad2
        cmp     edx, 0x77665544
        jne     bad2
        cmp     ecx, 4000
        jb      2b
        ret

# ---- PM IRQ 0 (vector 50h): reflect to real mode INT 08h
pmirq:  pushad
        push    ds
        push    es
        mov     ax, 0x10
        mov     ds, ax
        mov     [SAVE], esp
        mov     word ptr [SAVE + 4], ss
        ljmp    0x18, OFFSET i16
        .code16
i16:    mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x5000
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET irm
irm:    xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        lidt    cs:[ivtr]
        int     0x08
        cli
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET i32
        .word   0x08
        .code32
i32:    mov     ax, 0x10
        mov     ds, ax
        lss     esp, [SAVE]
        pop     es
        pop     ds
        popad
        iretd

# ---- PM INT 21h: to real mode, STI there, some work, back
pm21:   push    ds
        push    es
        push    ebx
        push    ecx
        mov     bx, 0x10
        mov     ds, bx
        mov     [SAVE + 8], esp
        mov     word ptr [SAVE + 12], ss
        ljmp    0x18, OFFSET d16
        .code16
d16:    mov     bx, 0x20
        mov     ds, bx
        mov     es, bx
        mov     ss, bx
        mov     esp, 0x6000
        mov     ebx, cr0
        and     bl, 0xFE
        mov     cr0, ebx
        ljmp    0xF000, OFFSET drm
drm:    xor     bx, bx
        mov     ss, bx
        mov     ds, bx
        mov     es, bx
        lidt    cs:[ivtr]
        sti                                     # (DOS runs with interrupts on: IRQ 0 arrives as vector 50h here)
        mov     cx, 200
        mov     bx, ax
1:      add     ax, bx
        rol     ax, 3
        xor     ax, cx
        loop    1b
        cli
        lidt    cs:[idtr]
        mov     ebx, cr0
        or      bl, 1
        mov     cr0, ebx
        .byte   0x66, 0xEA
        .long   B + OFFSET d32
        .word   0x08
        .code32
d32:    mov     bx, 0x10
        mov     ds, bx
        lss     esp, [SAVE + 8]
        pop     ecx
        pop     ebx
        pop     es
        pop     ds
        iretd
        .code16

# ---- real-mode handlers
rm08:   push    ax
        push    ds
        xor     ax, ax
        mov     ds, ax
        inc     dword ptr [0x700]
        mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     ax
        iret
rm50:   push    ds
        push    0
        pop     ds
        inc     dword ptr [0x708]
        pop     ds
        int     0x08
        iret

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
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
