# Core 2, chunk C2 acceptance (real mode): memory operands (16- and 32-bit addressing, segment
# overrides, BP -> SS), read-modify-write, MOV moffs, XCHG mem, MOVZX/MOVSX, SETcc, segment
# register moves, PUSH/POP (reg, imm, sreg, mem), CALL/RET near (direct, indirect, RET n), JMP r/m.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ax, 0x1000
        mov     ds, ax
        mov     ax, 0x2000
        mov     es, ax
        mov     ebx, 0x100
        mov     esi, 0x20
        mov     edi, 0x40
        mov     ebp, 0x6f00
        mov     dword ptr [bx], 0x11223344
        mov     word ptr [bx+si], 0x5566
        mov     byte ptr [bx+di+3], 0x77
        mov     word ptr [bp+2], 0xabcd
        mov     word ptr [bp+si-4], 0x1357
        mov     word ptr es:[di], 0x2468
        mov     word ptr ds:[0x200], 0x9999
        mov     eax, [bx]
        mov     cx, [bx+si]
        mov     dl, [bx+di+3]
        mov     dx, [bp+2]
        mov     si, es:[di]
        add     [bx], eax
        sub     word ptr [bx+si], 0x10
        or      byte ptr [bx+di+3], 0x80
        adc     [bp+2], cx
        cmp     word ptr [bx], 0x1234
        test    word ptr [bp+2], 0x00ff
        test    [bx], al
        inc     word ptr [bx+si]
        dec     dword ptr [bx]
        not     word ptr [bp+2]
        neg     byte ptr [bx+di+3]
        and     cl, [bx+3]
        xor     edx, [bx]
        mov     al, ds:[0x200]
        mov     ax, ds:[0x201]
        mov     ds:[0x210], eax
        mov     ecx, 0x80
        mov     edx, 0x4
        mov     dword ptr [ebx+ecx*2], 0xcafebabe
        mov     eax, [ebx+ecx*2]
        add     [ebx+edx*4+0x10], eax
        mov     esi, [ebx+edx*4+0x10]
        xchg    [bx], ax
        xchg    cl, [bx+1]
        movzx   eax, byte ptr [bx+di+3]
        movsx   ecx, word ptr [bp+2]
        movzx   dx, bl
        movsx   si, cl
        movsx   eax, ax
        cmp     ax, cx
        setl    al
        setz    byte ptr [bx+0x30]
        setnc   dl
        mov     ax, ds
        mov     [bx+0x40], es
        mov     cx, [bx+0x40]
        mov     fs, cx
        mov     gs, word ptr [bx+0x40]
        mov     dx, fs
        push    ax
        push    0x1234
        push    -5
        push    eax
        push    ds
        push    es
        push    fs
        push    gs
        push    word ptr [bx]
        push    dword ptr [bx]
        pop     dword ptr [bx+0x50]
        pop     word ptr [bx+0x58]
        pop     gs
        pop     fs
        pop     es
        pop     ds
        pop     ecx
        pop     dx
        pop     si
        pop     di
        call    sub1
        call    sub2
        mov     word ptr [bx+0x60], offset sub1
        call    word ptr [bx+0x60]
        mov     ax, offset sub2
        call    ax
        mov     ax, offset jt
        jmp     ax
        mov     si, 0xdead
jt:     mov     word ptr [bx+0x62], offset jt2
        jmp     word ptr [bx+0x62]
        mov     si, 0xbeef
jt2:    mov     ax, 0x55
        push    ax
        push    ax
        call    sub3
        mov     ebx, [bx]
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
sub1:   add     ax, 3
        ret
sub2:   push    bp
        mov     bp, sp
        mov     cx, [bp+2]
        pop     bp
        ret
sub3:   push    bp
        mov     bp, sp
        mov     ax, [bp+4]
        add     ax, [bp+6]
        pop     bp
        ret     4
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
