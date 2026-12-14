# Core 3 (quake): FWAIT with CR0.NE = 0 while an unmasked x87 error is pending. CWSDPMI runs DJGPP programs with
# NE = 0: the error goes out as IRQ 13 (FERR#), the PC's IGNNE# (OUT F0h) lets waiting instructions go on, and core 2 /
# QEMU never stop on it. Core 3 held FWAIT until the error was gone (c3_fpu `go` needed ES = 0) - and since an
# interrupt is only taken where an instruction commits, nothing (not even the IRQ 13 handler that would clear it) ever
# ran again: Quake's floor() (fnstcw / FWAIT / ...) froze the board with IF = 1 and IRQ 0 pending.
# Here (interrupts off): NE = 0, an unmasked precision error (1 / 3) sets ES, then FWAIT (alone, after FNSTCW as floor() does,
# twice in a row, after more x87 work), FNSTSW AX / FNCLEX, and the same with NE = 1 masked as a control.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebp, 0x6000
        mov     eax, cr0
        and     eax, ~0x2E                      # NE, TS, EM, MP clear (CWSDPMI: CR0 80000011h)
        mov     cr0, eax
        xor     edi, edi
        mov     ecx, 4
round:  fninit
        mov     word ptr [ebp], 0x035F          # PM unmasked (a result-side error: the result is stored, as QEMU)
        fldcw   [ebp]
        fld1
        fld     dword ptr [three + 0xF0000]
        fdivp   st(1), st                       # 1 / 3: PE, ES (unmasked) - pending
        fwait                                   # (core 3 before the fix: holds here for ever)
        fnstsw  [ebp + 12]
        and     word ptr [ebp + 12], 0xFDFF     # (C1 after an inexact result: QEMU does not set it)
        movzx   eax, word ptr [ebp + 12]
        add     edi, eax
        fnstcw  [ebp + 4]                       # floor()'s idiom
        fwait
        mov     ax, [ebp + 4]
        and     ax, 0xF3FF
        or      ax, 0x0400
        mov     [ebp + 6], ax
        fldcw   [ebp + 6]
        fld     dword ptr [val + 0xF0000]
        frndint
        fldcw   [ebp + 4]
        fistp   dword ptr [ebp + 8]
        add     edi, [ebp + 8]
        fwait
        fwait
        fnstsw  [ebp + 12]
        and     word ptr [ebp + 12], 0xFDFF     # (C1 after an inexact result: QEMU does not set it)
        movzx   eax, word ptr [ebp + 12]
        add     edi, eax
        fnclex
        fwait
        fnstsw  [ebp + 12]
        and     word ptr [ebp + 12], 0xFDFF     # (C1 after an inexact result: QEMU does not set it)
        movzx   eax, word ptr [ebp + 12]
        add     edi, eax
        fstp    st(0)
        dec     ecx
        jnz     round
        # control: NE = 1, everything masked
        mov     eax, cr0
        or      eax, 0x20
        mov     cr0, eax
        fninit
        fld1
        fldz
        fdivp   st(1), st
        fwait
        fnstsw  [ebp + 12]
        and     word ptr [ebp + 12], 0xFDFF     # (C1 after an inexact result: QEMU does not set it)
        movzx   eax, word ptr [ebp + 12]
        add     edi, eax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 2
val:    .float  -2.75
three:  .float  3.0
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
