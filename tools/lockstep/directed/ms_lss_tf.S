# Directed lockstep test: single-step (TF) across LSS. Only MOV SS and POP SS hold off the debug trap / interrupts for
# one instruction; LSS does not (486, QEMU, core 2): the #DB comes right after the LSS (return address = the next
# instruction). Real mode, both operand sizes.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_lss_tf.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     word ptr [1 * 4], OFFSET rmdb
        mov     word ptr [1 * 4 + 2], 0xF000
        mov     word ptr [0x5FE], 0x5000        # #DB log pointer
        mov     dword ptr [0x6C8], 0x7000       # m16:32 0:7000h
        mov     word ptr [0x6CC], 0
        mov     word ptr [0x6D8], 0x6F00        # m16:16 0:6F00h
        mov     word ptr [0x6DA], 0
        pushf
        pop     ax
        or      ah, 1
        push    ax
        popf                                    # TF on
        nop                                     # trap
        lss     esp, [0x6C8]                    # trap (no shadow)
        nop                                     # trap
        lss     sp, [0x6D8]                     # trap
        nop                                     # trap
        pushf
        pop     ax
        and     ah, 0xFE
        push    ax
        popf
        mov     si, [0x5FE]
        mov     ebx, [0x5000]
        mov     ecx, [0x5004]
        mov     edx, [0x5008]
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
rmdb:   push    bp                              # log the return IP
        push    di
        mov     bp, sp
        mov     di, [0x5FE]
        push    word ptr ss:[bp + 4]
        pop     word ptr [di]
        add     word ptr [0x5FE], 2
        pop     di
        pop     bp
        iret
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
