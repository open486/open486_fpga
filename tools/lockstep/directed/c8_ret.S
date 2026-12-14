# Core 2, C8: RETs predicted at fetch (the BTB's RET way, the target from the return stack with the CALL / RETs
# in flight applied). Lockstep against QEMU: leaf / nested calls, back-to-back RETs, recursion deeper than the
# 8-entry return stack, RET imm16, returns that do not go to the call site (return address swapped, push + RET,
# a frame skipped), indirect calls, calls inside an INT handler, calls around mispredicted Jcc (wrong-path CALL /
# RETs), 16-bit protected-mode code (16-bit stack too), and code in RAM: operand-size-prefixed CALL / RET and
# self-modifying code near the calls (a RET patched into a NOP and back, a CALL's target patched).
# Run: tools/lockstep/run.sh tools/lockstep/directed/c8_ret.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set SIM_PORT, 0x888C
        .set RAM, 0x1000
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
        mov     eax, offset int30 + B           # the IDT in RAM (0x7800): vector 0x30 = int30
        mov     word ptr [0x7800 + 0x30 * 8], ax
        mov     word ptr [0x7800 + 0x30 * 8 + 2], 0x08
        mov     word ptr [0x7800 + 0x30 * 8 + 4], 0x8E00
        shr     eax, 16
        mov     word ptr [0x7800 + 0x30 * 8 + 6], ax
        lidt    [B + idtr]
        mov     dword ptr [0x6000], offset fleaf + B    # an indirect call's target
        xor     ebx, ebx
        xor     edx, edx
        mov     esi, 0x12345
        mov     edi, 30
        #---------------------------------------------------------------- the main loop
        .p2align 4
main:   call    fleaf                           # call / jmp / ret in one 8-byte block (as cpu_bench)
        jmp     1f
fleaf:  ret
1:      call    fn1                             # nested: fn1 -> fn2 -> fn3, back-to-back RETs
        push    0x11
        push    0x22
        call    fimm                            # RET 8
        call    fswap                           # returns 2 bytes past its call site
        mov     bl, 0x55                        # (skipped)
        add     ebx, 3
        call    fpushret                        # push + RET to a third place
        call    fskip                           # fskip's callee returns straight to here
        mov     eax, offset fleaf + B
        call    eax                             # indirect (unpredicted at fetch, pushes the stack)
        call    dword ptr [0x6000]
        int     0x30                            # a handler that calls
        # an irregular Jcc (xorshift bit) with calls on both paths: its mispredictions leave wrong-path CALL / RETs
        mov     eax, esi
        shl     eax, 13
        xor     esi, eax
        mov     eax, esi
        shr     eax, 17
        xor     esi, eax
        mov     eax, esi
        shl     eax, 5
        xor     esi, eax
        test    esi, 4
        jz      2f
        call    fn3
        call    fleaf2
        jmp     3f
2:      call    fleaf2
        call    fn2
3:      test    esi, 0x40
        jnz     4f
        call    fleaf
4:      dec     edi
        jnz     main
        #---------------------------------------------------------------- recursion deeper than the return stack
        mov     edi, 4
5:      mov     eax, 12
        call    rec
        mov     eax, 3
        call    rec
        mov     eax, 17
        call    rec
        mov     eax, 9
        call    rec
        dec     edi
        jnz     5b
        #---------------------------------------------------------------- 16-bit protected mode
        .byte   0xEA                            # JMP FAR 0x18:pm16
        .long   pm16
        .word   0x18
back32: mov     ax, 0x10
        mov     ss, ax
        mov     esp, 0x7000
        #---------------------------------------------------------------- code in RAM: prefixed CALL / RET, SMC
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
fn1:    add     edx, 1
        call    fn2
        ret
fn2:    call    fn3
        ret
fn3:    add     edx, ebx
        ret
fleaf2: ret
fimm:   mov     eax, [esp + 4]
        add     ebx, eax
        ret     8
fswap:  pop     eax                             # return 2 bytes further: the RET's prediction is wrong
        add     eax, 2
        push    eax
        ret
fpushret:
        push    offset pr_tgt + B
        ret
        nop
pr_tgt: add     edx, 7                          # then the real return
        ret
fskip:  call    fskip2
        add     edx, 0x1000                     # (skipped)
        ret
fskip2: add     esp, 4                          # drop fskip's frame: return to fskip's caller
        ret
int30:  push    eax
        call    fn1
        call    fleaf
        pop     eax
        iretd
rec:    dec     eax
        jz      6f
        push    eax
        call    rec
        pop     eax
        add     ebx, eax
6:      ret

        #---------------------------------------------------------------- 16-bit code segment (base F0000)
        .code16
pm16:   mov     ax, 0x20                        # a 16-bit stack too
        mov     ss, ax
        mov     sp, 0x6800
        mov     di, 25
7:      call    g16a
        jmp     8f
g16a:   ret
8:      call    g16n
        push    0x33
        call    g16imm
        mov     ax, 7
        call    g16rec
        call    g16swap
        mov     bl, 0x66                        # (skipped)
        dec     di
        jnz     7b
        .byte   0x66, 0xEA
        .long   B + back32
        .word   0x08
g16n:   call    g16a
        call    g16a2
        ret
g16a2:  inc     dx
        ret
g16imm: mov     bp, sp
        add     bx, [bp + 2]
        ret     2
g16rec: dec     ax
        jz      9f
        push    ax
        call    g16rec
        pop     ax
        add     bx, ax
9:      ret
g16swap:
        pop     ax
        add     ax, 2
        push    ax
        ret
        .code32

        #---------------------------------------------------------------- copied to RAM (0x1000)
blob:   mov     ecx, 24
10:     call    r_g1                            # a RET that becomes a NOP at ecx = 16 (then falls into inc ebx; ret)
        call    r_g2                            # its target patched to r_g3 at ecx = 12
r_c2    = . - 4
        call    r_g4                            # a NOP that becomes a RET at ecx = 8
        .byte   0x66, 0xE8                      # CALL rel16 (16-bit return address)
        .word   r_g5 - (. + 2)
        cmp     ecx, 16
        jne     11f
        mov     byte ptr [RAM + r_g1 - blob], 0x90
11:     cmp     ecx, 12
        jne     12f
        mov     dword ptr [RAM + r_c2 - blob], r_g3 - r_c2 - 4
12:     cmp     ecx, 8
        jne     13f
        mov     byte ptr [RAM + r_g4 - blob], 0xC3
13:     cmp     ecx, 4
        jne     14f
        mov     byte ptr [RAM + r_g1 - blob], 0xC3      # and back to a RET
14:     dec     ecx
        jnz     10b
        ret
r_g1:   ret
        inc     ebx
        ret
r_g2:   add     edx, 2
        ret
r_g3:   add     edx, 3
        ret
r_g4:   nop
        add     edx, 5
        ret
r_g5:   add     edx, 9
        .byte   0x66, 0xC3                      # RET (16-bit)
blob_end:

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
        .quad   0x00009A0F0000FFFF              # 0x18: 16-bit code, base F0000
        .quad   0x000092000000FFFF              # 0x20: 16-bit data / stack, base 0
gdtr:   .word   0x27
        .long   B + gdt
        .p2align 3
idtr:   .word   0x31 * 8 - 1
        .long   0x7800
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
