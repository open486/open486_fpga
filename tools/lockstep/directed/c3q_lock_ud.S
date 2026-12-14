# Core 3 (quake): a LOCK prefix on an instruction that is not a read-modify-write of memory raises #UD. Core 3's
# decode marked it C_UD but kept the micro-op's operation from the full decode, so c3_exec did not raise the
# exception: the instruction committed ("NOT BUILT YET" in sim, silently dropped / executed on the board). Seen in the
# full-system DOS boot sim (F0h 0Bh 00h: lock or ax, [bx+si]). The #UD handler counts, skips the instruction (its length
# stored at 600h before it) and returns; register-destination forms, LOCK on a register RMW, on MOV, and valid LOCKs too.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     word ptr [6 * 4], OFFSET udh
        mov     word ptr [6 * 4 + 2], 0xF000
        xor     di, di                          # #UD count
        mov     word ptr [0x500], 0x1234
        mov     bx, 0x500
        xor     si, si
        mov     ax, 0x0101
        mov     cx, 0x0202
        mov     byte ptr [0x600], 3
        .byte   0xF0, 0x0B, 0x00                # lock or ax, [bx+si]: #UD
        add     cx, ax
        mov     byte ptr [0x600], 3
        .byte   0xF0, 0x01, 0xC8                # lock add ax, cx (register destination): #UD
        add     cx, ax
        mov     byte ptr [0x600], 2
        .byte   0xF0, 0x90                      # lock nop: #UD
        mov     byte ptr [0x600], 3
        .byte   0xF0, 0x8B, 0x07                # lock mov ax, [bx]: #UD
        add     cx, ax
        lock add word ptr [bx], cx              # valid
        lock xchg ax, [bx]                      # valid
        lock inc word ptr [bx]                  # valid
        mov     dx, [bx]
        mov     byte ptr [0x600], 4
        .byte   0x66, 0xF0, 0x0B, 0x00          # o32 lock or eax, [bx+si]: #UD
        add     cx, ax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
udh:    inc     di
        push    bp
        mov     bp, sp
        push    bx
        push    ds
        xor     bx, bx
        mov     ds, bx
        movzx   bx, byte ptr [0x600]            # the faulting instruction's length (set before it)
        add     [bp + 2], bx
        pop     ds
        pop     bx
        pop     bp
        iret
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
