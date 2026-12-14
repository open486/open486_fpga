# Directed lockstep test (core 3, DEBUG_SNAP check): ring-0 exceptions in protected mode - #UD (UD2), #GP (a
# selector beyond the GDT, error code 0058h), INT 20h around them - each handler skips the faulting instruction.
# With DEFINES="CORE3 DEBUG_SNAP" the #UD freezes c3_dbg's trail and dbg_snap prints a snapshot on the UART
# (tools/board_run.py --decode sim.log decodes it); +c3dbg prints each recorded event.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c3d_exc_r0.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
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
        xor     esi, esi
        xor     edi, edi
        mov     ecx, 3
1:      push    ecx
        push    0x11111111
        call    sub1
        int     0x20                            # VxD-style call: the dword after it is the "service"
        .long   0x00030000                      # (device 3, service 0)
        add     esi, eax
        int     0x20
        .long   0x0001000B
        add     edi, eax
        pop     ebx
        pop     ecx
        loop    1b
        mov     ebx, 0x1234
        ud2                                     # #UD: the handler skips 2 bytes
        mov     ax, 0x5B
        mov     ds, ax                          # #GP(0058h): the handler skips 2 bytes
        int     0x20
        .long   0x00020000
        push    esi
        push    edi
        pop     edx
        pop     ebp
        # back to real mode
        .byte   0xEA
        .long   rm16
        .word   0x30
sub1:   push    ebp
        mov     ebp, esp
        push    ebx
        mov     ebx, [ebp + 8]
        add     ebx, 1
        mov     [ebp + 8], ebx
        pop     ebx
        pop     ebp
        ret
        # INT 20h handler: EAX <- the dword after the INT; the return EIP += 4; a few stack operations
i20:    push    ebx
        push    edx
        mov     ebx, [esp + 8]                  # the return EIP
        mov     eax, [ebx]                      # the dword
        add     dword ptr [esp + 8], 4          # skip it
        mov     edx, [esp + 16]                 # EFLAGS
        push    eax
        call    sub2
        pop     eax
        pop     edx
        pop     ebx
        iretd
sub2:   ret
        # #UD / #GP handlers: return past the 2-byte instruction (the #GP one drops its error code first)
iud:    add     dword ptr [esp], 2
        and     dword ptr [esp + 8], 0xFFFEFFFF # (RF: QEMU sets it in a fault's frame, we do not - not this test's subject)
        iretd
igp:    add     esp, 4
        add     dword ptr [esp], 2
        and     dword ptr [esp + 8], 0xFFFEFFFF
        mov     ax, 0x10
        iretd
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .org    0x8100
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32 (32-bit stack)
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF              # 30 code16, base F0000
        .quad   0x000092000000FFFF              # 38 data16
gdt_end:
        .org    0x8200                          # IDT: 20h -> i20 (interrupt gate, DPL 0)
idt:    .org    idt + 0x06 * 8
        .word   iud, 0x08, 0x8E00, 0x000F
        .org    idt + 0x0D * 8
        .word   igp, 0x08, 0x8E00, 0x000F
        .org    idt + 0x20 * 8
        .word   i20, 0x08, 0x8E00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
