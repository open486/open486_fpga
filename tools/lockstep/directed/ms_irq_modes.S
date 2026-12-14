# Self-checking simulation test (not lockstep: timer interrupts). The PIC remapped (master 50h, slave 70h), IRQ 0
# from the PIT, IF=1 everywhere outside the switch sequences. A loop runs the same work in four places:
#   F flat 32-bit PM code on a 32-bit stack; S 16-bit PM code (selector 18h) on a 16-bit stack; R real mode (entered
#   by the raw switch, the PM caches of DS / ES left 4G: the work reads 100000h+ "unreal"); H HLT waits in PM and in
#   real mode.
# PM interrupts: 386 interrupt gate 50h, reflected to real mode INT 08h (as DOS/4GW does), from F, S or H; real-mode
# interrupts: IVT 50h -> INT 08h. Each place checks its registers after every step and its checksum against a pass
# with IF=0.
# POST: B0 pass; B1 F checksum; B2 F register; B3 S checksum; B4 S register; B5 R checksum; B6 R register;
#       B7 an unexpected PM vector; B8 not enough interrupts; B9 some place never got an interrupt.
# [0x740..0x74C]: interrupts taken in F, S, R, H.
        .intel_syntax noprefix
        .code16
        .set GDT, 0x800
        .set IDT, 0x1000
        .set B, 0xF0000
        .set SAVE, 0x6F0
        .set NPASS, 12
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
        mov     word ptr [0x08 * 4], OFFSET rm08
        mov     word ptr [0x08 * 4 + 2], 0xF000
        mov     word ptr [0x50 * 4], OFFSET rm50
        mov     word ptr [0x50 * 4 + 2], 0xF000
        xor     eax, eax
        mov     di, 0x700
        mov     cx, 0x40
        rep stosw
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
        mov     al, 0x34
        out     0x43, al
        mov     al, 61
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
        mov     edi, 0x100000
        xor     ecx, ecx
1:      lea     eax, [ecx + ecx * 2 + 7]
        mov     [edi + ecx * 4], eax
        inc     ecx
        cmp     ecx, 0x4000
        jb      1b
        # reference pass, IF = 0
        call    placeF
        mov     [0x720], ebx
        call    placeS
        mov     [0x724], ebx
        call    placeR
        mov     [0x728], ebx
        mov     dword ptr [0x72C], 0
        sti
2:      mov     esi, 0x740
        call    placeF
        cmp     ebx, [0x720]
        mov     al, 0xB1
        jne     fin
        mov     esi, 0x744
        call    placeS
        cmp     ebx, [0x724]
        mov     al, 0xB3
        jne     fin
        mov     esi, 0x748
        call    placeR
        cmp     ebx, [0x728]
        mov     al, 0xB5
        jne     fin
        mov     esi, 0x74C
        call    placeH
        inc     dword ptr [0x72C]
        cmp     dword ptr [0x72C], NPASS
        jb      2b
        cli
        mov     al, 0xB8
        cmp     dword ptr [0x700], NPASS * 4
        jb      fin
        mov     al, 0xB9
        cmp     dword ptr [0x740], 0
        je      fin
        cmp     dword ptr [0x744], 0
        je      fin
        cmp     dword ptr [0x748], 0
        je      fin
        cmp     dword ptr [0x74C], 0
        je      fin
        mov     al, 0xB0
        jmp     fin
unexp:  mov     al, 0xB7
fin:    cli
        out     0x80, al
        mov     ebx, [0x740]
        mov     ecx, [0x744]
        mov     edx, [0x748]
        mov     esi, [0x74C]
        mov     edi, [0x700]
        mov     dx, 0x888C
        xor     al, al
        out     dx, al
4:      hlt
        jmp     4b

# interrupts taken while in a place: [ESI] += the count's change (the count read before / after)
        .macro  cnt_begin
        push    dword ptr [0x700]
        .endm
        .macro  cnt_end
        mov     eax, [0x700]
        sub     eax, [esp]
        add     [esi], eax
        add     esp, 4
        .endm

# ---- F: flat 32-bit, 32-bit stack
placeF: cnt_begin
        xor     ebx, ebx
        mov     edi, 0x100000
        xor     ecx, ecx
        mov     ebp, 0x13579BDF
        mov     edx, 0x2468ACE0
1:      add     ebx, [edi]
        xor     ebx, [edi + 0x40]
        rol     ebx, 7
        add     edi, 0x8C
        and     edi, 0x10FFFC
        cmp     ebp, 0x13579BDF
        jne     badF
        cmp     edx, 0x2468ACE0
        jne     badF
        inc     ecx
        cmp     ecx, 3000
        jb      1b
        cnt_end
        ret
badF:   mov     al, 0xB2
        jmp     fin

# ---- S: 16-bit PM code, 16-bit stack (SS 20h), DS / ES flat
placeS: cnt_begin
        mov     [0x6E0], esp
        ljmp    0x18, OFFSET s16
        .code16
s16:    mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x00005800
        xor     ebx, ebx
        mov     edi, 0x100000
        xor     ecx, ecx
        mov     ebp, 0x13579BDF
        mov     edx, 0x2468ACE0
1:      add     ebx, [edi]
        xor     ebx, [edi + 0x40]
        rol     ebx, 7
        push    bx
        pop     ax
        add     edi, 0x8C
        and     edi, 0x10FFFC
        cmp     ebp, 0x13579BDF
        jne     badS
        cmp     edx, 0x2468ACE0
        jne     badS
        cmp     sp, 0x5800
        jne     badS
        inc     ecx
        cmp     ecx, 3000
        jb      1b
        mov     ax, 0x10
        mov     ss, ax
        mov     esp, [0x6E0]
        .byte   0x66, 0xEA
        .long   B + OFFSET s32
        .word   0x08
badS:   .byte   0x66, 0xEA
        .long   B + OFFSET badS32
        .word   0x08
        .code32
badS32: mov     al, 0xB4
        jmp     fin
s32:    cnt_end
        ret

# ---- R: real mode (raw switch with IF = 0; IF restored there), DS / ES caches 4G
placeR: cnt_begin
        pushfd
        cli
        mov     [0x6E0], esp
        ljmp    0x18, OFFSET r16
        .code16
r16:    mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x6000
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rr
rr:     xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        lidt    cs:[ivtr]
        push    dword ptr [0x6E0]
        mov     eax, [0x6E0]
        test    byte ptr ss:[eax + 1], 2        # the caller's IF (pushed EFLAGS bit 9)
        jz      1f
        sti
1:      xor     ebx, ebx
        mov     edi, 0x100000
        xor     ecx, ecx
        mov     ebp, 0x13579BDF
        mov     edx, 0x2468ACE0
2:      add     ebx, [edi]
        xor     ebx, [edi + 0x40]
        rol     ebx, 7
        add     edi, 0x8C
        and     edi, 0x10FFFC
        cmp     ebp, 0x13579BDF
        jne     badR
        cmp     edx, 0x2468ACE0
        jne     badR
        cmp     sp, 0x6000 - 4
        jne     badR
        inc     ecx
        cmp     ecx, 3000
        jb      2b
        cli
        pop     dword ptr [0x6E0]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET r32
        .word   0x08
badR:   cli
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET badR32
        .word   0x08
        .code32
badR32: mov     ax, 0x10
        mov     ds, ax
        mov     al, 0xB6
        jmp     fin
r32:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, [0x6E0]
        popfd
        cnt_end
        ret

# ---- H: HLT in PM (3 interrupts), then in real mode (3)
placeH: cnt_begin
        hlt
        hlt
        hlt
        cli
        mov     [0x6E0], esp
        ljmp    0x18, OFFSET h16
        .code16
h16:    mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x6000
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET hr
hr:     xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        lidt    cs:[ivtr]
        sti
        hlt
        hlt
        hlt
        cli
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + OFFSET h32
        .word   0x08
        .code32
h32:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, [0x6E0]
        sti
        cnt_end
        ret

# ---- PM IRQ 0 (vector 50h) from F, S or H: reflect to real mode INT 08h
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
        .code16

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
rm50:   int     0x08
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
