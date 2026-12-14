# KBD64.COM (built from kbdtime.S with POLL64): as KBDTIME, but the busy loop also reads the keyboard
# controller's status port 64h each time - if reading it stalls while a key byte arrives, the loop count drops.
# KBDTIME.COM: how much CPU time keyboard interrupts take. Every half second (9 BIOS ticks) prints
#   the busy-loop count per tick (minimum and average) and the number of keyboard interrupts (IRQ 1 / INT 09h)
# After each line: the bytes port 60h held at each keyboard interrupt (scan codes, hex).
# A tick with no interrupts gives the baseline loop count; the drop while you tap keys is the time the keyboard
# path took. One tap should give 2 interrupts (press + release; 4 for E0-prefixed keys) and a tiny drop.
# Run in plain DOS (not a Windows DOS box). Esc quits.
        .intel_syntax noprefix
        .code16
        .text
        .globl  _start
_start: mov     dx, offset msg_hdr
        mov     ah, 9
        int     0x21
        mov     ax, 0x3509              # hook INT 09h: count, then the BIOS handler
        int     0x21
        mov     [old9], bx
        mov     [old9 + 2], es
        mov     dx, offset int9
        mov     ax, 0x2509
        int     0x21
        push    0x40
        pop     es                      # ES = BIOS data (ticks at 6Ch)

round:  xor     ebx, ebx                # sum
        mov     dword ptr [mn], 0xFFFFFFFF
        mov     ax, [cnt9]
        mov     [c0], ax
        mov     di, 9
        mov     ax, es:[0x6C]           # sync to a tick edge
1:      cmp     ax, es:[0x6C]
        je      1b
tick:   xor     ecx, ecx
        mov     ax, es:[0x6C]
2:      inc     ecx
        .ifdef POLL64
        push    ax
        in      al, 0x64
        pop     ax
        .endif
        cmp     ax, es:[0x6C]
        je      2b
        add     ebx, ecx
        cmp     ecx, [mn]
        jae     3f
        mov     [mn], ecx
3:      dec     di
        jnz     tick
        mov     ax, [cnt9]
        sub     ax, [c0]
        mov     [n9], ax
        # print "min ... avg ... IRQ1 ..."
        mov     dx, offset msg_min
        mov     ah, 9
        int     0x21
        mov     eax, [mn]
        call    dec32
        mov     dx, offset msg_avg
        mov     ah, 9
        int     0x21
        mov     eax, ebx
        xor     edx, edx
        mov     ecx, 9
        div     ecx
        call    dec32
        mov     dx, offset msg_irq
        mov     ah, 9
        int     0x21
        movzx   eax, word ptr [n9]
        call    dec32
        # the bytes logged since the last line (hex)
5:      mov     bx, [lr]
        cmp     bx, [lw]
        je      6f
        and     bx, 63
        mov     al, [lbuf + bx]
        inc     word ptr [lr]
        call    hex8
        jmp     5b
6:      mov     dx, offset msg_nl
        mov     ah, 9
        int     0x21
        # empty the key buffer; Esc quits
        cmp     byte ptr [escp], 0      # Esc (seen by our keyboard handler) quits
        je      round
        push    ds
        lds     dx, dword ptr [old9]
        mov     ax, 0x2509
        int     0x21
        pop     ds
        mov     ax, 0x4C00
        int     0x21

int9:   inc     word ptr cs:[cnt9]      # our own handler (not the BIOS's): every byte, logged once
        push    ax
        push    bx
        in      al, 0x60                # (this 8042 hands out its next byte on each read)
        mov     bx, cs:[lw]
        and     bx, 63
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

# dec32: EAX in decimal, right-aligned in 10 columns
dec32:  push    ebx
        push    cx
        push    edx
        mov     ebx, 10
        xor     cx, cx
1:      xor     edx, edx
        div     ebx
        push    dx
        inc     cx
        test    eax, eax
        jnz     1b
        mov     dx, 10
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
        pop     edx
        pop     cx
        pop     ebx
        ret

msg_hdr:
        .ifdef POLL64
        .ascii "KBD64 (polls port 64h):"
        .endif
        .ascii "KBDTIME: loops per BIOS tick (min / avg over 9 ticks) and keyboard interrupts. Esc quits.\r\n$"
msg_min: .ascii "min$"
msg_avg: .ascii "  avg$"
msg_irq: .ascii "  IRQ1$"
msg_nl:  .ascii "\r\n$"
        .balign 4
old9:   .long   0
mn:     .long   0
cnt9:   .word   0
escp:   .byte   0
lw:     .word   0
lr:     .word   0
lbuf:   .space  64
c0:     .word   0
n9:     .word   0
