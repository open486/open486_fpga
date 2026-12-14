# PITPIC.COM: checks the timer (8254 PIT channel 0) and the interrupt controller (8259 PIC) the way timing code
# (benchmarks, games) uses them with interrupts off, while keyboard interrupts arrive - tap keys while it runs.
# PIT channel 0 is set to mode 2 (rate generator, count 65536 = the BIOS's 18.2 Hz), as the Zen timer and
# benchmarks do. One "window" = interrupts off for one whole PIT period: read the count (latch + 2 reads) and the
# PIC's IRR in a loop until the count wraps, then interrupts on again. Every reading is checked:
#   back    count went UP without a wrap (bad read: a real 8254 never does that)
#   jump    count dropped by more than 600 (0.5 ms) between two reads with interrupts off: the CPU stalled
#   stuck   the same count 200 reads in a row (the timer stopped)
#   early   IRR bit 0 (timer request) set while the count is still above 100 (it comes at the wrap)
#   late    IRR bit 0 still clear 50 reads after the wrap
#   isr     ISR not zero at a window's start (an interrupt left "in service")
#   nowrap  no wrap within 400000 reads
# Every second: windows, keyboard interrupts, the counts above, and the largest drop between reads.
# Under each line: the bytes port 60h held at each keyboard interrupt that second (scan codes, hex, first 24).
# Then up to 6 bad readings of that second: "bad PPPP>NNNN@RRRR II" = previous count > this count, at read
# number RRRR of the window, IRR II at that read.
# Run in plain DOS. Esc quits (PIT back to mode 3).
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: mov     dx, offset msg_hdr
        mov     ah, 9
        int     0x21
        mov     ax, 0x3509
        int     0x21
        mov     [old9], bx
        mov     [old9 + 2], es
        mov     dx, offset int9
        mov     ax, 0x2509
        int     0x21
        cli
        mov     al, 0x34                # channel 0, lo/hi, mode 2, binary
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        sti

second: mov     word ptr [nwin], 0
        mov     ax, [cnt9]
        mov     [key0], ax
win:    sti
        mov     cx, 2000                # let pending interrupts run
1:      loop    1b
        cli
        mov     al, 0x0B                # ISR
        out     0x20, al
        in      al, 0x20
        test    al, al
        jz      1f
        inc     word ptr [e_isr]
1:      mov     al, 0x0A                # IRR from now on
        out     0x20, al
        call    rdpit
        mov     [prev], ax
        in      al, 0x20
        mov     bl, al                  # IRR bit 0 at the start
        and     bl, 1
        xor     bh, bh                  # BH: wrap seen
        xor     esi, esi                # reads
        xor     di, di                  # reads since the wrap / same-count run
        xor     bp, bp
rd:     call    rdpit
        mov     dx, ax
        in      al, 0x20
        mov     cl, al
        inc     esi
        cmp     dx, [prev]
        jbe     2f
        # count went up: a wrap if the previous one was small (< 2000) and the new one large (> 63000)
        cmp     word ptr [prev], 2000
        jae     5f
        cmp     dx, 63000
        jbe     5f
        test    bh, bh
        jnz     5f
        mov     bh, 1
        xor     di, di
        jmp     3f
5:      inc     word ptr [e_back]
        push    bx                      # (BX holds the window's flags)
        mov     bx, [nbad]              # record it: previous count, this count, read number, IRR
        cmp     bx, 6
        jae     4f
        shl     bx, 3
        mov     ax, [prev]
        mov     [badl + bx], ax
        mov     [badl + bx + 2], dx
        mov     word ptr [badl + bx + 4], si    # (low word of the read number in this window)
        mov     al, cl
        mov     [badl + bx + 6], al
        inc     word ptr [nbad]
4:      pop     bx
        jmp     3f
2:      mov     ax, [prev]
        sub     ax, dx                  # drop
        cmp     ax, [maxd]
        jbe     4f
        mov     [maxd], ax
4:      cmp     ax, 600
        jbe     4f
        inc     word ptr [e_jump]
4:      test    ax, ax
        jnz     4f
        inc     bp
        cmp     bp, 200
        jne     3f
        inc     word ptr [e_stuck]
        jmp     3f
4:      xor     bp, bp
3:      mov     [prev], dx
        # IRR bit 0 against the wrap
        test    bh, bh
        jnz     6f
        test    bl, bl                  # (set already at the start: a wrap just before - not counted)
        jnz     7f
        test    cl, 1
        jz      7f
        cmp     dx, 100                 # (the output pulses at count 1: a request just before the wrap is fine)
        jbe     7f
        inc     word ptr [e_early]
        mov     bl, 1
        jmp     7f
6:      inc     di
        test    cl, 1
        jnz     wend                    # wrap and request seen: window done
        cmp     di, 50
        jb      7f
        inc     word ptr [e_late]
        jmp     wend
7:      cmp     esi, 400000
        jb      rd
        inc     word ptr [e_nowrap]
wend:   sti
        inc     word ptr [nwin]
        cmp     word ptr [nwin], 18
        jb      win
        # report
        mov     ax, [cnt9]
        sub     ax, [key0]
        mov     [nk], ax
        mov     si, offset rtab
r1:     mov     dx, [si]
        test    dx, dx
        jz      r2
        mov     ah, 9
        int     0x21
        mov     bx, [si + 2]
        mov     ax, [bx]
        call    dec16
        add     si, 4
        jmp     r1
r2:     mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        mov     cx, 0                   # the bytes logged this second (hex), up to 24
5:      mov     bx, [lr]
        cmp     bx, [lw]
        je      6f
        and     bx, 127
        mov     al, [lbuf + bx]
        inc     word ptr [lr]
        inc     cx
        cmp     cx, 24
        ja      5b
        call    hex8
        jmp     5b
6:      jcxz    7f
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
7:      xor     di, di                  # bad reads this second: "prev>now @read irr"
8:      cmp     di, [nbad]
        jae     9f
        mov     bx, di
        shl     bx, 3
        mov     dx, offset m_bad
        mov     ah, 9
        int     0x21
        mov     ax, [badl + bx]
        call    hex16
        mov     dl, '>'
        mov     ah, 2
        int     0x21
        mov     ax, [badl + bx + 2]
        call    hex16
        mov     dl, '@'
        mov     ah, 2
        int     0x21
        mov     ax, [badl + bx + 4]
        call    hex16
        mov     al, [badl + bx + 6]
        call    hex8
        inc     di
        jmp     8b
9:      cmp     word ptr [nbad], 0
        je      10f
        mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
10:     mov     word ptr [nbad], 0
        mov     word ptr [maxd], 0
        cmp     byte ptr [escp], 0      # Esc (seen by our keyboard handler) quits
        je      second
        cli
        mov     al, 0x36                # PIT back to the BIOS's mode 3
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        sti
        push    ds
        lds     dx, dword ptr [old9]
        mov     ax, 0x2509
        int     0x21
        pop     ds
        mov     ax, 0x4C00
        int     0x21

# rdpit: AX = PIT channel 0 count (latched)
rdpit:  xor     al, al
        out     0x43, al
        in      al, 0x40
        mov     ah, al
        in      al, 0x40
        xchg    al, ah
        ret

int9:   inc     word ptr cs:[cnt9]      # our own handler (not the BIOS's): every byte, logged once
        push    ax
        push    bx
        in      al, 0x60                # (this 8042 hands out its next byte on each read)
        mov     bx, cs:[lw]
        and     bx, 127
        mov     cs:[lbuf + bx], al
        inc     word ptr cs:[lw]
        cmp     al, 0x01                # Esc pressed
        jne     1f
        mov     byte ptr cs:[escp], 1
1:      mov     al, 0x20
        out     0x20, al
        pop     bx
        pop     ax
        iret

# hex16: AX as XXXX
hex16:  push    ax
        mov     al, ah
        call    hx2
        pop     ax
hx2:    push    ax
        shr     al, 4
        call    nib
        pop     ax
        and     al, 15
        jmp     nib

# hex8: " XX"
hex8:   push    ax
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        pop     ax
        push    ax
        shr     al, 4
        call    nib
        pop     ax
        and     al, 15
nib:    add     al, '0'
        cmp     al, '9'
        jbe     1f
        add     al, 7
1:      mov     dl, al
        mov     ah, 2
        int     0x21
        ret

# dec16: AX in decimal, 6 columns
dec16:  push    bx
        push    cx
        push    dx
        mov     bx, 10
        xor     cx, cx
1:      xor     dx, dx
        div     bx
        push    dx
        inc     cx
        test    ax, ax
        jnz     1b
        mov     dx, 6
        sub     dx, cx
2:      jle     3f
        push    dx
        mov     dl, ' '
        mov     ah, 2
        int     0x21
        pop     dx
        dec     dx
        jmp     2b
3:      pop     dx
        add     dl, '0'
        mov     ah, 2
        int     0x21
        loop    3b
        pop     dx
        pop     cx
        pop     bx
        ret

rtab:    .word   m_win, nwin, m_key, nk, m_back, e_back, m_jump, e_jump, m_stuck, e_stuck
        .word   m_early, e_early, m_late, e_late, m_isr, e_isr, m_nowrap, e_nowrap, m_maxd, maxd, 0
msg_hdr: .ascii "PITPIC: timer + interrupt controller with interrupts off; tap keys. Esc quits.\r\n"
         .ascii "error counts are totals since start; maxd = largest count drop between reads.\r\n$"
m_win:   .ascii "win$"
m_key:   .ascii " key$"
m_back:  .ascii " back$"
m_jump:  .ascii " jump$"
m_stuck: .ascii " stuck$"
m_early: .ascii " early$"
m_late:  .ascii " late$"
m_isr:   .ascii " isr$"
m_nowrap: .ascii " nowrap$"
m_maxd:  .ascii " maxd$"
m_bad:   .ascii " bad $"
msg_nl:  .ascii "\r\n$"
        .balign 4
old9:   .long   0
cnt9:   .word   0
escp:   .byte   0
lw:     .word   0
lr:     .word   0
lbuf:   .space  128
key0:     .word   0
nk:     .word   0
nwin:   .word   0
prev:   .word   0
maxd:   .word   0
e_back: .word   0
e_jump: .word   0
e_stuck: .word  0
e_early: .word  0
e_late: .word   0
e_isr:  .word   0
e_nowrap: .word 0
nbad:   .word   0
badl:   .space  48
