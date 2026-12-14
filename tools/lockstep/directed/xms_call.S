# Directed lockstep test: the XMS driver call sequence DOS programs and Windows' loader use
# (INT 2Fh AX=4310h -> ES:BX = the driver entry; save it; CALL FAR through it) with a
# HIMEM-like handler (mov bx,offset; push cs; pop es; iret) in another segment.
# Found by Windows' loader / Wolf3D hanging on our core. Run: run.sh this.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        # IVT[2Fh] -> F000:handler (via segment E000 + 0x10000 offset trick: use F000 and a ROM label)
        mov     word ptr ds:[0x2f*4], OFFSET h2f
        mov     word ptr ds:[0x2f*4+2], 0xF000
        # code of the "caller" segment: copy a small routine to 0x1000:0000 and far-call it
        mov     ax, 0x1000
        mov     es, ax
        mov     ds, ax
        mov     si, OFFSET caller
        xor     di, di
        mov     cx, caller_end - caller
2:      mov     al, cs:[si]
        mov     es:[di], al
        inc     si
        inc     di
        loop    2b
        mov     ax, 0x1000
        mov     ds, ax
        lcall   0x1000, 0
        lcall   0x1000, 0
        mov     ecx, 0x1234
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# the caller, run from 1000:0000 (DS = CS = 1000h)
caller: mov     ax, 0x4310
        int     0x2f
        mov     cs:[0x200], bx
        mov     cs:[0x202], es
        mov     ah, 6
        call    dword ptr ds:[0x200]
        mov     ah, 5
        call    dword ptr cs:[0x200]
        mov     edx, eax
        retf
caller_end:

# HIMEM-like INT 2Fh handler
h2f:    cmp     ah, 0x43
        jne     1f
        cmp     al, 0x10
        jne     1f
        mov     bx, OFFSET xms_entry
        push    cs
        pop     es
1:      iret
xms_entry:
        mov     al, ah
        add     al, 0x30
        mov     bp, 0x5a5a
        retf

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
