# STI shadow test ROM (64 KB at 0xF0000): IRQ 0 from the PIT, taken only in the one-instruction window
# STI opens - as Windows' VMM waits: STI; JMP; CLI (the JMP redirected by the decoder on core 2) and
# STI; NOP; CLI. PASS once 8 interrupts came in each way; a core that never lets one in runs into the
# testbench's cycle limit (FAIL). Run: make -C sim/pc_soc verilator ROM=sti_test
        .intel_syntax noprefix
        .code16
        .set COUNT, 0x500
        .text
_start: cli
        xor     ax, ax
        mov     ds, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     word ptr ds:[8 * 4], OFFSET irq0        # IVT 08h: IRQ 0
        mov     word ptr ds:[8 * 4 + 2], 0xF000
        mov     al, 0x11                # PIC 1: ICW1 (edge, cascade, ICW4)
        out     0x20, al
        mov     al, 0x08                # ICW2: vectors 08h-0Fh
        out     0x21, al
        mov     al, 0x04                # ICW3: slave on IRQ 2
        out     0x21, al
        mov     al, 0x01                # ICW4: 8086 mode
        out     0x21, al
        mov     al, 0xFE                # only IRQ 0
        out     0x21, al
        mov     al, 0x34                # PIT counter 0: mode 2, LSB then MSB
        out     0x43, al
        mov     al, 0x00                # count 0100h: an interrupt every ~0.2 ms
        out     0x40, al
        mov     al, 0x01
        out     0x40, al
        mov     word ptr ds:[COUNT], 0
1:      sti                             # the window: after the JMP, before the CLI
        jmp     short 2f
2:      cli
        cmp     word ptr ds:[COUNT], 8
        jb      1b
        mov     word ptr ds:[COUNT], 0
3:      sti
        nop
        cli
        cmp     word ptr ds:[COUNT], 8
        jb      3b
        mov     si, OFFSET pass
4:      mov     al, cs:[si]
        test    al, al
        jz      5f
        mov     dx, 0x8888
        out     dx, al
        inc     si
        jmp     4b
5:      mov     dx, 0x888C
        xor     al, al
        out     dx, al
6:      hlt
        jmp     6b

irq0:   inc     word ptr ds:[COUNT]
        push    ax
        mov     al, 0x20                # EOI
        out     0x20, al
        pop     ax
        iret
pass:   .asciz  "PASS\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
