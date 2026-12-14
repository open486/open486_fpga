# Core 2, C6: D's branch redirect vs self-modifying code - a store into a JMP / CALL target that D has
# already started fetching must be seen (the code is copied to RAM at 0000:1000 and patched there).
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set RAM, 0x1000
        .text
_start: cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x8000
        push    cs
        pop     ds
        mov     si, offset blob
        mov     di, RAM
        mov     cx, offset blob_end - blob
        cld
        rep movsb
        xor     ax, ax
        mov     ds, ax
        ljmp    0x0000, RAM
blob:
        mov     byte ptr ds:[RAM + t1 - blob + 1], 0x42      # patch "mov al, 0x11" -> 0x42
        jmp     t1
        nop
        nop
t1:     mov     al, 0x11
        mov     byte ptr ds:[RAM + t2 - blob + 1], 0x77      # patch "mov bl, 0x00" -> 0x77
        call    t2
        mov     word ptr ds:[RAM + t3 - blob], 0x9090        # patch "jmp t4" (2 bytes) into two NOPs
        jmp     t3
t3:     jmp     t4
        mov     cl, 0x55                                     # reached only if the patch is seen
t4:     mov     dl, cl
        mov     ecx, 50                                      # a tight loop: redirects back to back
lp:     add     si, 3
        dec     ecx
        jnz     lp2
        jmp     out
lp2:    jmp     lp
out:    mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
t2:     mov     bl, 0x00
        ret
blob_end:
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
