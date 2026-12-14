# Triple-fault test ROM (64 KB at 0xF0000): loads an empty IDT and executes INT 3, the
# way Windows 95 restarts the machine. the CPU enters its shutdown state; the board must
# then reset itself (pc_soc sys_reset_req). The testbench (+expect_reset) passes when
# the reset request appears.
        .intel_syntax noprefix
        .code16
        .text
_start:
        cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax
        mov     dx, 0x8888
        lea     si, msg
1:      lodsb
        test    al, al
        jz      2f
        out     dx, al
        jmp     1b
2:      lidt    cs:idt0                 # limit 0: every interrupt faults
        int     3
        hlt
        jmp     2b
        .p2align 2
idt0:   .word   0
        .long   0
msg:    .asciz  "triple fault test: lidt limit 0, int 3\n"
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
