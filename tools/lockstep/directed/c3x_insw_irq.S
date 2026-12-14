# Self-checking simulation test (not lockstep: the IDE disk and timer interrupts). The board's DISKTST 4 (C3h8:
# #GP with EIP after `rep insw`): 32-bit ring 0 PM, flat, paging off, IOPL 0, the PIC at its BIOS bases (IRQ 0 =
# vector 8), IRQ 0 from the PIT in mode 2 at 7-32 kHz (the handler reads 3F6h now and then and reloads the count),
# READ SECTORS polled (nIEN), one REP INSW of 256 words per sector into an odd address that crosses 4K pages. The
# IDT has the board test's entries (0-8, 10-14, 16, 17) and, as the new DISKTST, vector 0Fh (the PIC's spurious
# IR7: the PIT's mode-2 low tick drops IRQ 0's request while the CPU, which takes interrupts only at the end of the
# whole REP INSW, has not taken it yet). That handler counts and IRETs without an EOI (the spurious convention) and
# checks the master's ISR is 0: core 3 before branch picack delivered the vector of the cycle before its take (0Fh,
# the request down) while the PIC acknowledged the take cycle's (IR0, the request up again): IR0 in service for
# good, the timer dead (the board's C3h8 snapshot). Any other vector is a #GP(vector * 8 + 2).
# POST: B0 = pass (and the data matched the interrupts-off reference); BD = data mismatch; B4 = the spurious
# handler saw master ISR != 0 (then the ISR byte); B5 = the timer stopped (no IRQ 0 in a round); E0+vector = an
# exception, followed by its error code (low byte, high byte) and EIP (4 bytes, low first). At the end: the IRQ count
# (2 bytes), the spurious count (2 bytes), REF's first dword. [0x600] = IRQs, [0x604] = reads, [0x60C] = spurious.
# Run: the pc_soc model (DEFINES CORE3 ...), a boot config with a hard disk (mkbootcfg.py --hd 64,16,63) and
# +sd_file=<image of >= 2 MB>: SD=1 tools/core3/selfchk_run.sh tools/lockstep/directed/c3x_insw_irq.S WORKDIR
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set IDT, 0x1000
        .set NIRQ, 0x600
        .set NRD, 0x604
        .set NBAD, 0x608
        .set NSPUR, 0x60C
        .set LBA0, 2048
        .set NSEC, 16
        .set NBYTE, NSEC * 512
        .set REF, 0x100000
        .set WORK, 0x140FF0                     # (+1: odd; 16 bytes below a page: every sector crosses a 4K page)
        .set ROUNDS, 20
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     al, 0x11                        # the PICs at the BIOS bases: master 08h, slave 70h
        out     0x20, al
        out     0xA0, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x70
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFE                        # IRQ 0 only
        out     0x21, al
        mov     al, 0xFF
        out     0xA1, al
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32 flat
        .quad   0x00CF92000000FFFF              # 10 data32 flat
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
idtr:   .word   0x20 * 8 - 1
        .long   IDT
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        push    2
        popfd
        mov     edi, IDT                        # the IDT: zero, then the board test's entries
        xor     eax, eax
        mov     ecx, 0x40
        rep     stosd
        mov     esi, OFFSET B + ex_tab
1:      movzx   ebx, word ptr [esi]
        cmp     bx, 0xFFFF
        je      2f
        mov     eax, [esi + 4]
        mov     word ptr [IDT + ebx * 8], ax
        mov     word ptr [IDT + ebx * 8 + 2], 0x08
        mov     word ptr [IDT + ebx * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [IDT + ebx * 8 + 6], ax
        add     esi, 8
        jmp     1b
2:      lidt    [B + idtr]
        mov     dword ptr [NIRQ], 0
        mov     dword ptr [NRD], 0
        mov     dword ptr [NBAD], 0
        mov     dword ptr [NSPUR], 0
        mov     dx, 0x3F6                       # the drive's interrupt off: we poll
        mov     al, 0x02
        out     dx, al
        mov     al, 0x34                        # PIT 0: mode 2, count 37 (32 kHz)
        out     0x43, al
        mov     al, 37
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     edi, REF                        # the reference, interrupts off
        call    rd_all
        sti
        mov     ebp, ROUNDS
3:      mov     esi, [NIRQ]
        mov     edi, WORK + 1
        call    rd_all
        cmp     esi, [NIRQ]                     # (the timer must still tick)
        jne     7f
        mov     al, 0xB5
        out     0x80, al
        jmp     fin
7:
        mov     esi, REF
        mov     edi, WORK + 1
        mov     ecx, NBYTE
        repe    cmpsb
        je      4f
        inc     dword ptr [NBAD]
4:      dec     ebp
        jnz     3b
        cli
        mov     eax, [NIRQ]                     # (POST: the IRQ count, 2 bytes; REF's first dword)
        out     0x80, al
        mov     al, ah
        out     0x80, al
        mov     eax, [NSPUR]
        out     0x80, al
        mov     al, ah
        out     0x80, al
        mov     eax, [REF]
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        cmp     dword ptr [NBAD], 0
        jne     5f
        mov     al, 0xB0
        jmp     6f
5:      mov     al, 0xBD
6:      out     0x80, al
fin:    xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# NSEC sectors from LBA0 to EDI: READ SECTORS, polled, one REP INSW per sector
rd_all: inc     dword ptr [NRD]
        mov     dx, 0x1F7
        call    wait_nbsy
        mov     dx, 0x1F2
        mov     al, NSEC
        out     dx, al
        inc     dx
        mov     eax, LBA0
        out     dx, al
        inc     dx
        mov     al, ah
        out     dx, al
        inc     dx
        shr     eax, 16
        out     dx, al
        inc     dx
        mov     al, 0xE0
        out     dx, al
        inc     dx
        mov     al, 0x20
        out     dx, al
        mov     ebx, NSEC
1:      mov     dx, 0x1F7
        call    wait_drq
        mov     dx, 0x1F0
        mov     ecx, 256
        rep     insw
        dec     ebx
        jnz     1b
        ret
wait_nbsy:
        mov     ecx, 0x1000000
1:      in      al, dx
        test    al, 0x80
        jz      2f
        loop    1b
2:      ret
wait_drq:
        mov     ecx, 0x1000000
1:      in      al, dx
        and     al, 0x89
        cmp     al, 0x08
        je      2f
        test    al, 0x01
        jnz     2f
        loop    1b
2:      ret

irq0:   push    eax                             # (the board test's handler)
        push    edx
        push    ds
        mov     ax, 0x10
        mov     ds, ax
        inc     dword ptr [NIRQ]
        test    byte ptr [NIRQ], 3
        jnz     2f
        mov     dx, 0x3F6
        in      al, dx
2:      test    byte ptr [NIRQ], 0x3F
        jnz     1f
        mov     eax, [NIRQ]
        imul    eax, eax, 73
        shr     eax, 6
        and     eax, 0x7F
        add     eax, 37
        out     0x40, al
        mov     al, ah
        out     0x40, al
1:      mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     edx
        pop     eax
        iretd

.macro  EXN v, e
ex\v:   .if \e == 0
        push    0
        .endif
        mov     al, 0xE0 + \v
        jmp     exc
.endm
        EXN 0,0
        EXN 1,0
        EXN 3,0
        EXN 4,0
        EXN 5,0
        EXN 6,0
        EXN 7,0
        EXN 10,1
        EXN 11,1
        EXN 12,1
        EXN 13,1
        EXN 14,1
        EXN 16,0
        EXN 17,1
spur:   push    eax                             # spurious IR7: no EOI; nothing may be in service
        mov     al, 0x0B                        # OCW3: read ISR
        out     0x20, al
        in      al, 0x20
        test    al, al
        jnz     1f
        inc     dword ptr [NSPUR]
        pop     eax
        iretd
1:      mov     ah, al
        mov     al, 0xB4
        out     0x80, al
        mov     al, ah
        out     0x80, al
        jmp     fin
exc:    out     0x80, al                        # E0 + vector, the error code (2 bytes), EIP (4 bytes)
        mov     eax, [esp]
        out     0x80, al
        mov     al, ah
        out     0x80, al
        mov     eax, [esp + 4]
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        shr     eax, 8
        out     0x80, al
        jmp     fin
        .p2align 2
ex_tab: .long   0, B + ex0
        .long   1, B + ex1
        .long   3, B + ex3
        .long   4, B + ex4
        .long   5, B + ex5
        .long   6, B + ex6
        .long   7, B + ex7
        .long   8, B + irq0
        .long   15, B + spur
        .long   10, B + ex10
        .long   11, B + ex11
        .long   12, B + ex12
        .long   13, B + ex13
        .long   14, B + ex14
        .long   16, B + ex16
        .long   17, B + ex17
        .long   0xFFFF, 0
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
