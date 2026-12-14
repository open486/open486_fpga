# STACKTST.COM - stack / interrupt stress test for our cores (plain DOS: no EMM386 / Windows).
# 32-bit protected mode, flat 32-bit stack. A loop of PUSH / POP / CALL / RET n / PUSHAD / POPAD / ESP-relative
# loads and stores / memory operands folds everything into a checksum; run once with interrupts off (the
# reference), then with the PIT at ~10 kHz (IRQ 0 -> a handler that pushes, pops, reads its return EIP
# through ESP and IRETs) - ring 0, then the loop in ring 3 (every interrupt switches stacks through the TSS).
# Reports interrupts taken, iterations with a wrong checksum, the first wrong value.
# Build: tools/stacktst/build.sh -> build/stacktst/STACKTST.COM
        .intel_syntax noprefix
        .code16
        .text
        .set CODE32, 0x08
        .set DATA32, 0x10
        .set CODE16, 0x18
        .set DATA16, 0x20
        .set CODE3,  0x2B               # ring 3 code / data (RPL 3)
        .set DATA3,  0x33
        .set TSSSEL, 0x38
        .set ITER,   4000               # loop iterations per run
        .org    0x100
start:  cld
        smsw    ax
        test    al, 1
        jz      1f
        mov     dx, OFFSET s_v86
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C01
        int     0x21
1:      mov     dx, OFFSET s_title
        mov     ah, 9
        int     0x21
        xor     eax, eax
        mov     ax, cs
        mov     [rm_cs], ax
        shl     eax, 4
        mov     [cs_lin], eax
        mov     si, OFFSET gdt + CODE32
        call    setbase
        mov     si, OFFSET gdt + DATA32
        call    setbase
        mov     si, OFFSET gdt + CODE16
        call    setbase
        mov     si, OFFSET gdt + DATA16
        call    setbase
        mov     si, OFFSET gdt + (CODE3 & 0xF8)
        call    setbase
        mov     si, OFFSET gdt + (DATA3 & 0xF8)
        call    setbase
        mov     eax, [cs_lin]                   # TSS descriptor base = CS*16 + tss
        add     eax, OFFSET tss
        mov     [gdt + TSSSEL + 2], ax
        shr     eax, 16
        mov     [gdt + TSSSEL + 4], al
        mov     [gdt + TSSSEL + 7], ah
        mov     eax, [cs_lin]
        add     eax, OFFSET gdt
        mov     [gdtr + 2], eax
        mov     eax, [cs_lin]
        add     eax, OFFSET idt
        mov     [idtr + 2], eax
        mov     word ptr [idt + 8 * 8], OFFSET irq0     # IDT 08h: IRQ 0 (the BIOS's PIC base), interrupt gate
        mov     word ptr [idt + 8 * 8 + 2], CODE32
        mov     word ptr [idt + 8 * 8 + 4], 0x8E00
        mov     word ptr [idt + 8 * 8 + 6], 0
        mov     word ptr [idt + 0x30 * 8], OFFSET i30   # INT 30h: ring 3 -> ring 0 (gate DPL 3)
        mov     word ptr [idt + 0x30 * 8 + 2], CODE32
        mov     word ptr [idt + 0x30 * 8 + 4], 0xEE00
        mov     word ptr [idt + 0x30 * 8 + 6], 0
        # save the PIC masks and the timer; only IRQ 0 from now on
        in      al, 0x21
        mov     [pic1], al
        in      al, 0xA1
        mov     [pic2], al
        cli
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0xFF
        out     0xA1, al
        # run 0: reference (interrupts off); run 1: ring 0 + timer; run 2: ring 3 + timer
        mov     byte ptr [mode], 0
        call    pm_run
        mov     eax, [sum]
        mov     [ref], eax
        mov     al, 0x34                        # PIT 0: mode 2, ~10 kHz (count 119)
        out     0x43, al
        mov     al, 119
        out     0x40, al
        xor     al, al
        out     0x40, al
        mov     byte ptr [mode], 1
        call    pm_run
        call    result
        mov     byte ptr [mode], 2
        call    pm_run
        call    result
        # restore: PIT 0 back to 18.2 Hz (mode 3, 65536), the PIC masks
        mov     al, 0x36
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        mov     al, [pic1]
        out     0x21, al
        mov     al, [pic2]
        out     0xA1, al
        sti
        mov     dx, OFFSET s_note
        mov     ah, 9
        int     0x21
        mov     ax, 0x4C00
        int     0x21

setbase: mov    eax, [cs_lin]
        mov     [si + 2], ax
        shr     eax, 16
        mov     [si + 4], al
        mov     [si + 7], ah
        ret

# print the result of the last run
result: mov     dx, OFFSET s_r0
        cmp     byte ptr [mode], 1
        je      1f
        mov     dx, OFFSET s_r3
1:      mov     ah, 9
        int     0x21
        mov     eax, [nint]
        call    hex32
        mov     dx, OFFSET s_bad
        mov     ah, 9
        int     0x21
        mov     eax, [nbad]
        call    hex32
        mov     dx, OFFSET s_first
        mov     ah, 9
        int     0x21
        mov     eax, [first]
        call    hex32
        mov     dx, OFFSET s_ref
        mov     ah, 9
        int     0x21
        mov     eax, [ref]
        call    hex32
        mov     dx, OFFSET s_nl
        mov     ah, 9
        int     0x21
        ret
hex32:  mov     cx, 8
1:      rol     eax, 4
        push    eax
        and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     2f
        add     al, 7
2:      mov     dl, al
        mov     ah, 2
        int     0x21
        pop     eax
        loop    1b
        ret

# one run in protected mode (interrupts off on entry and exit)
pm_run: cli
        mov     [rm_ss], ss
        mov     [rm_sp], sp
        lgdt    [gdtr]
        lidt    [idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   pm32
        .word   CODE32
        .code32
pm32:   mov     ax, DATA32
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, OFFSET stk0_top            # ring 0 stack: 32-bit (DATA32 has B = 1)
        mov     dword ptr [tss + 4], OFFSET stk0_top    # TSS ESP0 / SS0 (ring 3 interrupts land here)
        mov     dword ptr [tss + 8], DATA32
        mov     byte ptr [gdt + TSSSEL + 5], 0x89       # (available again: LTR marked it busy last run)
        mov     ax, TSSSEL
        ltr     ax
        xor     eax, eax
        mov     [nint], eax
        mov     [nbad], eax
        mov     [first], eax
        cmp     byte ptr [mode], 2
        je      to_r3
        cmp     byte ptr [mode], 1
        jne     1f
        sti
1:      call    work_n
        cli
        jmp     pm_leave
to_r3:  push    DATA3                           # IRET to ring 3: SS ESP EFLAGS (IF) CS EIP
        push    OFFSET stk3_top
        push    0x0202
        push    CODE3
        push    OFFSET r3
        iretd
r3:     mov     ax, DATA3
        mov     ds, ax
        mov     es, ax
        call    work_n
        int     0x30                            # back to ring 0 (gate DPL 3)
pm_leave:
        mov     esp, OFFSET stk0_top
        .byte   0xEA
        .long   rm16
        .word   CODE16
# INT 30h (from ring 3): drop the frame, leave
i30:    cli
        jmp     pm_leave

# the reference run: once; the timed runs: 50 passes
work_n: cmp     byte ptr [mode], 0
        je      work
        mov     dword ptr [pass], 50
5:      call    work
        dec     dword ptr [pass]
        jnz     5b
        ret
# the work loop: ITER iterations, each folding a checksum; in runs 1 / 2 each iteration is compared with the
# reference run's per-iteration value (kept in ref_tab)
work:   mov     ecx, ITER
        xor     esi, esi                        # iteration index
        mov     ebp, 0x12345678
w1:     push    ecx
        push    esi
        mov     eax, esi
        imul    eax, eax, 0x9E3779B1
        push    eax
        push    ebp
        call    f1
        add     esp, 8
        pushad
        mov     ebx, eax
        xor     ebx, [esp + 8]                  # EBP's slot (not ESP's: it differs between the stacks)
        add     ebx, [esp + 28]                 # EAX's slot
        mov     [esp + 16], ebx                 # EBX's slot
        popad
        push    ebx
        push    eax
        call    f2
        pop     edx
        pop     edx
        xor     eax, ebx
        rol     eax, 5
        add     ebp, eax
        mov     [tmp], ebp
        add     ebp, [tmp]
        pop     esi
        cmp     byte ptr [mode], 0
        jne     2f
        mov     [ref_tab + esi * 4], ebp        # reference run: record
        jmp     3f
2:      cmp     [ref_tab + esi * 4], ebp
        je      3f
        inc     dword ptr [nbad]
        cmp     dword ptr [first], 0
        jne     4f
        mov     [first], ebp
4:      mov     ebp, [ref_tab + esi * 4]        # carry on from the right value
3:      inc     esi
        pop     ecx
        dec     ecx
        jnz     w1
        mov     [sum], ebp
        ret
f1:     push    ebp
        mov     ebp, esp
        push    ebx
        push    edi
        mov     eax, [ebp + 8]
        mov     ebx, [ebp + 12]
        lea     eax, [eax + ebx * 2 + 7]
        call    f3
        pop     edi
        pop     ebx
        pop     ebp
        ret
f2:     mov     eax, [esp + 4]
        add     eax, [esp + 8]
        push    eax
        push    eax
        pop     eax
        pop     eax
        ret     0
f3:     push    ecx
        mov     ecx, eax
        shl     ecx, 3
        xor     eax, ecx
        pop     ecx
        ret

# IRQ 0: push, pop, read the return EIP through ESP, count, EOI
irq0:   push    eax
        push    ebx
        push    ds
        mov     ax, DATA32
        mov     ds, ax
        mov     ebx, [esp + 12]                 # the return EIP
        mov     [last_eip], ebx
        inc     dword ptr [nint]
        push    ebx
        call    f3
        pop     ebx
        mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     ebx
        pop     eax
        iretd

        .code16
rm16:   mov     ax, DATA16
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        .byte   0xEA
        .word   rm_back
rm_cs:  .word   0
rm_back:
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     ss, [rm_ss]
        mov     sp, [rm_sp]
        lidt    [ivt_r]
        ret

s_v86:  .ascii  "STACKTST needs plain DOS (no EMM386 / Windows).\r\n$"
s_title: .ascii "STACKTST - stack / interrupt stress (32-bit PM, PIT ~10 kHz)\r\n$"
s_r0:   .ascii  "ring 0: interrupts $"
s_r3:   .ascii  "ring 3: interrupts $"
s_bad:  .ascii  "  bad iterations $"
s_first: .ascii "  first bad $"
s_ref:  .ascii  "  ref $"
s_nl:   .ascii  "\r\n$"
s_note: .ascii  "(bad iterations must be 00000000; interrupts should be thousands)\r\n$"
mode:   .byte   0
pic1:   .byte   0
pic2:   .byte   0
rm_ss:  .word   0
rm_sp:  .word   0
cs_lin: .long   0
sum:    .long   0
ref:    .long   0
nint:   .long   0
nbad:   .long   0
first:  .long   0
tmp:    .long   0
pass:   .long   0
last_eip: .long 0
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF      # 08 code32 ring 0
        .quad   0x00CF92000000FFFF      # 10 data32 ring 0 (B = 1: 32-bit stack)
        .quad   0x00009A000000FFFF      # 18 code16
        .quad   0x000092000000FFFF      # 20 data16
        .quad   0x00CFFA000000FFFF      # 28 code32 ring 3
        .quad   0x00CFF2000000FFFF      # 30 data32 ring 3
        .word   0x0067, 0               # 38 TSS (32-bit, available), base patched
        .byte   0, 0x89, 0x00, 0
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   0
ivt_r:  .word   0x03FF
        .long   0
        .p2align 3
idt:    .fill   0x31 * 8, 1, 0
idt_end:
idtr:   .word   idt_end - idt - 1
        .long   0
        .p2align 2
tss:    .fill   0x68, 1, 0
        .p2align 4
        .fill   2048, 1, 0
stk0_top:
        .fill   2048, 1, 0
stk3_top:
ref_tab: .fill  ITER * 4, 1, 0
