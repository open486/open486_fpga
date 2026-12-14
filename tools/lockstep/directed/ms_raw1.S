# Directed lockstep test (mode switching, DOS extender raw path): RM -> PM -> RM, several ways, and real mode run
# with the descriptor caches protected mode left behind ("unreal" segments).
#   A: MOV CR0 (PE=1), far JMP to a 16-bit code segment; DS / ES / FS / GS loaded with 16-bit 64K, flat 4G and
#      expand-down descriptors (GDT in RAM, accessed bits clear: set by the loads, read back); MOV CR0 (PE=0), far
#      JMP; real mode reads through the old caches (base 10000h behind DS = 28h, ES 4G limit with a 32-bit offset,
#      GS base 100000h), then reloads each segment (base = sel * 16, limit kept: ES still reaches 100100h).
#   B: LMSW sets PE, far JMP to a flat 32-bit code segment; LMSW cannot clear PE; SS loaded with a 32-bit (B=1)
#      descriptor and ESP above 64K; back to real mode through a 16-bit segment; PUSH / POP / CALL / RET in real
#      mode on the B=1 stack (ESP, not SP); MOV SS in real mode keeps B; then PM again to load a 16-bit SS.
#   C: PE set and no far jump: data segment loads, a near CALL, a short JMP with the real-mode CS cache; then into
#      PM code with a far RET; then an IRET into a 32-bit code segment based at F0000h.
#   D: PE cleared and no far jump: segment loads and a near JMP with the PM CS cache (selector 18h), then the far
#      JMP. Repeated (5 round trips through A..D).
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_raw1.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set GDT, 0x800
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
        # markers: 00380h (DS = 28h as a real-mode segment, offset 100h), 10100h (base 10000h + 100h),
        # 22000h (FS: base 20000h + 2000h), 00500h (ES = 10h real: 100h + 400h)
        mov     dword ptr [0x380], 0x28028028
        mov     dword ptr [0x500], 0x01000500
        mov     ax, 0x1000
        mov     es, ax
        mov     dword ptr es:[0x100], 0x10010010
        mov     ax, 0x2000
        mov     es, ax
        mov     dword ptr es:[0x2000], 0x22002200
        # the GDT to RAM (accessed bits clear)
        xor     ax, ax
        mov     es, ax
        push    cs
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        lgdt    cs:[gdtr]
        mov     bp, 5                           # round trips
round:
# ---------------- A
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET pmA
pmA:    mov     ax, 0x28
        mov     ds, ax                          # 16-bit data, base 10000h
        mov     ebx, [0x100]                    # 10010010
        mov     ax, 0x10
        mov     es, ax                          # flat 4G
        mov     edi, 0x100000
        mov     dword ptr es:[edi], 0xCAFEBABE
        mov     dword ptr es:[edi + 4], 0x5EB5EB00
        mov     dword ptr es:[edi + 0x100], 0x10010000
        mov     ax, 0x30
        mov     fs, ax                          # expand-down, base 20000h, limit 0FFFh
        mov     ecx, fs:[0x2000]                # 22002200
        mov     ax, 0x40
        mov     gs, ax                          # base 100000h
        mov     edx, gs:[4]                     # 5EB5EB00
        mov     esi, es:[GDT + 0x28 + 4]        # accessed bits now set
        mov     edi, es:[GDT + 0x30 + 4]
        add     ebx, esi
        add     ecx, edi
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rmA
rmA:    mov     ebx, [0x100]                    # DS cache: base 10000h still
        mov     edi, 0x100000
        mov     ecx, es:[edi]                   # ES: 4G limit, 32-bit offset: CAFEBABE
        mov     edx, gs:[4]                     # GS base 100000h: 5EB5EB00
        mov     esi, fs:[0x2000]                # 22002200
        mov     ax, ds
        mov     ds, ax                          # 28h * 16 = 280h
        mov     ebx, [0x100]                    # 28028028
        mov     ax, es
        mov     es, ax                          # 100h, limit still 4G
        mov     ecx, es:[edi]                   # 100100h: 10010000
        mov     edx, es:[0x400]                 # 500h: 01000500
        mov     ax, 0x1000
        mov     gs, ax
        mov     edx, gs:[0x100]                 # 10010010
        mov     ax, 0x2000
        mov     fs, ax
        mov     esi, fs:[0x2000]                # 22002200 (expand-down attributes kept, offset above the limit)
        mov     ax, gs
        mov     cx, fs
# ---------------- B
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        smsw    ax
        or      al, 1
        lmsw    ax
        .byte   0x66, 0xEA
        .long   0xF0000 + pmB
        .word   0x08
        .code32
pmB:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x110000                   # above 64K
        push    0x12345678
        smsw    ax
        and     al, 0xFE
        lmsw    ax                              # cannot clear PE
        smsw    bx
        mov     ecx, cr0
        and     ecx, 0x9FFFFFFF                 # (CD / NW: QEMU's reset value differs)
        pop     edx
        ljmp    0x18, OFFSET pmB16
        .code16
pmB16:  mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rmB
rmB:    xor     ax, ax
        mov     ds, ax
        push    ax                              # SS B=1: ESP - 2 = 10FFFEh
        push    0xABCD
        pushd   0x13572468
        pop     ebx
        pop     cx
        pop     dx
        mov     ax, ss
        mov     ss, ax                          # real-mode load: base 100h, B kept
        mov     esp, 0x10F000
        call    near_sub                        # pushes at ESP
        mov     edi, 0x10F000 - 2 + 0x100
        mov     eax, [edi]                      # (DS = 0, 4G limit: the return IP at SS:ESP-2 = 100h + 10EFFEh)
        mov     ebx, esp
        xor     ax, ax
        mov     ss, ax
        mov     esp, 0x7000
        # PM again: a 16-bit SS
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET pmB2
pmB2:   mov     ax, 0x20
        mov     ss, ax                          # 16-bit, B=0
        mov     esp, 0x5A5A7000
        push    ax                              # SP only: 6FFEh
        pop     ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rmB2
rmB2:   xor     ax, ax
        mov     ss, ax
        push    ax                              # SP only again
        pop     ax
        mov     esp, 0x7000
# ---------------- C
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        mov     ax, 0x28                        # PM loads with the real-mode CS
        mov     ds, ax
        mov     ebx, [0x100]
        mov     ax, 0x20
        mov     ss, ax
        call    near_sub
        jmp     short 1f
        hlt
1:      push    0x18
        push    OFFSET pmC
        retf                                    # far RET into PM
pmC:    mov     ax, 0x10
        mov     es, ax
        mov     edi, 0x100000
        mov     ecx, es:[edi]
        pushf
        push    0x48
        push    OFFSET pmC32
        iret                                    # 16-bit IRET into 32-bit code, base F0000h
        .code32
pmC32:  mov     edx, 0x11111111
        call    near_sub32
        mov     esi, esp
        ljmp    0x18, OFFSET pmD
        .code16
# ---------------- D
pmD:    mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        xor     ax, ax                          # real mode, CS cache from 18h
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ebx, [0x380]
        jmp     short 1f
        hlt
1:      call    near_sub
        mov     cx, cs
        ljmp    0xF000, OFFSET rmD
rmD:    mov     dx, cs
        dec     bp
        jnz     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

near_sub:
        add     eax, 0x01010101
        ret
        .code32
near_sub32:
        add     eax, 0x02020202
        ret
        .code16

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
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
