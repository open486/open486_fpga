# Self-checking test (core 2, C8: RETs predicted at fetch): timer interrupts land in call / ret-heavy code (leaf,
# nested, RET imm16, recursion past the 8-entry return stack, a swapped return address); the handler makes calls of
# its own. POST: B0 = pass; BE = the checksum differs between the IRQ-off and IRQ-on passes; BD = too few interrupts.
# Run in sim/pc_soc (Verilator), no lockstep (IRQ timing):
#   make image ROM=cpu_smoke ROM_SRC=$PWD/../rp/c8_irq.S; make build/obj_dir/Vtb_pc_soc; build/obj_dir/Vtb_pc_soc
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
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
        mov     eax, offset irq0 + B            # the IDT in RAM (0x7800): vector 0x20 = irq0
        mov     word ptr [0x7800 + 0x20 * 8], ax
        mov     word ptr [0x7800 + 0x20 * 8 + 2], 0x08
        mov     word ptr [0x7800 + 0x20 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x7800 + 0x20 * 8 + 6], ax
        lidt    [B + idtr]
        mov     dword ptr [0x6008], 0           # bad count
        mov     dword ptr [0x600C], 0           # IRQs taken
        # PIC: IRQ0 -> vector 0x20, only IRQ0 unmasked; PIT channel 0: rate generator
        mov     al, 0x11
        out     0x20, al
        mov     al, 0x20
        out     0x21, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x01
        out     0x21, al
        mov     al, 0xFE
        out     0x21, al
        mov     al, 0xFF
        out     0xA1, al
        call    loop_main                       # pass 1: no interrupts
        mov     [0x6020], ebx
        mov     al, 0x34
        out     0x43, al
        mov     al, 29                          # (a short, odd period)
        out     0x40, al
        xor     al, al
        out     0x40, al
        sti
        call    loop_main                       # pass 2: interrupts
        cli
        mov     [0x6024], ebx
        cmp     dword ptr [0x6008], 0
        jne     bad
        cmp     dword ptr [0x600C], 20
        jb      badn
        mov     eax, [0x6020]
        cmp     eax, [0x6024]
        jne     badsum
        mov     al, 0xB0
        out     0x80, al
done:   hlt
        jmp     done
bad:    mov     al, 0xBF
        out     0x80, al
        jmp     done
badn:   mov     al, 0xBD
        out     0x80, al
        jmp     done
badsum: mov     al, 0xBE
        out     0x80, al
        jmp     done
loop_main:                                      # call / ret-heavy work, checksum in EBX
        xor     ebx, ebx
        mov     esi, 0x2468ACE
        mov     edi, 1500
2:      call    leaf
        jmp     3f
leaf:   ret
3:      call    nest1
        push    esi
        call    fimm                            # RET 4
        mov     eax, edi
        and     eax, 15
        add     eax, 3
        call    rec                             # depth 3-18
        call    fswap
        mov     bl, 0x11                        # (skipped)
        rol     ebx, 3
        xor     ebx, esi
        mov     eax, esi
        shl     eax, 13
        xor     esi, eax
        mov     eax, esi
        shr     eax, 17
        xor     esi, eax
        mov     eax, esi
        shl     eax, 5
        xor     esi, eax
        test    esi, 2
        jz      4f
        call    nest2
4:      dec     edi
        jnz     2b
        ret
nest1:  add     ebx, 1
        call    nest2
        ret
nest2:  call    nest3
        ret
nest3:  add     ebx, esi
        ret
fimm:   mov     eax, [esp + 4]
        add     ebx, eax
        ret     4
rec:    dec     eax
        jz      5f
        push    eax
        call    rec
        pop     eax
        lea     ebx, [ebx + eax * 2 + 1]
5:      ret
fswap:  pop     eax
        add     eax, 2
        push    eax
        ret
irq0:   push    eax
        push    ebx
        push    esi
        mov     esi, 0x5A5A
        xor     ebx, ebx
        call    nest1                           # calls in the handler (its own return addresses on the stack)
        mov     eax, 5
        call    rec
        pop     esi
        pop     ebx
        inc     dword ptr [0x600C]
        mov     al, 0x20
        out     0x20, al
        pop     eax
        iretd
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   0x17
        .long   B + gdt
        .p2align 3
idtr:   .word   0x21 * 8 - 1
        .long   0x7800
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
