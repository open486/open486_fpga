# Core 3 (win16ret): Windows 95 GDI's parameter-error path, byte for byte (board: #GP at GDI 0001:5501 / 0005:2790,
# `retf 2` / `retf 4` stubs popping a bad CS, EAX = 0, ES = 0, DX = 0, BX = the stub's offset).
# GDI.EXE 0001:54E6 CreateCompatibleDC and 0005:2770 CreateFontIndirect / 2793 push the offset of a `retf n` stub at
# [bp-2]; a bad handle sends the check helper (5E79 / 60CD: POP DX, PUSH CS, PUSH DX, JMP FAR) to KRNL386.EXE 0001:9D1B
# (ordinal 327, HandleParamError). It far-calls the log routine (0003:30F5: segment pushes, PUSHAD, PUSH m32 from the
# frame, far call to 0001:9A9F, POPAD, segment pops, LEAVE, RETF 10), then unwinds: POP BX / POP AX (the far return),
# SUB BP, 2 / MOV SP, BP / POP BX (the stub) / POP BP / AND BP, FFFEh / PUSH AX / PUSH BX / XOR EAX, EAX / CWD /
# XOR CX, CX / MOV ES, AX / RETF - to the stub, whose RETF n returns to the application with AX = 0.
# Ring 3, 16-bit code and a 16-bit stack (B = 0, base not page aligned, SS != DS), SP near 84xx / 89xx moved every
# round, BP odd (INC BP) in the 2793 shape; every third handle valid; one error code in four has bit 15 set (KERNEL
# logs it and returns to the GDI function). The PIT's IRQ 0 interrupts it on the RTL (QEMU: none; handler skipped).
#   tools/core3/lsrun.sh pm32 tools/lockstep/directed/c3x_perr.S
# lockstep-skip: fe000 ff000
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set SBASE, 0x5A3F6                     # the 16-bit stack's base (not page aligned)
        .set DBASE, 0x40000                     # GDI's / the application's DGROUP
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        lidtd   cs:[idtr]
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
        mov     edi, DBASE                      # DGROUP zeroed (KERNEL's flags read 0: no debug output)
        xor     eax, eax
        mov     ecx, 0x4000
        rep     stosd
        call    irqon
        xor     eax, eax
        xor     ebx, ebx
        xor     ecx, ecx
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        xor     ebp, ebp
        push    0x43                            # to ring 3: SS 43 (16-bit), SP F000, IF
        push    0xF000
        push    0x0202
        push    0x33
        push    OFFSET app
        iretd
fin:    mov     al, 0xEE                        # INT 41h from ring 3 lands here
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .code16
        # ---- the application (selector 33): far calls with bad / good handles, SP moved every round ----
app:    mov     ax, 0x4B                        # DS = the application's DGROUP (SS != DS)
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     cx, 600
        xor     si, si
        xor     di, di
1:      push    cx
        mov     word ptr ds:[0x10], cx          # (the round)
        mov     bx, cx                          # SP: 89B6 - 2 * (round & 15), or 84xx every fourth round
        and     bx, 15
        add     bx, bx
        mov     ax, 0x89B6
        test    cl, 4
        jz      2f
        mov     ax, 0x847A
2:      sub     ax, bx
        mov     bx, sp
        mov     sp, ax
        push    bx                              # the old SP
        mov     ax, cx                          # the handle: bad (bit 0 / 1 set) two times in three
        shl     ax, 5
        add     ax, cx
        push    ax
        .byte   0x9A                            # call far GDI 0001:54E6
        .word   gdi_ccdc, 0x3B
        add     si, ax
        adc     di, dx
        mov     cx, word ptr ds:[0x10]          # (CX: 0 after an error, the stub after a good call)
        mov     ax, cx
        shl     ax, 3
        add     ax, cx
        push    ds                              # an LPLOGFONT (far pointer)
        push    ax
        .byte   0x9A                            # call far GDI 0005:2770
        .word   gdi_cfi, 0x53
        add     si, ax
        adc     di, dx
        mov     cx, word ptr ds:[0x10]          # (CX: 0 after an error, the stub after a good call)
        mov     ax, cx
        shl     ax, 4
        add     ax, cx
        push    ax                              # three words for 2793
        push    cx
        push    ax
        .byte   0x9A                            # call far GDI 0005:2793
        .word   gdi_gcw, 0x53
        add     si, ax
        adc     di, bx
        pop     sp                              # (the old SP)
        pop     cx
        mov     ax, es                          # (ES = 0 after an error: the application's again)
        mov     ax, 0x4B
        mov     es, ax
        dec     cx
        jnz     1b
        mov     ax, si
        int     0x41

        # ---- GDI segment 1 (selector 3B) ----
        .org    0x2000
g1:     .fill   0x10, 1, 0x90
gdi_ccdc:                                       # 0001:54E6 CreateCompatibleDC
        push    bp
        mov     bp, sp
        .byte   0x68                            # push OFFSET stub (5501)
        .word   g1_r2b
        mov     bx, word ptr [bp+6]
        call    g1_chk
        push    word ptr [bp+6]
        push    cs
        call    g1_e8c
        pop     cx
        call    g1_own
        pop     bp
g1_r2a: retf    2                               # 54FE
g1_r2b: retf    2                               # 5501 (the stub)
g1_chk: or      bx, bx                          # 5E69 (the handle check; here: bits 1:0 clear = a DC)
        je      1f
        test    bl, 3
        jnz     2f
1:      ret
2:      mov     ax, cx                          # 5E79
        mov     bx, 0x6062
        test    cl, 0x18                        # (one in four: an error code with bit 15 set - KERNEL returns)
        jnz     g1_perr
        mov     bh, 0x80
g1_perr:pop     dx                              # 60CD
        push    cs
        push    dx
        .byte   0xEA                            # jmp far KERNEL 327
        .word   k_hpe, 0x63
g1_e8c: push    bp                              # (0E8C: a far routine, RETF 2)
        mov     bp, sp
        push    ds
        mov     ax, word ptr [bp+6]
        pop     ds
        pop     bp
        retf    2
g1_own: or      ax, ax                          # (6175)
        je      1f
        push    ax
        push    dx
        push    word ptr [bp+4]
        .byte   0x9A
        .word   k_own, 0x63
        mov     cx, ax
        pop     dx
        pop     ax
1:      ret

        # ---- GDI segment 5 (selector 53) ----
        .org    0x3000
g5:     .fill   0x10, 1, 0x90
gdi_cfi:                                        # 0005:2770 CreateFontIndirect
        push    bp
        mov     bp, sp
        .byte   0x68                            # push OFFSET stub (2790)
        .word   g5_r4
        mov     ax, word ptr [bp+6]
        mov     cx, word ptr [bp+8]
        push    cx
        push    ax
        mov     bx, 0x13
        call    g5_chkp
        push    cs
        call    g5_30f0
        pop     cx
        call    g5_2bd5
        pop     bp
        retf    4
g5_r4:  retf    4                               # 2790 (the stub)
gdi_gcw:                                        # 2793 GetCharWidth
        mov     ax, 0x4B
        inc     bp
        push    bp
        mov     bp, sp
        push    ds
        pop     ds
        .byte   0x68                            # push OFFSET stub (27CF)
        .word   g5_r6
        mov     bx, word ptr [bp+10]
        call    g5_chkh
        mov     ax, word ptr [bp+8]
        pop     cx
        pop     bp
        dec     bp
        retf    6
g5_r6:  retf    6                               # 27CF (the stub)
g5_chkp:mov     es, cx                          # 2B75: the pointer check (here: offset bits 1:0 clear = good)
        test    al, 3
        jnz     2f
        mov     bl, byte ptr es:[bx]
        ret
2:      mov     ax, cx
        mov     bx, 0x6062
        test    cl, 0x18
        jnz     g5_perr
        mov     bh, 0x80
g5_perr:pop     dx                              # (60CD's copy in segment 5)
        push    cs
        push    dx
        .byte   0xEA
        .word   k_hpe, 0x63
g5_chkh:test    bl, 3
        jnz     2b
        ret
g5_30f0:push    bp                              # (30F0: a far helper taking the pointer, RETF 4)
        mov     bp, sp
        les     bx, dword ptr [bp+6]
        mov     ax, word ptr es:[bx]
        pop     bp
        retf    4
g5_2bd5:or      ax, ax
        ret

        # ---- KERNEL segment 1 (selector 63) ----
        .org    0x4000
k1:     .fill   0x10, 1, 0x90
k_hpe:  push    bp                              # KRNL386.EXE 0001:9D1B HandleParamError
        mov     bp, sp
        push    bx
        push    bx
        push    word ptr [bp+4]
        push    word ptr [bp+2]
        push    cx
        push    ax
        .byte   0x9A                            # call far 0003:30F5
        .word   k_log, 0x6B
        pop     bx
        pop     bp
        test    bh, 0x80
        jnz     1f
        pop     bx
        pop     ax
        sub     bp, 2
        mov     sp, bp
        pop     bx
        pop     bp
        and     bp, 0xFFFE
        push    ax
        push    bx
        xor     eax, eax
        cwd
        xor     cx, cx
        mov     es, ax
1:      retf
k_log2: mov     bx, sp                          # 0001:9A9F
        add     bx, 4
        push    ss
        pop     es
        mov     ax, 0x67
        call    k_log3
        retf    10
k_log3: push    ds                              # 0001:9AFD (debug output off)
        mov     ds, word ptr cs:[k_dg]
        test    byte ptr ds:[0x1443], 8
        je      1f
        pop     ds
        int     0x41
        push    ds
        mov     ds, word ptr cs:[k_dg]
1:      push    ax
        call    k_log4
        or      ax, ax
        pop     ax
        je      2f
        test    byte ptr ds:[0x1443], 0x80
2:      pop     ds
        ret
k_log4: push    es                              # 0001:9ABA
        mov     es, word ptr cs:[k_dg]
        mov     ax, word ptr es:[0x122C]
        or      ax, ax
        je      1f
        cmp     ax, word ptr es:[0x13E2]
        je      1f
        mov     es, ax
        test    byte ptr es:[0x16], 0x10
        je      1f
        xor     ax, ax
1:      pop     es
        ret
k_own:  push    bp                              # (a KERNEL routine, RETF 2)
        mov     bp, sp
        mov     ax, word ptr [bp+6]
        xor     ax, 0x1111
        pop     bp
        retf    2
k_dg:   .word   0x4B

        # ---- KERNEL segment 3 (selector 6B) ----
        .org    0x5000
k3:     .fill   0x10, 1, 0x90
k_log:  push    bp                              # KRNL386.EXE 0003:30F5
        mov     bp, sp
        push    ds
        push    es
        push    fs
        push    gs
        pushad
        push    dword ptr [bp+6]
        push    dword ptr [bp+10]
        push    word ptr [bp+14]
        .byte   0x9A                            # call far 0001:9A9F
        .word   k_log2, 0x63
        popad
        pop     gs
        pop     fs
        pop     es
        pop     ds
        leave
        retf    10

        .org    0x8000                          # the TSS (ESP0, SS0)
tss:    .long   0, 0x7000, 0x10
        .fill   23, 4, 0
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 ring 0
        .quad   0x00CF92000000FFFF              # 10 data32 ring 0
        .quad   0
        .quad   0
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x0000FA0F0000FFFF              # 30 (33) code16 ring 3, base F0000 (the application)
        .quad   0x0000FA0F0000FFFF              # 38 (3B) code16 ring 3: GDI segment 1
        .word   0xFFFF, SBASE & 0xFFFF          # 40 (43) data16 ring 3: the stack, B = 0
        .byte   SBASE >> 16, 0xF2, 0x00, 0x00
        .word   0xFFFF, DBASE & 0xFFFF          # 48 (4B) data16 ring 3: DGROUP
        .byte   DBASE >> 16, 0xF2, 0x00, 0x00
        .quad   0x0000FA0F0000FFFF              # 50 (53) code16 ring 3: GDI segment 5
        .quad   0
        .quad   0x0000FA0F0000FFFF              # 60 (63) code16 ring 3: KERNEL segment 1
        .quad   0x0000FA0F0000FFFF              # 68 (6B) code16 ring 3: KERNEL segment 3
gdt_end:
        .org    0x8400                          # the IDT
idt:    .rept   0x20
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   irq0, 0x08, 0x8E00, 0x000F      # 20: IRQ 0
        .rept   0x20
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   fin, 0x08, 0xEE00, 0x000F       # 41 (DPL 3)
idt_end:
        .org    0x8800
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   idt_end - idt - 1
        .long   B + idt
        .code32
        .org    0xE000                          # IRQ 0 (skipped in the comparison)
irq0:   push    eax
        mov     al, 0x20
        out     0x20, al
        pop     eax
        iretd
irqon:  pushfd                                  # the 8259s and the PIT (mode 2, count 47) - RTL only (QEMU: CD / NW)
        push    eax
        mov     eax, cr0
        test    eax, 0x60000000
        jnz     1f
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x28
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFF
        out     0xA1, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0x34
        out     0x43, al
        mov     al, 47
        out     0x40, al
        xor     al, al
        out     0x40, al
1:      pop     eax
        popfd
        ret

        .org    0xE200
unexp:  mov     al, 0xBD
        out     0x80, al
        hlt
        jmp     unexp

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
