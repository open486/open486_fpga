# x87 test ROM for the whole CPU (64 KB at 0xF0000): the same operations as
# sim/fpu_cpu/expect.c, results in RAM at 0:2000, compared with the host's results
# (the expect table at the end, printed by expect.c). Covers loads and stores of every
# size through the CPU's pipeline (odd and dword-crossing addresses, CS override, 16- and
# 32-bit addressing), FNSTSW AX, FNSAVE / FRSTOR, the transcendental microcode, #MF
# (CR0.NE = 1, vector 16) and #NM (TS: an ESC instruction, and FWAIT with MP).
# Prints PASS, or the first differing offset and both buffers (got/expected pairs).
        .intel_syntax noprefix
        .code16
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .set R, 0x2000
        .set IRQ_LOOPS, 3000
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        mov     word ptr [7 * 4], offset nm_handler
        mov     word ptr [7 * 4 + 2], 0xF000
        mov     word ptr [16 * 4], offset mf_handler
        mov     word ptr [16 * 4 + 2], 0xF000
        mov     di, R
        mov     cx, 0x60
        mov     al, 0xCC
        rep     stosb
        mov     eax, cr0
        and     eax, ~0x0C              # EM = 0, TS = 0
        or      eax, 0x22               # MP = 1, NE = 1
        mov     cr0, eax
        lea     si, msg_start
        call    puts_cs

        fninit
        fld1
        fldpi
        faddp   st(1), st
        fstp    qword ptr [R + 0x00]
        fld     qword ptr cs:two
        fsqrt
        fstp    tbyte ptr [R + 0x0B]
        fild    dword ptr cs:seven
        fimul   word ptr cs:six
        fistp   dword ptr [R + 0x18]
        fld1
        fldz
        fcomp   st(1)
        fnstsw  ax
        mov     [R + 0x1C], ax
        fstp    st(0)
        mov     bx, R
        mov     si, 0x1E
        fnstcw  [bx + si]
        fld     qword ptr cs:one
        fsin
        fstp    qword ptr [R + 0x20]
        fld     dword ptr cs:f15
        fld     dword ptr cs:f325
        fmulp   st(1), st
        mov     edi, R + 0x28
        fstp    dword ptr [edi]
        fild    qword ptr cs:big
        fistp   qword ptr [R + 0x30]
        fild    dword ptr cs:bcdsrc
        fbstp   tbyte ptr [R + 0x38]
        fld1
        fldpi
        fnsave  [0x3000]
        fld1
        fld1
        frstor  [0x3000]
        fmulp   st(1), st
        fstp    qword ptr [R + 0x48]
        # #MF
        mov     word ptr [R + 0x50], 0
        fldcw   cs:cw_zm
        fld1
        fldz
        fdivp   st(1), st               # 1/0, ZE unmasked: pending
        fwait                           # -> #MF (handler: count, FNSTSW, FNCLEX)
        fninit
        # #NM
        mov     word ptr [R + 0x54], 0
        mov     eax, cr0
        or      eax, 8                  # TS
        mov     cr0, eax
        fld1                            # -> #NM (handler: count, CLTS), then runs
        mov     eax, cr0
        or      eax, 8
        mov     cr0, eax
        fwait                           # MP && TS -> #NM
        fstp    qword ptr [R + 0x58]

        # FPU work started next to an older slow instruction while timer interrupts arrive:
        # each FADD must happen exactly once. IRQ 0 at a high rate, a loop of IN 21h (slow,
        # in the write stage) + FADD ST, ST(1).
        mov     word ptr [8 * 4], offset irq0_handler
        mov     word ptr [8 * 4 + 2], 0xF000
        mov     al, 0x11                # PIC: ICW1..4, vectors 8.., only IRQ 0
        out     0x20, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0x34                # PIT counter 0, mode 2, count 20
        out     0x43, al
        mov     al, 20
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     word ptr [0x2104], 0
        fninit
        fld1
        fldz
        mov     cx, IRQ_LOOPS
        sti
4:      in      al, 0x21
        fadd    st, st(1)
        loop    4b
        cli
        fistp   dword ptr [0x2100]
        fninit
        lea     si, msg_irq
        call    puts_cs
        mov     ax, [0x2104]
        call    hex8
        call    nl
        cmp     dword ptr [0x2100], IRQ_LOOPS
        je      5f
        lea     si, msg_irq_bad
        call    puts_cs
        mov     ax, [0x2100]
        xchg    al, ah
        call    hex8
        xchg    al, ah
        call    hex8
        call    nl
        lea     si, msg_fail
        call    puts_cs
        mov     al, 1
        jmp     sim_exit
5:      cmp     word ptr [0x2104], 0
        jne     6f
        lea     si, msg_irq_none        # the test needs interrupts to mean anything
        call    puts_cs
        mov     al, 1
        jmp     sim_exit
6:
        # compare
        xor     bx, bx
1:      mov     al, [R + bx]
        cmp     al, cs:[expect + bx]
        jne     bad
        inc     bx
        cmp     bx, 0x60
        jb      1b
        lea     si, msg_pass
        call    puts_cs
        xor     al, al
        jmp     sim_exit
bad:    lea     si, msg_bad
        call    puts_cs
        mov     al, bl
        call    hex8
        call    nl
        xor     bx, bx
2:      mov     al, [R + bx]
        call    hex8
        mov     al, '/'
        call    putc
        mov     al, cs:[expect + bx]
        call    hex8
        mov     al, ' '
        call    putc
        inc     bx
        test    bl, 7
        jnz     3f
        call    nl
3:      cmp     bx, 0x60
        jb      2b
        lea     si, msg_fail
        call    puts_cs
        mov     al, 1
sim_exit:
        mov     dx, SIM_PORT
        out     dx, al
        hlt
        jmp     sim_exit

irq0_handler:
        push    ax
        inc     word ptr [0x2104]
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret

nm_handler:
        inc     word ptr [R + 0x54]
        clts
        iret

mf_handler:
        push    ax
        inc     word ptr [R + 0x50]
        fnstsw  ax
        mov     [R + 0x52], ax
        fnclex
        pop     ax
        iret

putc:   push    dx
        mov     dx, DBG_PORT
        out     dx, al
        pop     dx
        ret
nl:     push    ax
        mov     al, 10
        call    putc
        pop     ax
        ret
puts_cs:                                # CS:SI -> NUL-terminated string
        push    ax
4:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      5f
        call    putc
        jmp     4b
5:      pop     ax
        ret
hex8:   push    ax
        push    cx
        mov     ah, al
        mov     cx, 2
6:      rol     ah, 4
        mov     al, ah
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     7f
        add     al, 'A' - '9' - 1
7:      call    putc
        loop    6b
        pop     cx
        pop     ax
        ret

        .p2align 3
two:    .double 2.0
one:    .double 1.0
big:    .quad   0x0123456789ABCDEF
seven:  .long   7
bcdsrc: .long   987654321
f15:    .float  1.5
f325:   .float  3.25
six:    .word   6
cw_zm:  .word   0x037B
msg_start: .asciz "x87 CPU test\n"
msg_pass:  .asciz "PASS\n"
msg_irq:   .asciz "IRQ loop: interrupts (low byte) "
msg_irq_bad: .asciz "FADD count wrong (want IRQ_LOOPS): "
msg_irq_none: .asciz "no timer interrupts arrived\n"
msg_bad:   .asciz "mismatch at offset "
msg_fail:  .asciz "\nFAIL\n"

# printed by sim/fpu_cpu/expect.c
expect:
        .byte   0x8C, 0x16, 0x22, 0xAA, 0xFD, 0x90, 0x10, 0x40, 0xCC, 0xCC, 0xCC, 0x84, 0x64, 0xDE, 0xF9, 0x33
        .byte   0xF3, 0x04, 0xB5, 0xFF, 0x3F, 0xCC, 0xCC, 0xCC, 0x2A, 0x00, 0x00, 0x00, 0x20, 0x39, 0x7F, 0x03
        .byte   0xEE, 0x0C, 0x09, 0x8F, 0x54, 0xED, 0xEA, 0x3F, 0x00, 0x00, 0x9C, 0x40, 0xCC, 0xCC, 0xCC, 0xCC
        .byte   0xEF, 0xCD, 0xAB, 0x89, 0x67, 0x45, 0x23, 0x01, 0x21, 0x43, 0x65, 0x87, 0x09, 0x00, 0x00, 0x00
        .byte   0x00, 0x00, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0xCC, 0x18, 0x2D, 0x44, 0x54, 0xFB, 0x21, 0x09, 0x40
        .byte   0x01, 0x00, 0xA4, 0xB1, 0x02, 0x00, 0xCC, 0xCC, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF0, 0x3F

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
