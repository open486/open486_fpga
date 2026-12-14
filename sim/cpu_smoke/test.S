# CPU smoke test ROM: 64 KB image loaded at physical 0xF0000 (sim/pc_soc ROM=cpu_smoke).
#
# Debug console: byte writes to I/O 0x8888 (pc_soc sends them to the UART).
# Sim control:   byte write to I/O 0x888C ends the simulation, AL = exit code.
#
# Exercises: real-mode setup, 32-bit ALU ops (add/mul/div), RAM write/readback,
# rep movsb, then a switch to 32-bit protected mode with a flat GDT.

        .intel_syntax noprefix
        .set ROM_BASE, 0xF0000
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C

        .text
        .code16
        .globl _start
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, cs
        mov     ds, ax

        lea     si, msg_hello
        call    puts16

# ---- 32-bit arithmetic: sum 1..100 = 5050 = 0x13BA
        xor     eax, eax
        mov     ecx, 100
1:      add     eax, ecx
        loop    1b
        cmp     eax, 5050
        jne     fail
        lea     si, msg_sum
        call    puts16
        call    hex32_16
        call    nl16

# ---- mul/div: 0x12345678 * 0x10 = 0x123456780 ; /0x10 back
        mov     eax, 0x12345678
        mov     ebx, 0x10
        mul     ebx                     # edx:eax = 0x1:0x23456780
        cmp     edx, 1
        jne     fail
        cmp     eax, 0x23456780
        jne     fail
        div     ebx
        cmp     eax, 0x12345678
        jne     fail
        lea     si, msg_muldiv
        call    puts16

# ---- RAM: write a pattern at 0000:1000, copy to 0000:2000 with rep movsb, verify
        xor     ax, ax
        mov     es, ax
        mov     di, 0x1000
        mov     cx, 256
        xor     al, al
2:      stosb
        inc     al
        loop    2b

        push    ds
        xor     ax, ax
        mov     ds, ax
        mov     si, 0x1000
        mov     di, 0x2000
        mov     cx, 256
        rep movsb
        mov     si, 0x2000
        mov     cx, 256
        xor     bl, bl
3:      lodsb
        cmp     al, bl
        jne     fail_popds
        inc     bl
        loop    3b
        pop     ds
        lea     si, msg_ram
        call    puts16

# ---- protected mode
        lea     si, msg_pm_enter
        call    puts16
        lgdt    cs:gdt_ptr
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        # ljmp 0x08:(ROM_BASE + pm32) with a 32-bit offset
        .byte   0x66, 0xEA
        .long   ROM_BASE + pm32
        .word   0x08

fail_popds:
        pop     ds
fail:
        lea     si, msg_fail
        call    puts16
        mov     al, 1
        jmp     sim_exit16

# ---- 16-bit helpers ---------------------------------------------------------
puts16:                                 # DS:SI -> NUL-terminated string
        push    ax
        push    dx
        mov     dx, DBG_PORT
4:      lodsb
        test    al, al
        jz      5f
        out     dx, al
        jmp     4b
5:      pop     dx
        pop     ax
        ret

nl16:
        push    ax
        push    dx
        mov     dx, DBG_PORT
        mov     al, 10
        out     dx, al
        pop     dx
        pop     ax
        ret

hex32_16:                               # print EAX as 8 hex digits
        push    eax
        push    ecx
        push    edx
        push    ebx
        mov     ebx, eax
        mov     cx, 8
        mov     dx, DBG_PORT
6:      rol     ebx, 4
        mov     al, bl
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     7f
        add     al, 'A' - '9' - 1
7:      out     dx, al
        loop    6b
        pop     ebx
        pop     edx
        pop     ecx
        pop     eax
        ret

sim_exit16:
        mov     dx, SIM_PORT
        out     dx, al
8:      hlt
        jmp     8b

# ---- 32-bit protected-mode code ---------------------------------------------
        .code32
pm32:
        mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x80000

        mov     esi, offset ROM_BASE + msg_pm_ok
        call    puts32

        # flat 32-bit addressing above 1 MB: write and read back at 0x00200000
        mov     edi, 0x00200000
        mov     dword ptr [edi], 0xCAFEF00D
        mov     eax, dword ptr [edi]
        cmp     eax, 0xCAFEF00D
        jne     pm_fail
        mov     esi, offset ROM_BASE + msg_hi_ram
        call    puts32

        mov     esi, offset ROM_BASE + msg_pass
        call    puts32
        xor     al, al
        jmp     sim_exit32
pm_fail:
        mov     esi, offset ROM_BASE + msg_fail
        call    puts32
        mov     al, 2
sim_exit32:
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b

puts32:                                 # ESI -> NUL-terminated string (flat)
        push    eax
        push    edx
        mov     dx, DBG_PORT
10:     lodsb
        test    al, al
        jz      11f
        out     dx, al
        jmp     10b
11:     pop     edx
        pop     eax
        ret

# ---- data -------------------------------------------------------------------
        .p2align 3
gdt:
        .quad   0                       # null
        .quad   0x00CF9A000000FFFF      # 0x08: code, base 0, 4 GB, 32-bit
        .quad   0x00CF92000000FFFF      # 0x10: data, base 0, 4 GB
gdt_end:
gdt_ptr:
        .word   gdt_end - gdt - 1
        .long   ROM_BASE + gdt

msg_hello:    .asciz "\nCPU smoke test: real mode up\n"
msg_sum:      .asciz "sum(1..100) = 0x"
msg_muldiv:   .asciz "32-bit mul/div ok\n"
msg_ram:      .asciz "RAM + rep movsb ok\n"
msg_pm_enter: .asciz "entering protected mode...\n"
msg_pm_ok:    .asciz "32-bit protected mode ok\n"
msg_hi_ram:   .asciz "RAM above 1MB ok\n"
msg_pass:     .asciz "PASS\n"
msg_fail:     .asciz "FAIL\n"

# ---- reset vector: physical 0xFFFF0 = F000:FFF0 ------------------------------
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
