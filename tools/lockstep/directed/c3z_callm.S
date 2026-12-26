# Core 3 (callm): CALL [mem] (two micro-ops of the ROM) predicted as the other near jumps are. Lockstep against QEMU:
# steady and changing targets, nesting deeper than the return stack, CALL [esp + n] (the pointer read before the push),
# operand-size prefix, a pointer across a page end, a callee that returns elsewhere, the pointer written right before the
# call, the same with paging and the TLB flushed so that the load, then the push, need a page walk (W restarts the
# routine in the middle), and a page fault on the load.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c3z_callm.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set P, 0x10000
        .set PD, 0x8000
        .set PT, 0x9000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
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
        mov     ss, ax
        mov     esp, 0x7000
        xor     ebx, ebx
        xor     edx, edx
        mov     dword ptr [P + 0], offset fA + B
        mov     dword ptr [P + 4], offset fB + B
        mov     dword ptr [P + 8], offset fN + B
        mov     dword ptr [P + 12], offset fE + B
        mov     dword ptr [P + 0xFFE], offset fA + B    # across a page end
        # IDT at A000h: vector 14 -> pf
        mov     eax, offset pf + B
        mov     word ptr [0xA070], ax
        mov     word ptr [0xA072], 0x08
        mov     word ptr [0xA074], 0x8E00
        shr     eax, 16
        mov     word ptr [0xA076], ax
        call    body
        # paging on, identity, 1 MB
        mov     edi, PT
        mov     eax, 3
        mov     ecx, 256
1:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     1b
        mov     dword ptr [PD], PT + 3
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      call    body
        # the TLB flushed before each call: the load walks, then the push walks
        mov     ecx, 24
3:      mov     eax, cr3
        mov     cr3, eax
        call    dword ptr [P]
        call    dword ptr [P + 4]
        mov     eax, cr3
        mov     cr3, eax
        call    dword ptr [P + 0xFFE]
        dec     ecx
        jnz     3b
        # a page fault on the load: the handler maps the page again, the call restarts
        mov     ecx, 6
4:      and     dword ptr [PT + 4 * 16], -2
        mov     eax, cr3
        mov     cr3, eax
        call    dword ptr [P + 4]
        dec     ecx
        jnz     4b
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

body:   mov     ecx, 30
1:      call    dword ptr [P]                   # steady
        call    dword ptr [P + 4]
        mov     eax, ecx                        # a target that alternates
        and     eax, 1
        call    dword ptr [P + eax * 4]
        mov     esi, 10                         # deeper than the return stack
        call    dword ptr [P + 8]
        call    dword ptr [P + 12]              # returns elsewhere
        inc     edx                             # (skipped)
        push    dword ptr [P]
        push    dword ptr [P + 4]
        call    dword ptr [esp + 4]             # the address uses ESP before the push
        call    dword ptr [esp]
        add     esp, 8
        mov     eax, offset fB + B              # written right before
        test    cl, 2
        jz      2f
        mov     eax, offset fA + B
2:      mov     [P + 16], eax
        call    dword ptr [P + 16]
        call    dword ptr [P + 0xFFE]
        mov     eax, P
        call    dword ptr [eax]
        call    [eax + 4]
        dec     ecx
        jnz     1b
        ret
        .p2align 4
fA:     add     ebx, 3
        ret
fB:     add     ebx, 5
        rol     ebx, 1
        call    fA
        ret
fN:     dec     esi
        jz      1f
        inc     edx
        call    dword ptr [P + 8]
1:      add     ebx, esi
        ret
fE:     inc     dword ptr [esp]                 # (over INC EDX, one byte)
        ret
pf:     push    eax
        mov     eax, cr2
        add     ebx, eax
        or      dword ptr [PT + 4 * 16], 1
        mov     eax, cr3
        mov     cr3, eax
        pop     eax
        add     esp, 4
        iretd
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
idtr:   .word   0x7F
        .long   0xA000
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
