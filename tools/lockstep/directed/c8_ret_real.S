# Core 2, C8: RETs predicted at fetch, 16-bit real-mode code. Lockstep against QEMU: leaf / nested calls, RET imm16,
# recursion deeper than the 8-entry return stack, a swapped return address, PUSH + RET, far CALL / RETF between near
# ones (they leave the return stack alone), INT n with calls in the handler, operand-size-prefixed (32-bit) CALL /
# RET, an irregular Jcc around calls, and code in RAM patched near its calls (a RET becomes a NOP and back, a CALL's
# target changes).
# Run: tools/lockstep/run.sh tools/lockstep/directed/c8_ret_real.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set RAM, 0x1000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     word ptr ds:[0x30 * 4], offset int30    # IVT: INT 30h
        mov     word ptr ds:[0x30 * 4 + 2], 0xF000
        xor     bx, bx
        xor     dx, dx
        mov     si, 0x1234
        mov     di, 30
        .p2align 4
main:   call    fleaf
        jmp     1f
fleaf:  ret
1:      call    fn1
        push    0x44
        push    0x55
        call    fimm                            # RET 4
        call    fswap
        mov     bl, 0x77                        # (skipped)
        call    fpushret
        lcall   0xF000, ffar                    # far CALL -> near calls -> RETF
        int     0x30
        .byte   0x66, 0xE8                      # CALL rel32: a 32-bit return address
        .long   f32 - (. + 4)
        # an irregular Jcc (xorshift bit) with calls on both paths
        mov     ax, si
        shl     ax, 7
        xor     si, ax
        mov     ax, si
        shr     ax, 9
        xor     si, ax
        mov     ax, si
        shl     ax, 8
        xor     si, ax
        test    si, 8
        jz      2f
        call    fn2
        jmp     3f
2:      call    fleaf2
3:      dec     di
        jnz     main
        mov     di, 4
4:      mov     ax, 11
        call    rec
        mov     ax, 2
        call    rec
        mov     ax, 19
        call    rec
        dec     di
        jnz     4b
        # code in RAM (0000:1000), patched near its calls
        push    cs
        pop     ds
        mov     si, offset blob
        xor     ax, ax
        mov     es, ax
        mov     di, RAM
        mov     cx, offset blob_end - blob
        cld
        rep movsb
        xor     ax, ax
        mov     ds, ax
        lcall   0x0000, RAM
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .p2align 3
fn1:    inc     dx
        call    fn2
        ret
fn2:    call    fn3
        ret
fn3:    add     dx, bx
        ret
fleaf2: ret
fimm:   mov     bp, sp
        add     bx, [bp + 2]
        ret     4
fswap:  pop     ax
        add     ax, 2
        push    ax
        ret
fpushret:
        push    offset pr_tgt
        ret
pr_tgt: add     dx, 5
        ret
ffar:   call    fn1
        call    fleaf
        lret
int30:  call    fn2
        call    fleaf2
        iret
f32:    add     dx, 3
        .byte   0x66, 0xC3                      # RET (32-bit)
rec:    dec     ax
        jz      5f
        push    ax
        call    rec
        pop     ax
        add     bx, ax
5:      ret

blob:   mov     cx, 24
10:     call    r_g1                            # a RET that becomes a NOP at cx = 16, back at cx = 4
        call    r_g2                            # its target patched to r_g3 at cx = 12
r_c2    = . - 2
        call    r_g4                            # a NOP that becomes a RET at cx = 8
        cmp     cx, 16
        jne     11f
        mov     byte ptr ds:[RAM + r_g1 - blob], 0x90
11:     cmp     cx, 12
        jne     12f
        mov     word ptr ds:[RAM + r_c2 - blob], r_g3 - r_c2 - 2
12:     cmp     cx, 8
        jne     13f
        mov     byte ptr ds:[RAM + r_g4 - blob], 0xC3
13:     cmp     cx, 4
        jne     14f
        mov     byte ptr ds:[RAM + r_g1 - blob], 0xC3
14:     dec     cx
        jnz     10b
        lret
r_g1:   ret
        inc     bx
        ret
r_g2:   add     dx, 2
        ret
r_g3:   add     dx, 3
        ret
r_g4:   nop
        add     dx, 5
        ret
blob_end:
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
