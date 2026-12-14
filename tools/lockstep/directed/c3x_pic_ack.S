# Self-checking simulation test (not lockstep: timer / RTC interrupts): the CPU / PIC acknowledge handshake. The
# vector the CPU delivers must be the one the PIC sets in service. The RTC's periodic interrupt (IRQ 8: the slave,
# master IR2) is pending with IF = 0; the PIT's counter 0 in mode 0 is armed to raise IRQ 0 (higher priority) a few
# ticks later; after a delay that moves by one loop step per attempt the CPU sets IF and takes IRQ 8. Over the
# attempts IRQ 0's edge lands on every cycle around the take, among them the cycle before it. Each handler reads the
# master's ISR (OCW3): IRQ 8's must be IR2 (04h), IRQ 0's IR0 (01h). Core 3 before the fix delivered the vector of
# the cycle before its take while the PIC acknowledged the take cycle's: IRQ 8 delivered, IR0 set in service.
# Phase 2 (the board's C3h8 hang under DISKTST): IRQ 0 alone, pending with IF = 0; a PIT control word drops its
# line (the edge IRR clears, the PIC presents the spurious IR7 vector 0Fh, INTR stays up) and a count of 2 raises it
# again a few ticks later; the swept delay puts the take on every cycle around the re-rise. The spurious handler
# (no EOI, as the convention says) must see master ISR = 0: before the fix the CPU delivered 0Fh (the cycle before
# the take: line down) while the PIC set IR0 in service (the take cycle: line up again) - IR0 blocked for good.
# POST: B0 = pass; B1 = IRQ 8's handler with master ISR != 04h; B2 = IRQ 0's handler with master ISR != 01h;
#   B3 = IRQ 0 never came (timeout); B6 = the spurious IR7 handler with master ISR != 0; BD = an unexpected vector.
#   Then (on a failure) the ISR byte and the attempt (2; phase 2's from 8000h). On a pass, before B0: the
#   spurious IR7 count (2).
# [0x600] attempts done, [0x602] spurious IR7 count.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/c3x_pic_ack.S WORKDIR (the pc_soc model, DEFINES CORE3 ...)
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set NATT, 1500
        .set NATT2, 600
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     di, 0                           # the IVT: every vector -> unexp
        mov     cx, 256
1:      mov     word ptr [di], OFFSET unexp
        mov     word ptr [di + 2], 0xF000
        add     di, 4
        loop    1b
        mov     word ptr [0x08 * 4], OFFSET h_irq0
        mov     word ptr [0x70 * 4], OFFSET h_irq8
        mov     word ptr [0x0F * 4], OFFSET h_spur
        mov     word ptr [0x77 * 4], OFFSET h_sspur
        mov     word ptr [0x600], 0
        mov     word ptr [0x602], 0
        mov     al, 0x11                        # PICs: master 08h, slave 70h, edge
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
        mov     al, 0xFA                        # master: IR0, IR2
        out     0x21, al
        mov     al, 0xFE                        # slave: IR0 (IRQ 8)
        out     0xA1, al
        mov     al, 0x30                        # PIT 0: mode 0, stopped until armed (output low)
        out     0x43, al
        mov     al, 0xFF
        out     0x40, al
        out     0x40, al
        mov     al, 0x0A                        # RTC: periodic 8192 Hz, PIE
        out     0x70, al
        mov     al, 0x23
        out     0x71, al
        mov     al, 0x0B
        out     0x70, al
        in      al, 0x71
        or      al, 0x40
        mov     ah, al
        mov     al, 0x0B
        out     0x70, al
        mov     al, ah
        out     0x71, al
        mov     al, 0x0C
        out     0x70, al
        in      al, 0x71
        xor     bp, bp                          # the attempt
att:    cli
        mov     byte ptr [0x604], 0             # IRQ 0 seen
        mov     al, 0x0A                        # OCW3: read IRR
        out     0xA0, al
1:      in      al, 0xA0                        # wait for IRQ 8 pending (IF = 0)
        test    al, 1
        jz      1b
        mov     al, 0x30                        # arm IRQ 0: mode 0, count 2 (an edge 2 ticks from now)
        out     0x43, al
        mov     al, 2
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     cx, bp                          # a delay that moves by one step per attempt (0-150)
        and     cx, 0xFF
        cmp     cx, 150
        jb      2f
        sub     cx, 106
2:      inc     cx
3:      dec     cx
        jnz     3b
        sti                                     # IRQ 8 is taken here (or IRQ 0, if its edge is in already)
        nop
        nop
        nop
        nop
        mov     cx, 0                           # IRQ 0 too, then the next attempt
4:      cmp     byte ptr [0x604], 0
        jne     5f
        dec     cx
        jnz     4b
        mov     al, 0xB3
        jmp     fail
5:      cli
        inc     bp
        mov     [0x600], bp
        cmp     bp, NATT
        jb      att
ph2:    mov     al, 0xFF                        # phase 2: IRQ 0 only
        out     0xA1, al
        mov     al, 0xFE
        out     0x21, al
        mov     bp, 0x8000
at2:    cli
        mov     byte ptr [0x604], 0
        mov     al, 0x30                        # IRQ 0 up: mode 0, count 1
        out     0x43, al
        mov     al, 1
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     al, 0x0A                        # OCW3: read IRR
        out     0x20, al
1:      in      al, 0x20
        test    al, 1
        jz      1b
        mov     al, 0x30                        # down (IRR clears, vector 0Fh), up again 2 ticks later
        out     0x43, al
        mov     al, 2
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     cx, bp
        and     cx, 0xFF
        cmp     cx, 150
        jb      2f
        sub     cx, 106
2:      inc     cx
3:      dec     cx
        jnz     3b
        sti
        nop
        nop
        nop
        nop
        mov     cx, 0
4:      cmp     byte ptr [0x604], 0
        jne     5f
        dec     cx
        jnz     4b
        mov     al, 0xB3
        jmp     fail
5:      cli
        inc     bp
        cmp     bp, 0x8000 + NATT2
        jb      at2
        mov     ax, [0x602]
        out     0x80, al
        mov     al, ah
        out     0x80, al
        mov     al, 0xB0
        out     0x80, al
fin:    xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
fail:   out     0x80, al                        # the code, the master ISR byte (BL), the attempt
        mov     al, bl
        out     0x80, al
        mov     ax, bp
        out     0x80, al
        mov     al, ah
        out     0x80, al
        jmp     fin

h_irq8: push    ax
        mov     al, 0x0B                        # OCW3: read ISR
        out     0x20, al
        in      al, 0x20
        mov     bl, al
        cmp     al, 0x04
        je      1f
        mov     al, 0xB1
        jmp     fail
1:      mov     al, 0x0C                        # the RTC's flags (ends its request)
        out     0x70, al
        in      al, 0x71
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        pop     ax
        iret
h_irq0: push    ax
        mov     al, 0x0B
        out     0x20, al
        in      al, 0x20
        mov     bl, al
        cmp     al, 0x01
        je      1f
        mov     al, 0xB2
        jmp     fail
1:      mov     byte ptr [0x604], 1
        mov     al, 0x30                        # PIT 0 stopped (mode 0 reload: output low)
        out     0x43, al
        mov     al, 0xFF
        out     0x40, al
        out     0x40, al
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret
h_spur: push    ax                              # master spurious IR7: no EOI; nothing may be in service
        mov     al, 0x0B
        out     0x20, al
        in      al, 0x20
        mov     bl, al
        test    al, al
        jz      1f
        mov     al, 0xB6
        jmp     fail
1:      inc     word ptr [0x602]
        pop     ax
        iret
h_sspur: push   ax                              # slave spurious IR7: the master's IR2 was acknowledged
        inc     word ptr [0x602]
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret
unexp:  mov     al, 0xBD
        out     0x80, al
        jmp     fin
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
