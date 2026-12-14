# Core 3 (gdifix): Windows 95 KERNEL32's QT_Thunk (32 -> 16 bits) as Explorer's CreateCompatibleDC call meets it
# (board C3h2: GDI 040F:54FE `retf 2` popped CS = 0 - the far return frame the thunk pushed was wrong).
# c3x_qtthunk2: paged; before each thunk a ring-0 handler (INT 42h, as VMM's selector services) rebases the 16-bit
# stack selector (an LDT entry written through a second, supervisor linear mapping of the LDT page) and the thread's
# negated base, as QT_Thunk's own rebase path (BFF7293C) does when SP leaves 5000h-DFFFh; the thunk's MOV SS must see
# the new base.
# c3x_qtthunk3: ... and the handler also drops translations as VMM does around a page-in / context switch: the PTEs of
# the flat stack's pages and the stub pointer's page lose A / D (the next store walks to set D), INVLPG of them, or a
# CR3 reload (by the round's ECX bits).
# Ring 3, flat 32-bit code and stack; QT_Thunk pushes the 16:16 return stub (PUSH m32) and the 16:16 target, switches
# to a 16-bit stack selector (B = 0) whose base aliases the flat stack (flat ESP = base + SP), RETFs (66 CB) to a
# 16-bit function that reads the caller's CS ([bp+4]) and returns with RETF 2 to a 16-bit stub; the stub jumps
# (66 EA) to the flat return path, which switches back (MOVZX / LEA ESP). The stack position moves every round.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set SBASE, 0x57000                     # the 16-bit stack selector's base (not 64K aligned, as Win95's)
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
        mov     dword ptr [0x50000], OFFSET stub16 + 0x3B0000        # the return stub's 16:16 (KERNEL32's [BFFBC07C])
        mov     dword ptr [0x50004], -SBASE                       # the thread's negated 16-bit stack base (TDB+78h)
        mov     dword ptr [0x50008], 0                            # checksum
        mov     edi, 0x20000                    # page directory 20000h, tables 21000h (0-4 MB identity, user)
        mov     ecx, 3072                       # and 22000h (4 MB: 400000h -> the LDT page 60000h, supervisor)
        xor     eax, eax
        rep     stosd
        mov     edi, 0x60000
        mov     ecx, 1024
        rep     stosd
        mov     dword ptr [0x20000], 0x21007
        mov     dword ptr [0x20004], 0x22003
        mov     edi, 0x21000
        mov     eax, 7
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        loop    3b
        mov     dword ptr [0x22000], 0x60003
        mov     dword ptr [0x60008], 0x7000FFFF  # LDT 0Fh: data16 ring 3, base 57000h, B = 0
        mov     dword ptr [0x6000C], 0x0000F205
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000
        mov     cr0, eax
        mov     ax, 0x48
        lldt    ax
        cld
        push    0x23                            # to ring 3, flat
        push    0x0005FA80
        push    0x0202
        push    0x1B
        push    OFFSET B + r3
        iretd
int42:  push    ebx                             # (ring 0) rebase LDT 0Fh to EAX, through the 400000h alias
        push    ecx
        mov     ebx, eax
        shl     ebx, 16
        or      ebx, 0xFFFF
        mov     ecx, eax
        shr     ecx, 16
        and     ecx, 0xFF
        or      ecx, 0xF200
        mov     edx, eax
        and     edx, 0xFF000000
        or      ecx, edx
        mov     [0x400008], ebx
        mov     [0x40000C], ecx
        neg     eax
        mov     [0x50004], eax
        test    cl, 1
        jz      1f
        and     dword ptr [0x21000 + 0x5F * 4], ~0x60
        and     dword ptr [0x21000 + 0x5E * 4], ~0x60
        invlpg  [0x5F000]
        invlpg  [0x5E000]
1:      test    cl, 2
        jz      1f
        and     dword ptr [0x21000 + 0x50 * 4], ~0x60
        invlpg  [0x50000]
1:      test    cl, 4
        jz      1f
        mov     eax, cr3
        mov     cr3, eax
1:      pop     ecx
        pop     ebx
        iretd
fin:    mov     al, 0xEE                        # INT 41h from ring 3 lands here
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

r3:     mov     ax, 0x23
        mov     ds, ax
        mov     es, ax
        mov     ecx, 64
1:      push    ecx
        mov     eax, ecx                        # move the frame: ESP -= (ECX & 7) * 4 + ((ECX & 8) ? 2 : 0)
        and     eax, 7
        shl     eax, 2
        mov     edx, ecx
        and     edx, 8
        shr     edx, 2
        add     eax, edx
        sub     esp, eax
        push    eax
        mov     eax, ecx                        # the 16-bit stack's new base: 52000h + (ECX & 7Fh) * 30h
        and     eax, 0x7F
        imul    eax, eax, 0x30
        add     eax, 0x52000
        int     0x42
        call    caller
        pop     eax
        add     esp, eax
        pop     ecx
        add     [0x50008], eax
        loop    1b
        mov     eax, [0x50008]
        int     0x41

caller: push    ebp                             # the 32-bit side of a flat thunk: frame, 16-bit argument, QT_Thunk
        mov     ebp, esp
        sub     esp, 0x3C
        push    ebx
        push    esi
        push    edi
        .byte   0x66, 0x6A, 0x00                # push word 0 (CreateCompatibleDC(NULL))
        mov     edx, OFFSET gdi_ccdc + 0x330000
        call    qt_thunk
        movzx   eax, ax
        add     eax, edx
        pop     edi
        pop     esi
        pop     ebx
        leave
        ret

qt_thunk:                                       # KERNEL32 BFF728DE..BFF7293A
        pop     dword ptr [ebp - 0x24]
        push    dword ptr [0x50000]
        push    edx
        mov     [ebp - 4], ebx
        mov     [ebp - 8], esi
        mov     [ebp - 0xC], edi
        mov     ebx, [0x50004]
        lea     eax, [esp + ebx - 0x5000]
        cmp     eax, 0x9000
        jae     qt_bad
        lea     esi, [esp + ebx]
        mov     dx, 0x0F
        neg     ebx
        mov     word ptr [ebx + 0xA], 0x10
        mov     [ebp - 0x20], ebx
        mov     edi, ss
        mov     ss, edx
        mov     esp, esi
        sub     ebp, ebx
        mov     esi, fs
        .byte   0x66, 0xCB                      # retf (16-bit)
qt_bad: int     0x41

qt_ret:                                         # KERNEL32 BFF72964..: back to the flat stack
        mov     es, edi
        movzx   ebp, bp
        mov     ecx, [ebp - 0x20]
        add     ebp, ecx
        movzx   ebx, sp
        mov     ss, edi
        lea     esp, [ecx + ebx]
        mov     ebx, [ebp - 4]
        mov     esi, [ebp - 8]
        mov     edi, [ebp - 0xC]
        jmp     dword ptr [ebp - 0x24]

        .code16
gdi_ccdc:                                       # GDI.EXE 0001:54E6 CreateCompatibleDC
        push    bp
        mov     bp, sp
        push    OFFSET gdi_r2
        mov     bx, [bp + 6]
        call    gdi_chk
        push    word ptr [bp + 6]
        push    cs
        call    gdi_far
        pop     cx
        call    gdi_own
        pop     bp
        retf    2
gdi_r2: retf    2
gdi_chk:or      bx, bx                          # (5E69: the handle check)
        je      1f
        mov     ax, 0x4F4D
1:      ret
gdi_far:push    bp                              # (0E8C: a far routine, RETF 2)
        mov     bp, sp
        push    ds
        push    si
        push    di
        mov     ax, [bp + 6]
        mov     si, sp
        sub     sp, 0x20
        mov     di, sp
        mov     word ptr ss:[di], ax
        mov     word ptr ss:[di + 2], si
        add     sp, 0x20
        pop     di
        pop     si
        pop     ds
        pop     bp
        retf    2
gdi_own:mov     ax, 0x08E6                      # (6175: the caller's CS to a KERNEL routine)
        push    ax
        push    dx
        push    word ptr [bp + 4]
        lcall   0x33, OFFSET krn_own
        mov     cx, ax
        pop     dx
        pop     ax
        add     ax, cx
        ret
krn_own:push    bp
        mov     bp, sp
        mov     ax, [bp + 6]                    # the selector
        xor     ax, 0x1111
        pop     bp
        retf    2
stub16: .byte   0x66, 0xEA                      # the return stub: jmp far 1B:qt_ret (32-bit)
        .long   B + qt_ret
        .word   0x1B
        .code32

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFA000000FFFF              # 18 (1B) code32 ring 3
        .quad   0x00CFF2000000FFFF              # 20 (23) data32 ring 3
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x0000FA0F0000FFFF              # 30 (33) code16 ring 3, base F0000 ("GDI")
        .quad   0x0000FA0F0000FFFF              # 38 (3B) code16 ring 3, base F0000 (the thunk stub's segment)
        .quad   0x0000F2057000FFFF              # 40 (43) data16 ring 3, base 57000h, B = 0 (the stack alias)
        .word   0x0FFF, 0x0000                  # 48 LDT at 60000h
        .byte   0x06, 0x82, 0x00, 0x00
gdt_end:
        .org    0x8200                          # the IDT: 41h (DPL 3) to fin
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
