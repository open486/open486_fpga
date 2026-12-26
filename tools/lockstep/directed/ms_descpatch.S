# Directed lockstep test: descriptors written through a GDT alias and loaded right away, as DOS/4GW (DOS/16M) does in
# its mode switch (its PM->RM path widens the SS descriptor's limit with XCHG ES:[BX],AX, MOV SS,BX, XCHG back; its
# stack switch writes base bytes of a descriptor with MOV [SI+2],DI / MOV [SI+4],DL / MOV [SI+7],DH, then MOV SS,SI).
# Each step stores into the descriptor and immediately loads a segment register from it (MOV / POP / LDS / LSS / far
# JMP / LLDT + an LDT selector), then reads memory through it: a load that sees the old descriptor reads the wrong
# marker. Then the DOS/4GW PM->RM shape: MOV EAX,CR0; BTR EAX,31; JAE; STR m16; AND AX,mask; MOV CR0,EAX; far JMP to
# the next instruction; MOV SS,BX; MOV DS,CS:[m]; LIDT m. 9 rounds with changing bases.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_descpatch.S real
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
        mov     es, ax
        push    cs
        pop     ds
        mov     si, OFFSET gdt
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
        rep movsw
        xor     ax, ax
        mov     ds, ax
        # markers: at 10000h * k + 100h: k * 01010101h, k = 1..9 (written through an unreal ES below)
        mov     word ptr [0x6C0], 0x0       # LDS / LSS pointers: offset, selector 40h
        mov     word ptr [0x6C2], 0x40
        mov     dword ptr [0x6C4], 0x100
        mov     word ptr [0x6C8], 0x40
        mov     word ptr [0x6D0], 0x0FFF    # the IDTR images
        mov     dword ptr [0x6D2], 0x0
        mov     word ptr [0x6D8], 0x03FF
        mov     dword ptr [0x6DA], 0x0
        mov     word ptr [0x6E0], 0x0001    # the CR0 bits the switch clears (DOS/4GW: AND AX, NOT [mask])
        mov     word ptr [0x1C * 4], OFFSET irq1c
        mov     word ptr [0x1C * 4 + 2], 0xF000
        lgdt    cs:[gdtr]
        smsw    ax
        or      al, 1
        lgdt    cs:[gdtr]
        lidt    [0x6D0]
        lmsw    ax
        ljmp    0x18, OFFSET 1f
1:      mov     ax, 0x10
        mov     es, ax
        mov     ecx, 1
2:      mov     eax, cs:[ktab + ecx * 4]        # k * 01010101h (no IMUL: its undefined flags)
        push    cx                              # EDI = k << 16 (no SHL: OF undefined for counts > 1)
        push    0
        pop     edi
        mov     es:[edi + 0x100], eax
        inc     ecx
        cmp     ecx, 10                         # (k <= 9: RAM below A0000h; the ROM at F0000h is writable here)
        jb      2b
        mov     ax, 0x20
        mov     ss, ax
        mov     bp, 1
round:
# ---- base bytes by byte / word stores, then MOV SS / DS
        mov     ax, 0x08                        # GDT alias
        mov     ds, ax
        mov     si, 0x40
        xor     di, di                          # base 15:0
        mov     dx, bp                          # base 23:16 = k; base 31:24 = 0
        mov     [si + 2], di
        mov     [si + 4], dl
        xor     dh, dh
        mov     [si + 7], dh
        mov     ss, si                          # SS = 40h, base k * 10000h
        mov     eax, ss:[0x100]
        mov     ds, si
        mov     ebx, [0x100]
        # the next k, the same descriptor, through POP DS and LDS / LSS
        mov     ax, 0x08
        mov     es, ax
        mov     dx, bp
        inc     dx
        cmp     dx, 10
        jb      3f
        mov     dx, 1
3:      mov     es:[si + 4], dl
        push    si
        pop     ds
        mov     ecx, [0x100]
        mov     es:[si + 4], dh                 # base 23:16 = 0 now (DH = 0)
        mov     ax, 0x20
        mov     ds, ax
        mov     es:[si + 4], dl
        lds     di, [0x6C0]                     # (DS = 20h: 0:6C0) -> DS = 40h
        mov     edx, [0x100]
        mov     ax, 0x20
        mov     ds, ax
        mov     byte ptr es:[si + 4], 0x05
        lss     esp, [0x6C4]                    # SS = 40h, base 50000h
        mov     esi, ss:[0]
        mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x7000
        mov     si, 0x40
# ---- the limit by XCHG through the alias (DOS/4GW's SS widening), then MOV SS
        mov     word ptr es:[si], 0x0FFF        # limit 0FFFh
        mov     ss, si
        mov     bx, si
        mov     ax, 0xFFFF
        xchg    es:[bx], ax                     # limit FFFFh
        mov     ss, bx
        xchg    es:[bx], ax                     # back to 0FFFh (the SS cache keeps FFFFh)
        mov     edi, ss:[0x100]
        mov     ax, 0x20
        mov     ss, ax
        mov     esp, 0x7000
# ---- a code descriptor patched, then a far JMP through it (base F0000h + k * 0: the same code, D flips)
        mov     byte ptr es:[0x48 + 6], 0x40    # 48h: D = 1
        ljmp    0x48, OFFSET c32
        .code32
c32:    mov     eax, 0x32323232                 # (decoded as 32-bit)
        mov     byte ptr es:[0x48 + 6], 0x00    # D = 0
        ljmp    0x48, OFFSET c16
        .code16
c16:    mov     eax, 0x16161616                 # (decoded as 16-bit with 66)
        mov     byte ptr es:[0x48 + 6], 0x40
        ljmp    0x18, OFFSET c18
c18:
        mov     word ptr es:[0x40], 0xFFFF      # 40h: limit FFFFh again (the next round's stack is above 0FFFh)
# ---- the LDT descriptor's base patched, LLDT, an LDT selector loaded
        mov     ax, bp
        add     ax, ax
        add     ax, ax
        add     ax, ax
        add     ax, ax
        add     ax, 0x2000                      # LDT at 2000h + k * 10h (each holds one data descriptor for base k * 10000h)
        mov     es:[0x50 + 2], ax
        mov     ax, 0x10
        mov     ds, ax
        movzx   edi, ax
        mov     di, bp
        add     di, di
        add     di, di
        add     di, di
        add     di, di
        add     di, 0x2000
        mov     dword ptr [di], 0x0000FFFF
        mov     dx, bp
        mov     [di + 4], dl
        mov     byte ptr [di + 5], 0x93
        mov     word ptr [di + 6], 0
        mov     ax, 0x50
        lldt    ax
        mov     ax, 0x04
        mov     fs, ax
        mov     ecx, fs:[0x100]
# ---- the DOS/4GW PM -> RM shape
        mov     ax, 0x20
        mov     ds, ax
        mov     es, ax
        mov     bx, 0x0000
        mov     ax, ds
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        push    eax
        push    cx
        mov     eax, cr0
        mov     byte ptr [0x6F0], 0
        btr     eax, 31
        jae     4f
        mov     byte ptr [0x6F0], 1
        str     [0x6F2]
4:      mov     cx, [0x6E0]
        not     cx
        and     ax, cx
        pop     cx
        mov     cr0, eax
        ljmp    0xF000, OFFSET 5f
5:      mov     ss, bx
        mov     ds, cs:[zero]
        mov     gs, [0x6C2]
        mov     fs, [0x6C2]
        lidt    [0x6D8]
        pop     eax
        mov     ax, gs
        int     0x1C                            # (IVT 1Ch -> iret)
# ---- back to PM (DOS/4GW's RM -> PM shape)
        smsw    ax
        or      al, 1
        lgdt    cs:[gdtr]
        lidt    [0x6D0]
        lmsw    ax
        ljmp    0x18, OFFSET 6f
6:      mov     ax, 0x08
        mov     es, ax
        mov     ax, 0x20
        mov     ss, ax
        mov     ds, ax
        inc     bp
        cmp     bp, 10
        jb      round
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 7f
7:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        lidt    [0x6D8]
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
irq1c:  iret
zero:   .word   0
        .p2align 2
ktab:   .long   0, 0x01010101, 0x02020202, 0x03030303, 0x04040404, 0x05050505, 0x06060606, 0x07070707, 0x08080808, 0x09090909

        .p2align 3
gdt:    .quad   0
        .quad   0x000092000800FFFF              # 08: the GDT alias (base 800h)
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
        .quad   0x000092000000FFFF              # 20: 16-bit data, base 0, 64K
        .quad   0                               # 28
        .quad   0                               # 30
        .quad   0                               # 38
        .quad   0x000092000000FFFF              # 40: patched
        .quad   0x00409A0F0000FFFF              # 48: code, base F0000h, patched D
        .quad   0x0000820020000007              # 50: LDT, base patched
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
