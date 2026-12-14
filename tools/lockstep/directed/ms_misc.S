# Directed lockstep test (mode switching, DOS extender details): segment register loads in real mode through POP / MOV
# / LDS / LES / LFS / LGS / LSS (16- and 32-bit offsets) and in protected mode (16- and 32-bit code), each followed by
# a read through the segment; far JMP / CALL through m16:16 and m16:32 in real mode (66 RETF back); single-step (TF)
# across MOV SS + MOV ESP and POP SS (LSS under TF: ms_lss_tf.S) in real mode and in 32-bit / 16-bit protected mode; 66-prefixed
# PUSH / POP of segment registers; 16-bit code with 32-bit operands right after a far JMP into it. 3 rounds.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_misc.S real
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
        mov     di, IDT
        mov     cx, 0x400
        rep stosw
        # PM #DB: 386 interrupt gate -> 32-bit code at F0000h (logs the return EIP)
        mov     word ptr [IDT + 8], OFFSET pmdb
        mov     word ptr [IDT + 8 + 2], 0x48
        mov     word ptr [IDT + 8 + 4], 0x8E00
        mov     word ptr [1 * 4], OFFSET rmdb
        mov     word ptr [1 * 4 + 2], 0xF000
        mov     word ptr [0x5FE], 0x5000        # #DB log pointer (0:5000h..)
        # markers: segment s (real mode) at linear s * 16 + 10h holds s * 10000h + s
        .irp    s, 0x0100, 0x0200, 0x0300, 0x0400, 0x0500, 0x0600, 0x0700
        mov     dword ptr [\s * 16 + 0x10], \s * 0x10000 + \s
        .endr
        push    0x1000
        pop     es
        mov     dword ptr es:[0x10], 0x10010010             # base 10000h (GDT 28h) + 10h
        push    0
        pop     es
        # far pointers: 0:0700 m16:16 (100h), 0:0704 (200h), 0:0710 m16:32 (300h), ...
        mov     word ptr [0x6C0], 0x0000
        mov     word ptr [0x6C2], 0x0100
        mov     word ptr [0x6C4], 0x0000
        mov     word ptr [0x6C6], 0x0200
        mov     dword ptr [0x6C8], 0x7000
        mov     word ptr [0x6CC], 0x0000
        mov     word ptr [0x6D0], 0x0000
        mov     word ptr [0x6D2], 0x0300
        mov     word ptr [0x6D4], 0x0000
        mov     word ptr [0x6D6], 0x0400
        mov     dword ptr [0x6D8], 0x00006F00
        mov     word ptr [0x6DC], 0x0000
        # far code pointers (real mode)
        mov     word ptr [0x6E0], OFFSET rj1
        mov     word ptr [0x6E2], 0xF000
        mov     dword ptr [0x6E8], OFFSET rj2
        mov     word ptr [0x6EC], 0xF000
        mov     dword ptr [0x6F0], OFFSET rsub32
        mov     word ptr [0x6F4], 0xF000
        # PM pointers: selector 28h (base 10000h), 20h
        mov     dword ptr [0x680], 0x10
        mov     word ptr [0x684], 0x28
        mov     word ptr [0x688], 0x10
        mov     word ptr [0x68A], 0x28
        mov     dword ptr [0x690], 0x7000
        mov     word ptr [0x694], 0x20
        mov     word ptr [0x698], 0x6F00
        mov     word ptr [0x69A], 0x20
        mov     dword ptr [0x6B0], 0x7800
        mov     word ptr [0x6B4], 0x10
        lgdt    cs:[gdtr]
        mov     bp, 3
round:
# ---------------- real mode segment loads
        push    0x0100
        pop     ds
        mov     eax, [0x10]
        mov     bx, 0x0200
        mov     es, bx
        mov     ebx, es:[0x10]
        push    0x0300
        pop     fs
        mov     ecx, fs:[0x10]
        push    0x0400
        pop     gs
        mov     edx, gs:[0x10]
        xor     si, si
        mov     ds, si
        lds     si, [0x6C0]                     # DS = 100h
        mov     eax, [0x10]
        xor     di, di
        mov     ds, di
        les     di, [0x6C4]                     # ES = 200h
        mov     ebx, es:[0x10]
        lfs     si, [0x6D0]                     # (DS = 0)
        mov     ecx, fs:[0x10]
        lgs     si, [0x6D4]
        mov     edx, gs:[0x10]
        .byte   0x66
        lds     si, [0x6D0]                     # 66 LDS: m16:32 (offset 0, selector 300h... at 6D4: 0)
        mov     eax, [0x10]
        xor     ax, ax
        mov     ds, ax
        lss     esp, [0x6C8]                    # 66 LSS m16:32: SS 0, ESP 7000h
        lss     sp, [0x6D8]                     # LSS m16:16 (offset 6F00h, selector 0)
        lss     esp, [0x6C8]
        .byte   0x66
        push    ds
        .byte   0x66
        push    es
        push    fs
        pop     ax
        pop     ecx
        pop     edx
        push    0x0500
        pop     ss                              # (a pop that loads SS)
        mov     esi, ss:[0x10]
        push    0
        pop     ss
        mov     sp, 0x7000
        # far JMP / CALL through memory in real mode
        .byte   0xFF, 0x2E                      # JMP FAR m16:16 [6E0h]
        .word   0x6E0
        hlt
rj1:    .byte   0x66, 0xFF, 0x2E                # JMP FAR m16:32 [6E8h]
        .word   0x6E8
        hlt
rj2:    .byte   0x66, 0xFF, 0x1E                # CALL FAR m16:32 [6F0h]: 32-bit CS:EIP pushed
        .word   0x6F0
        mov     edi, esp
        # TF: MOV SS + MOV ESP, POP SS, LSS in real mode
        mov     word ptr [0x5FE], 0x5000
        pushf
        pop     ax
        or      ah, 1
        push    ax
        xor     ax, ax
        popf                                    # TF on
        mov     ss, ax                          # shadow
        mov     esp, 0x7000                     # trap after this one
        push    ss
        pop     ss                              # shadow
        nop                                     # trap
        pushf
        pop     ax
        and     ah, 0xFE
        push    ax
        popf
        mov     si, [0x5FE]
# ---------------- protected mode, 16-bit code
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET p16
p16:    mov     eax, 0x12345678                 # 66-prefixed right after the far JMP
        add     eax, 0x11111111
        xor     ax, ax
        mov     ds, ax                          # null selector: allowed
        mov     ax, 0x20
        mov     ds, ax
        push    0x28
        pop     es
        mov     ebx, es:[0x10]                  # 10010010
        lfs     di, [0x688]                     # FS = 28h
        mov     ecx, fs:[0x10]
        .byte   0x66
        lgs     di, [0x680]                     # 66 LGS m16:32
        mov     edx, gs:[0x10]
        lss     sp, [0x698]                     # SS = 20h, SP 6F00h
        lss     esp, [0x690]
        .byte   0x66
        push    es
        .byte   0x66
        pop     fs
        mov     ecx, fs:[0x10]
        # TF in 16-bit PM
        pushf
        pop     ax
        or      ah, 1
        push    ax
        mov     ax, 0x20
        popf
        mov     ss, ax                          # shadow
        mov     esp, 0x7000
        push    ss
        pop     ss
        nop
        pushf
        pop     ax
        and     ah, 0xFE
        push    ax
        popf
        .byte   0x66, 0xEA
        .long   B + OFFSET p32
        .word   0x08
        .code32
p32:    mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        lss     esp, [0x6B0]                    # SS 10h, ESP 7800h
        lds     ebx, [0x680]                   # DS = 28h, EBX = 10h
        mov     eax, [ebx]
        mov     cx, 0x10
        mov     ds, cx
        les     edi, [0x680]
        mov     eax, es:[0x10]
        lfs     esi, [0x680]
        lgs     esi, [0x680]
        push    0x10
        pop     es
        push    fs
        pop     gs
        .byte   0x66
        push    ds                              # 16-bit PUSH DS
        .byte   0x66
        pop     es
        # TF in 32-bit PM
        pushfd
        or      dword ptr [esp], 0x100
        mov     ax, 0x10
        popfd
        mov     ss, ax                          # shadow
        mov     esp, 0x7800
        push    ss
        pop     ss
        nop
        pushfd
        and     dword ptr [esp], 0xFFFFFEFF
        popfd
        ljmp    0x18, OFFSET b16
        .code16
b16:    mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rm2
rm2:    xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        lidt    cs:[ivtr]
        mov     si, [0x5FE]
        mov     ebx, [0x5000]
        mov     ecx, [0x5004]
        mov     edx, [0x5008]
        mov     edi, [0x500C]
        mov     eax, [0x5010]
        dec     bp
        jnz     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

rsub32: add     eax, 0x32323232
        .byte   0x66, 0xCB                      # RETFD
rmdb:   push    bp                              # log the return IP
        push    di
        push    ds
        xor     di, di
        mov     ds, di
        mov     bp, sp
        mov     di, [0x5FE]
        push    word ptr ss:[bp + 6]
        pop     word ptr [di]
        add     word ptr [0x5FE], 2
        pop     ds
        pop     di
        pop     bp
        iret
        .code32
pmdb:   push    eax                             # (any stack: SS B=0 or 1 - only ESP-relative through EBP)
        push    edi
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        movzx   edi, word ptr [0x5FE]
        mov     eax, [esp + 12]
        mov     [edi], ax
        add     word ptr [0x5FE], 2
        pop     ds
        pop     edi
        pop     eax
        iretd
        .code16

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
        .quad   0x000092010000FFFF              # 28: 16-bit data, base 10000h
        .quad   0x0000960200000FFF              # 30
        .quad   0x008F92000000FFFF              # 38
        .quad   0x000092100000FFFF              # 40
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
