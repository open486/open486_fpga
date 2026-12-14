# Self-checking simulation test (CPU586, pentium_spec.md 7.2; not lockstep: QEMU accepts more CR4 bits, and hangs on
# some of the rest): CR4 is TSD (bit 2) only. In flat 32-bit protected mode at CPL 0, each bit 0-31 written alone
# with MOV CR4, r32: bit 2 sticks (read back 4) and raises nothing; every other bit raises #GP(0) and leaves CR4 as it
# was (TSD set before half of the writes, clear before the other half). Then 0 and 4 from every register, and
# MOV r32, CR4 into every register.
# POST: B0 = pass; B1 = a bit other than 2 did not fault; B2 = bit 2 faulted; B3 = the error code or vector; B4 = CR4
# changed by a faulting write / not written by a good one; B5 = MOV with other registers; B6 = CR3 written by MOV CR4; BF = an unexpected exception.
# ECX = the bit that failed.
# Run: tools/core3/selfchk_run.sh tools/lockstep/directed/p5_cr4.S WORKDIR (a CPU586 model)
# lockstep-cpu: 586
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set GPN, 0x700                         # #GP count, last vector / error code
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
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
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, IDT
        mov     ecx, 256
1:      mov     eax, OFFSET B + unexp
        mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        shr     eax, 16
        mov     [edi + 6], ax
        add     edi, 8
        loop    1b
        mov     eax, OFFSET B + gp
        mov     [IDT + 13 * 8], ax
        shr     eax, 16
        mov     [IDT + 13 * 8 + 6], ax
        lidt    [B + idtr]
        mov     eax, 0x12000                    # CR3 (paging off): a MOV CR4 must not write it
        mov     cr3, eax

        xor     ecx, ecx                        # the bit
bit:    mov     ebx, ecx                        # CR4 before: TSD for odd bits
        and     ebx, 1
        shl     ebx, 2
        mov     cr4, ebx
        mov     dword ptr [GPN], 0
        mov     eax, 1
        shl     eax, cl
        mov     dword ptr [0x720], OFFSET B + 2f
        mov     cr4, eax
2:      mov     edx, cr4
        cmp     ecx, 2
        je      3f
        cmp     dword ptr [GPN], 1              # not TSD: #GP(0), CR4 unchanged
        jne     bad1
        cmp     dword ptr [GPN + 4], 0
        jne     bad3
        cmp     edx, ebx
        jne     bad4
        jmp     4f
3:      cmp     dword ptr [GPN], 0              # TSD: no fault, reads back 4
        jne     bad2
        cmp     edx, 4
        jne     bad4
4:      inc     ecx
        cmp     ecx, 32
        jb      bit
        # 0 / 4 from other registers, and read into other registers
        mov     dword ptr [GPN], 0
        mov     esi, 4
        mov     cr4, esi
        mov     edi, cr4
        cmp     edi, 4
        jne     bad5
        xor     ebp, ebp
        mov     cr4, ebp
        mov     esi, cr4
        test    esi, esi
        jnz     bad5
        mov     edx, 4
        mov     cr4, edx
        mov     ebp, cr4
        cmp     ebp, 4
        jne     bad5
        mov     ebx, 0
        mov     cr4, ebx
        mov     eax, cr4
        test    eax, eax
        jnz     bad5
        cmp     dword ptr [GPN], 0
        jne     bad5
        mov     eax, cr3
        cmp     eax, 0x12000
        jne     bad6
        mov     al, 0xB0
        jmp     fin
bad1:   mov     al, 0xB1
        jmp     fin
bad2:   mov     al, 0xB2
        jmp     fin
bad3:   mov     al, 0xB3
        jmp     fin
bad4:   mov     al, 0xB4
        jmp     fin
bad5:   mov     al, 0xB5
        jmp     fin
bad6:   mov     al, 0xB6
        jmp     fin
unexp:  mov     al, 0xBF
fin:    out     0x80, al
        mov     dx, 0x888C                      # (the testbench's end port)
        xor     al, al
        out     dx, al
done:   hlt
        jmp     done
gp:     inc     dword ptr ss:[GPN]
        pop     dword ptr ss:[GPN + 4]          # the error code
        push    eax
        mov     eax, ss:[0x720]
        mov     [esp + 4], eax                  # back past the MOV CR4
        pop     eax
        iretd

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
