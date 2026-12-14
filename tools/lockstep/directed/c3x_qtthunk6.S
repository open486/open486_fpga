# Self-checking simulation test (not lockstep: timer interrupts QEMU does not model) - run it with tools/core3/selfchk_run.sh.
# Core 3 (gdifix): Windows 95 KERNEL32's QT_Thunk (32 -> 16 bits) as Explorer's CreateCompatibleDC call meets it
# (board C3h4: GDI 0001:54FE / 0001:5501 `retf 2` with SP 2 too high - GDI's entry SP was 2 above the stub's frame).
# c3x_qtthunk6 (self-checking, not lockstep: IRQ timing): as c3x_qtthunk5 with the timer interrupting all the time
# (PIT period 37, ring 3 -> ring 0 -> IRETD back onto the 16-bit alias stack). GDI's entry checks its frame: [SP] must
# be the stub's 16:16. POST B0 = pass; BF = a wrong frame ([50030h] count, [50034h] = SP, [50038h] = the frame's
# first dword); BD = no timer interrupt was taken.
# c3x_qtthunk5: as c3x_qtthunk4, and the 16-bit target is not there when the o16 RETF reaches it, as for a discarded
# Win16 segment or a paged-out page: by round, GDI's code selector (an LDT one) is marked not present from ring 3
# (#NP at the RETF: the handler marks it present and IRETs, the RETF runs again), and / or GDI's code page is unmapped
# (#PF on the fetch of the target, after the RETF).
# c3x_qtthunk4: as Win95 does it, all in ring 3 and with no ring change between the descriptor write and MOV SS:
# - GDI32's caller (PUSH ECX = the thunk index, o16 PUSH WORD [EBP+8], CALL [pointer]) reaches a thunk stub that a
#   KERNEL32 patcher (ordinal 90) rewrites in place (self-modifying code: REP MOVSB, a dword, then the first word) and
#   jumps into; the stub is put back to its unpatched form every round;
# - QT_Thunk's rebase path (BFF7293C -> BFF7250F -> BFF71EC8): a new 16-bit alias selector (B = 0) is written straight
#   into the LDT from ring 3 (MOV [EDX],EAX / MOV [EDX+4],ECX), its slot and base move every round; then lea esi /
#   mov ss,edx (EDX's high half not zero) / mov esp,esi / o16 RETF (66 CB) into the 16-bit function.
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
        mov     dword ptr [0x50000], OFFSET stub16 + 0x3B0000        # the return stub's 16:16 (KERNEL32's [BFFBC07C])
        mov     dword ptr [0x51078], 0x10000    # the thread's negated 16-bit stack base (TDB+78h): out of range, rebase
        mov     dword ptr [0x50020], 0          # #NP / #PF counts
        mov     dword ptr [0x50024], 0
        mov     dword ptr [0x50028], 0          # timer interrupts
        mov     dword ptr [0x50030], 0          # wrong frames
        mov     al, 0x11                        # PIC: IRQ0 -> vector 20h, only IRQ0; PIT channel 0: period 37
        out     0x20, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0xFF
        out     0xA1, al
        mov     al, 0x34
        out     0x43, al
        mov     al, 37
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     dword ptr [0x50010], 0x30020    # GDI32's [BFF313F6]: the thunk stub
        mov     dword ptr [0x50014], OFFSET gdi_ccdc + 0x870000   # the thunk table's entry 6Ah: GDI 16:16
        mov     dword ptr [0x50008], 0                            # checksum
        mov     edi, 0x20000                    # page directory 20000h, tables 21000h (0-4 MB identity, user)
        mov     ecx, 3072                       # and 22000h (4 MB: 400000h -> the LDT page 60000h, supervisor)
        xor     eax, eax
        rep     stosd
        mov     edi, 0x60000
        mov     ecx, 1024
        rep     stosd
        mov     dword ptr [0x20000], 0x21007
        mov     edi, 0x21000
        mov     eax, 7
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        loop    3b
        mov     dword ptr [0x60008], 0x7000FFFF  # LDT 0Fh: data16 ring 3, base 57000h, B = 0
        mov     dword ptr [0x6000C], 0x0000F205
        mov     dword ptr [0x60080], 0x0000FFFF   # LDT 10h (87h): GDI's code16 ring 3, base F0000h
        mov     dword ptr [0x60084], 0x0000FA0F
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
int42:  and     dword ptr [0x21000 + 0xF3 * 4], ~1   # (ring 0) unmap GDI's code page F3000h
        invlpg  [0xF3000]
        iretd
np:     or      byte ptr [0x60085], 0x80        # (ring 0) #NP: mark GDI's code selector present again
        add     dword ptr [0x50020], 1
        add     esp, 4
        iretd
pf:     or      dword ptr [0x21000 + 0xF3 * 4], 1   # (ring 0) #PF: map GDI's code page again
        add     dword ptr [0x50024], 1
        add     esp, 4
        iretd
irq0:   push    eax                             # (ring 0) the timer
        inc     dword ptr ss:[0x50028]          # (SS: DS may be null - an IRQ right after the IRETD to ring 3)
        mov     al, 0x20
        out     0x20, al
        pop     eax
        iretd
spur:   iretd                                   # (ring 0) a spurious IRQ 7 (a short PIT period): no EOI
fin:    cli                                     # INT 41h from ring 3 lands here
        mov     al, 0xB0
        cmp     dword ptr [0x50028], 0
        jne     7f
        mov     al, 0xBD
7:      cmp     dword ptr [0x50030], 0
        je      8f
        mov     al, 0xBF
8:      out     0x80, al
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
        mov     esi, OFFSET B + stub_t          # the unpatched thunk stub (GDI32 BFF4B01C..): put it back
        mov     edi, 0x3001C
        push    ecx
        mov     ecx, 0x3C
        rep     movsb
        pop     ecx
        mov     eax, ecx                        # move the frame: ESP -= (ECX & 7) * 4 + ((ECX & 8) ? 2 : 0)
        and     eax, 7
        shl     eax, 2
        mov     edx, ecx
        and     edx, 8
        shr     edx, 2
        add     eax, edx
        sub     esp, eax
        push    eax
        mov     [0x51080], ecx                  # the round, for the rebase
        test    cl, 0x11                        # most rounds: force QT_Thunk's rebase path (the base out of range)
        jz      4f
        mov     dword ptr [0x51078], 0x10000
4:      mov     eax, ecx                        # round & 3: 1 - GDI's CS not present, 2 - its page unmapped, 3 - both
        test    al, 1
        jz      5f
        and     byte ptr [0x60085], 0x7F
5:      test    al, 2
        jz      6f
        int     0x42
6:
        push    0                               # CreateCompatibleDC(NULL)
        call    caller
        pop     eax
        add     esp, eax
        pop     ecx
        add     [0x50008], eax
        loop    1b
        mov     eax, [0x50008]
        int     0x41

caller: mov     cl, 0x6A                        # GDI32 BFF32134
        push    ebp
        mov     ebp, esp
        push    ecx
        sub     esp, 0x3C
        .byte   0x66, 0xFF, 0x75, 0x08          # push word [ebp+8]
        call    dword ptr [0x50010]             # (-> the stub at 30020h)
        movzx   eax, ax
        leave
        ret     4

patch:  cld                                     # KERNEL32 BFF72843 (ordinal 90): patch the stub at EAX, jump to it
        push    esi
        push    edi
        push    ecx
        push    eax
        lea     edi, [eax + 2]
        mov     esi, OFFSET B + patch_t + 2
        mov     ecx, 0x1E
        rep     movsb
        pop     eax
        mov     ecx, [edx + eax]
        mov     [eax + 8], ecx
        lea     esi, [B + patch_t]
        mov     cx, [esi]
        mov     [eax], cx
        pop     ecx
        pop     edi
        pop     esi
        jmp     eax
patch_t:xor     ecx, ecx                        # (BFF7286F) the patched stub
        mov     cl, [ebp - 4]
        .byte   0x8B, 0x14, 0x8D                # mov edx, [ecx*4 + table]  (the table: patched in)
        .long   0
        mov     eax, OFFSET B + qt_thunk
        jmp     eax
        .fill   0x1E - 17, 1, 0xCC
stub_t: .long   0x50014 - 0x6A * 4              # (3001C) the table pointer
        .byte   0xEB, 0x1E                      # (30020) jmp 30040h
        .fill   0x1E, 1, 0xCC
        call    2f                              # (30040)
2:      pop     eax
        sub     eax, 0x25
        mov     edx, -4
        push    OFFSET B + patch
        ret

qt_thunk:                                       # KERNEL32 BFF728DE..BFF7293A
        pop     dword ptr [ebp - 0x24]
        push    dword ptr [0x50000]
        push    edx
        mov     [ebp - 4], ebx
        mov     [ebp - 8], esi
        mov     [ebp - 0xC], edi
        mov     edi, 0x51000                    # (FS:[18]: the thread's TDB)
        mov     ebx, [edi + 0x78]
        lea     eax, [esp + ebx - 0x5000]
        cmp     eax, 0x9000
        jae     qt_reb
qt_go:  lea     esi, [esp + ebx]
        mov     dx, [edi + 0x7C]
        neg     ebx
        mov     word ptr [ebx + 0xA], 0x10
        mov     [ebp - 0x20], ebx
        mov     edi, ss
        mov     ss, edx
        mov     esp, esi
        sub     ebp, ebx
        mov     esi, fs
        .byte   0x66, 0xCB                      # retf (16-bit)
qt_reb: mov     esi, esp                        # BFF7293C: a new alias selector for this stack
        lea     edx, [edi - 0x10]
        push    esi
        push    edx
        call    rebase
        or      eax, eax
        jne     3f
3:      xchg    edx, eax
        mov     ebx, [edx + 4]
        movzx   eax, word ptr [edx]
        neg     ebx
        mov     [edi + 0x78], ebx
        mov     [edi + 0x7C], eax
        jmp     qt_go

rebase: push    ebp                             # BFF7250F / BFF71EC8 / BFF7249A, cut down: [ebp+0xC] = ESP
        mov     ebp, esp
        push    esi
        push    edi
        push    ebx
        mov     ebx, [ebp + 0xC]
        and     ebx, 0xFFFFF000
        sub     ebx, 0x8000
        mov     ecx, [0x51080]                  # the round: base += ((round >> 4) & 3) * 1000h, slot 1 + (round & 7)
        mov     eax, ecx
        shr     eax, 4
        and     eax, 3
        shl     eax, 12
        add     ebx, eax
        and     ecx, 7
        lea     edx, [ecx * 8 + 0x60008]        # the LDT slot (the LDT is writable from ring 3, as Win95's)
        mov     eax, ebx
        mov     ecx, 0x00F3FFFF
        ror     eax, 16
        xchg    cx, ax
        mov     [edx], eax
        ror     cx, 8
        ror     ecx, 8
        mov     [edx + 4], ecx
        mov     eax, edx
        sub     eax, 0x60000
        shl     eax, 16
        shr     eax, 16
        or      eax, 7                          # the selector (TI = 1, RPL 3)
        mov     edx, 0x52000                    # the record: { selector, base }
        mov     [edx], ax
        mov     word ptr [edx + 2], 0
        mov     [edx + 4], ebx
        mov     eax, edx
        pop     ebx
        pop     edi
        pop     esi
        leave
        ret     8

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
        .org    0x3000                          # GDI's code: its own page (F3000h)
gdi_ccdc:                                       # GDI.EXE 0001:54E6 CreateCompatibleDC
        push    bp
        mov     bp, sp
        cmp     word ptr [bp + 2], OFFSET stub16      # (the self-check) the frame: the stub's 16:16
        jne     gdi_bad
        cmp     word ptr [bp + 4], 0x3B
        jne     gdi_bad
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
gdi_bad:mov     ebx, 0x50030
        inc     dword ptr [ebx]
        mov     [ebx + 4], bp
        mov     eax, [bp + 2]
        mov     [ebx + 8], eax
        int     0x41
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
idt:    .org    idt + 0x0B * 8
        .word   np, 0x08, 0x8E00, 0x000F
        .org    idt + 0x0E * 8
        .word   pf, 0x08, 0x8E00, 0x000F
        .org    idt + 0x20 * 8
        .word   irq0, 0x08, 0x8E00, 0x000F
        .org    idt + 0x27 * 8
        .word   spur, 0x08, 0x8E00, 0x000F
        .org    idt + 0x41 * 8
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
