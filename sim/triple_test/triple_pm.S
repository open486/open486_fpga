# Protected-mode triple-fault test (core 2, TF_LOG): an empty IDT in protected mode, then UD2.
# #UD -> #GP (IDT limit) -> #GP inside #GP's delivery = #DF -> #GP inside #DF's delivery = shutdown.
# The board resets; a TF_LOG build first prints the fault log on the UART ("TF" + 22 dwords).
# Run (sim/pc_soc): DEFINES="OWN_CORE OWN_CORE2 TF_LOG" make image ROM=cpu_smoke ROM_SRC=$PWD/../triple_test/triple_pm.S
#                   then build/obj_dir/Vtb_pc_soc +expect_reset +linger=200000
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .text
_start: cli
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
2:      lgdt    cs:gdtr
        lidt    cs:idt0                 # limit 0: every interrupt faults
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     eax, 0x12345678
        ud2
        hlt
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF      # 0x08 code 32, base 0, 4 GB
        .quad   0x00CF93000000FFFF      # 0x10 data
gdtr:   .word   23
        .long   B + gdt
idt0:   .word   0
        .long   0
msg:    .asciz  "triple fault test (protected mode): lidt limit 0, ud2\n"
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
