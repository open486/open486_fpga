# Core 2, C9 (task 31): near indirect JMP / CALL r/m predicted at fetch (BTB entries of the indirect kind, trained by
# W with the real target; D2 takes them on trust, W checks the target). Lockstep against QEMU:
# JMP reg / [mem] / [table + index*4] with a steady target (predicted after the first pass), a target that alternates
# every pass (mispredicted each time: W redirects and retrains), CALL reg / [mem] with calls and RETs inside the
# callee (return-stack bookkeeping of a predicted indirect CALL), an indirect CALL whose callee returns elsewhere,
# operand-size-prefixed JMP / CALL (16-bit target), an indirect jump to the next instruction, back-to-back indirect
# jumps, an indirect CALL in the same 8-byte block as a RET, and code in RAM: the target's code patched (a store
# into the predicted target), the jump table patched between passes, and the JMP itself patched into a NOP.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c9_ind.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set RAM, 0x1000
        .set TBL, 0x6000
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
        xor     ebx, ebx
        xor     edx, edx
        mov     dword ptr [TBL + 0], offset t0 + B      # jump table
        mov     dword ptr [TBL + 4], offset t1 + B
        mov     dword ptr [TBL + 8], offset t2 + B
        mov     dword ptr [TBL + 12], offset t3 + B
        mov     dword ptr [TBL + 16], offset fA + B     # call targets
        mov     dword ptr [TBL + 20], offset fB + B
        mov     dword ptr [TBL + 28], offset s3 + B     # t2's way back (steady part)
        #---------------------------------------------------------------- steady targets
        mov     ecx, 40
1:      mov     eax, offset s1 + B
        jmp     eax                             # JMP reg, same target every pass
s1:     jmp     dword ptr [TBL + 4]             # JMP [mem]
s2:     mov     esi, 2
        jmp     dword ptr [TBL + esi * 4]       # JMP [table + index]
s3:     mov     eax, offset fA + B
        call    eax                             # CALL reg
        call    dword ptr [TBL + 20]            # CALL [mem]
        dec     ecx
        jnz     1b
        #---------------------------------------------------------------- alternating / rotating targets
        mov     dword ptr [TBL + 28], offset r_back + B
        mov     ecx, 40
2:      mov     esi, ecx
        and     esi, 3
        jmp     dword ptr [TBL + esi * 4]       # four targets in rotation
r_back: mov     eax, ecx
        and     eax, 1
        mov     eax, [TBL + 16 + eax * 4]
        call    eax                             # alternating fA / fB
        dec     ecx
        jnz     2b
        #---------------------------------------------------------------- odd cases
        mov     ecx, 20
3:      mov     eax, offset 4f + B
        jmp     eax                             # to the next instruction
4:      mov     eax, offset 5f + B
        mov     edi, offset 6f + B
        jmp     eax                             # back-to-back indirect jumps
5:      jmp     edi
6:      mov     eax, offset fswap + B
        call    eax                             # the callee returns 2 bytes further
        jmp     7f
        nop
        nop
7:      mov     eax, offset fdeep + B
        call    eax                             # calls / indirect calls inside
        dec     ecx
        jnz     3b
        #---------------------------------------------------------------- code in RAM
        mov     esi, offset blob + B
        mov     edi, RAM
        mov     ecx, offset blob_end - blob
        cld
        rep movsb
        mov     eax, RAM
        call    eax
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .p2align 3
t0:     add     edx, 1
        jmp     r_back
t1:     add     edx, 2
        jmp     s2
t2:     add     edx, 4
        cmp     ecx, 0                          # (s2's path: back to s3; the rotation's: to r_back)
        jmp     dword ptr [TBL + 28]
t3:     add     edx, 8
        jmp     r_back
fA:     add     ebx, 1
        ret
fB:     add     ebx, 0x10
        call    fA
        ret
fswap:  pop     eax
        add     eax, 2
        push    eax
        ret
fdeep:  call    fA
        mov     eax, offset fB + B
        call    eax
        ret
        .p2align 3
fblk:   call    eax                             # an indirect CALL and a RET in one 8-byte block
        ret

        #---------------------------------------------------------------- copied to RAM (0x1000)
blob:   mov     ecx, 30
        mov     dword ptr [TBL + 32], RAM + b_t1 - blob
10:     jmp     dword ptr [TBL + 32]            # its table entry patched to b_t2 at ecx = 20
b_ret:  mov     eax, RAM + b_t3 - blob
b_j:    jmp     eax                             # patched to NOP NOP at ecx = 10 (falls into b_t3's add 0x100)
b_ft:   add     edx, 0x100
b_t3:   add     edx, 0x200                      # its first byte's immediate patched at ecx = 15 (a store into a
b_imm = . - 4                                   #  predicted target)
        mov     eax, offset fblk + B
        mov     edi, offset fA + B
        xchg    eax, edi
        call    edi                             # (fblk: CALL fA; RET)
        mov     eax, RAM + b_16 - blob
        .byte   0x66
        jmp     eax                             # JMP r/m16 (EIP < 64 KB here)
b_16:   mov     eax, RAM + b_f16 - blob
        .byte   0x66
        call    eax                             # CALL r/m16: 16-bit return address
        cmp     ecx, 20
        jne     11f
        mov     dword ptr [TBL + 32], RAM + b_t2 - blob
11:     cmp     ecx, 15
        jne     12f
        mov     dword ptr [RAM + b_imm - blob], 0x300
12:     cmp     ecx, 10
        jne     13f
        mov     word ptr [RAM + b_j - blob], 0x9090
13:     dec     ecx
        jnz     10b
        ret
b_t1:   add     ebx, 0x1000
        jmp     b_ret
b_t2:   add     ebx, 0x2000
        jmp     b_ret
b_f16:  add     edx, 0x10000
        .byte   0x66, 0xC3                      # RET (16-bit)
blob_end:

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   0x17
        .long   B + gdt
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
