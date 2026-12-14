# Directed lockstep test (#DB single-step): with TF set, #DB (vector 1) follows every instruction that started with
# TF set, as a trap (the return address is the next instruction). Checked against QEMU:
#   - POPF that sets TF: no trap after the POPF itself; after each instruction from then on
#   - a taken JMP: the trap's return address is the target
#   - MOV SS: no trap after it; after the next instruction (the shadow)
#   (REP strings are not in here: they trap after each element, returning to the REP while elements remain and to the
#   next instruction after the last, as a 486 does; QEMU returns to the REP once more after the last element and traps
#   again as it exits - its own source notes the extra single-step exception - so the traces cannot match there)
#   - INT n: the handler runs with TF clear; IRET restores TF
#   - POPF that clears TF: a trap after the POPF (TF was set at its start), none after
#   - IRET that sets TF: no trap after the IRET; after the next instruction
#   - DR6.BS (bit 14) set
# The #DB handler logs each return IP at 0:0600 (pointer at 0:05FE) and counts traps in BX.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c26_tf.S real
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
        xor     bx, bx                  # #DB count
        mov     word ptr [0x5FE], 0x600 # log pointer
        mov     word ptr [1 * 4], OFFSET db
        mov     word ptr [1 * 4 + 2], 0xF000
        mov     word ptr [0x60 * 4], OFFSET v60
        mov     word ptr [0x60 * 4 + 2], 0xF000
        mov     si, 0x700               # REP MOVSB source: 3 bytes
        mov     word ptr [si], 0x2211
        mov     byte ptr [si + 2], 0x33
        cld
        # ---- POPF sets TF
        pushf
        pop     ax
        or      ax, 0x100
        push    ax
        popf                            # TF on: no trap after this one
        nop                             # trap
        inc     cx                      # trap
        jmp     short 1f                # trap, returning to 1:
        nop
1:      mov     dx, ss                  # trap
        mov     ss, dx                  # shadow: no trap after this
        nop                             # trap (after the shadowed instruction)
        mov     si, 0x700
        mov     di, 0x710
        movsb                           # trap (one element, no REP)
        int     0x60                    # handler runs with TF clear
        nop                             # trap
        # ---- POPF clears TF
        pushf
        pop     ax
        and     ax, 0xFEFF
        push    ax
        popf                            # TF was set at its start: trap
        nop                             # no trap
        # ---- IRET sets TF
        pushf
        pop     ax
        or      ax, 0x100
        push    ax
        push    cs
        push    OFFSET 2f
        iret                            # no trap after the IRET
2:      inc     dx                      # trap
        pushf                           # trap
        pop     ax                      # trap
        and     ax, 0xFEFF
        push    ax
        popf                            # trap (TF set at its start), then off
        # ---- results: count, log sum, DR6
        mov     si, word ptr [0x5FE]
        mov     cx, 0
        mov     di, 0x600
3:      cmp     di, si
        jae     4f
        add     cx, [di]
        add     di, 2
        jmp     3b
4:      mov     eax, dr6
        mov     dx, word ptr [0x710]
        mov     ax, bx
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

db:     push    bp                      # #DB: log the return IP
        mov     bp, sp
        push    ax
        push    si
        mov     si, word ptr [0x5FE]
        mov     ax, [bp + 2]
        mov     [si], ax
        add     si, 2
        mov     word ptr [0x5FE], si
        pop     si
        pop     ax
        pop     bp
        inc     bx
        iret
v60:    inc     word ptr [0x5FC]        # INT 60h: TF is clear in here (no traps)
        iret

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
