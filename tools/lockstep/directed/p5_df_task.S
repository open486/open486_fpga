# Directed lockstep test (pentium_spec.md 7.2: Windows NT's #DF layout; not CPU586-only, the 486 does the same): a
# kernel stack overflow. Paging on, CPL 0, ESP at the bottom of a present page with the page below it not present:
# PUSH raises #PF, delivering it pushes onto the same stack (no privilege change) and faults again -> #DF, through an
# IDT task gate to a 32-bit TSS with its own stack. The #DF task sees: error code 0 on its new stack, the back link
# = the old TSS selector, NT set, TR = its selector, CR2 = the address the second push faulted on, and the old task's
# state saved in its TSS (EIP of the PUSH, ESP, EFLAGS, the general registers). Then an IRET from the #DF task back
# to the old task (NT) - with ESP moved back into the present page by the #DF task, so the PUSH now works.
# tools/lockstep/run.sh tools/lockstep/directed/p5_df_task.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set GDT, 0x4000                        # (in RAM: the task switches write the busy bits)
        .set IDT, 0x3000
        .set TSS1, 0x5000                       # the first task
        .set TSS2, 0x5100                       # the #DF task
        .set PD, 0x20000
        .set PT0, 0x21000
        .set STK, 0xA000                        # page 9000h is not present: the stack below A000h faults
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     ds, ax
        mov     es, ax
        mov     sp, 0x7000
        mov     si, OFFSET gdt                  # the GDT into RAM
        mov     di, GDT
        mov     cx, (gdt_end - gdt) / 2
1:      mov     ax, cs:[si]
        mov     [di], ax
        add     si, 2
        add     di, 2
        loop    1b
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, IDT                        # the IDT: every vector -> unexp; 8 -> a task gate (selector 30h)
        mov     ecx, 256
1:      mov     eax, OFFSET B + unexp
        mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        shr     eax, 16
        mov     [edi + 6], ax
        add     edi, 8
        loop    1b
        mov     dword ptr [IDT + 8 * 8], 0x00300000
        mov     dword ptr [IDT + 8 * 8 + 4], 0x00008500
        lidt    [B + idtr]
        mov     edi, TSS1                       # both TSSes: zero, then the #DF task's state
        xor     eax, eax
        mov     ecx, 0x200 / 4
        rep stosd
        mov     dword ptr [TSS1 + 0x1C], PD     # CR3 (a task switch does not save it)
        mov     dword ptr [TSS2 + 0x1C], PD     # CR3
        mov     dword ptr [TSS2 + 0x20], OFFSET B + dft     # EIP
        mov     dword ptr [TSS2 + 0x24], 0x2    # EFLAGS
        mov     dword ptr [TSS2 + 0x38], 0x7800 # ESP
        mov     word ptr [TSS2 + 0x48], 0x10    # ES CS SS DS FS GS
        mov     word ptr [TSS2 + 0x4C], 0x08
        mov     word ptr [TSS2 + 0x50], 0x10
        mov     word ptr [TSS2 + 0x54], 0x10
        mov     word ptr [TSS2 + 0x58], 0x10
        mov     word ptr [TSS2 + 0x5C], 0x10
        mov     word ptr [TSS1 + 0x66], 0x68
        mov     word ptr [TSS2 + 0x66], 0x68
        mov     ax, 0x28
        ltr     ax
        # paging: 0-4 MB identity, page 9000h not present
        mov     edi, PD
        mov     ecx, 2048
        xor     eax, eax
        rep stosd
        mov     dword ptr [PD], PT0 + 3
        mov     edi, PT0
        mov     eax, 3
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     dword ptr [PT0 + 9 * 4], 0
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000
        mov     cr0, eax

        # the overflow: registers set to known values (saved in TSS1 by the switch)
        mov     eax, 0x11111111
        mov     ebx, 0x22222222
        mov     ecx, 0x33333333
        mov     edx, 0x44444444
        mov     esi, 0x55555555
        mov     edi, 0x66666666
        mov     ebp, 0x77777777
        mov     esp, STK
        stc
ovf:    push    eax                             # #PF -> #PF on the push of its frame -> #DF (task gate)
back:   # back from the #DF task (IRET, NT): the PUSH again, ESP moved up by the #DF task
        pop     eax
        str     cx
        mov     edx, cr2
        pushfd
        pop     ebx
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done

# the #DF task
dft:    pop     ebp                             # the error code (0)
        mov     esi, esp                        # 7800h after the pop
        str     ax
        movzx   eax, ax                         # 30h
        movzx   ebx, word ptr [TSS2]            # the back link: 28h
        mov     ecx, cr2                        # 8FFCh (the second push: the first frame push)
        pushfd
        pop     edx                             # NT set
        mov     edi, [TSS1 + 0x20]              # the old task's EIP: the PUSH
        mov     edi, [TSS1 + 0x38]              # its ESP: A000h
        mov     edi, [TSS1 + 0x24]              # its EFLAGS (CF)
        mov     edi, [TSS1 + 0x28]              # its EAX ...
        mov     edi, [TSS1 + 0x2C]
        mov     edi, [TSS1 + 0x30]
        mov     edi, [TSS1 + 0x34]
        mov     edi, [TSS1 + 0x3C]
        mov     edi, [TSS1 + 0x40]
        mov     edi, [TSS1 + 0x44]
        mov     ax, [GDT + 0x28 + 5]            # both TSS descriptors busy (8Bh)
        mov     bx, [GDT + 0x30 + 5]
        mov     dword ptr [TSS1 + 0x38], STK + 0x100        # the old task resumes with its stack in the present page
        iretd                                   # NT: back to the old task (the PUSH again)
        jmp     dft

unexp:  mov     al, 0xBF
        out     0x80, al
4:      hlt
        jmp     4b

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code
        .quad   0x00CF92000000FFFF              # 10 data
        .quad   0
        .quad   0
        .word   0x0067, TSS1                    # 28 TSS1
        .byte   0x00, 0x89, 0x00, 0x00
        .word   0x0067, TSS2                    # 30 TSS2 (the #DF task)
        .byte   0x00, 0x89, 0x00, 0x00
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   GDT
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
