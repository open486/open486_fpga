# Directed lockstep test (task 25): the real-mode IVT limit. A 386+ checks vector * 4 + 3 against the IDTR limit
# in real mode too: past it, the INT (or exception / IRQ) is a #GP (no error code in real mode), returning to the
# INT itself. Limit 3Fh: vectors 0-15 deliver, INT 10h is a #GP; limit 3Eh: INT 0Fh's entry is cut off - #GP.
# (LIDT limit 0 + INT is the Windows 95 restart: #GP -> #DF -> shutdown - sim/triple_test/triple.S.)
# Run: tools/lockstep/run.sh tools/lockstep/directed/c25_rmidt.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        xor     bx, bx                  # #GP count
        xor     si, si                  # INT 0Fh count
        mov     word ptr [13 * 4], OFFSET gp
        mov     word ptr [13 * 4 + 2], 0xF000
        mov     word ptr [15 * 4], OFFSET v15
        mov     word ptr [15 * 4 + 2], 0xF000
        mov     word ptr [16 * 4], OFFSET v16
        mov     word ptr [16 * 4 + 2], 0xF000
        push    cs
        pop     ds
        lidt    [idt3f]
        int     0x0F                    # in the limit: v15
        int     0x10                    # 10h * 4 + 3 = 43h > 3Fh: #GP
        int     0x0F
        lidt    [idt3e]
        int     0x0F                    # 3Fh > 3Eh: #GP
        lidt    [idt3ff]
        int     0x10                    # in the limit again: v16
        mov     ax, bx
        mov     cx, si
        xor     dx, dx
        mov     ds, dx
        mov     dx, [0x500]             # v16 marker
        mov     es, ax
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

gp:     push    bp                      # #GP: skip the 2-byte INT that faulted
        mov     bp, sp
        add     word ptr [bp + 2], 2
        pop     bp
        inc     bx
        iret
v15:    inc     si
        iret
v16:    push    ds
        push    ax
        xor     ax, ax
        mov     ds, ax
        mov     word ptr [0x500], 0x1616
        pop     ax
        pop     ds
        iret

idt3f:  .word   0x3F
        .long   0
idt3e:  .word   0x3E
        .long   0
idt3ff: .word   0x3FF
        .long   0
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
