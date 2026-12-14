# Core 2, chunk C1 acceptance (real mode): register / immediate ALU, MOV, LEA, INC/DEC, TEST,
# XCHG, CBW/CWD, flag ops, JMP / Jcc near (taken and not), JMP far, OUT, HLT. No memory, no stack.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start:
        cli
        cld
        mov     eax, 0x12345678
        mov     ebx, 0x9abcdef0
        mov     ecx, 7
        mov     edx, 0xffff0001
        mov     esi, 0x00010002
        mov     edi, 0x80000000
        mov     ebp, 0x7fffffff
        add     eax, ebx
        adc     ecx, edx
        sub     ebx, esi
        sbb     dx, si
        and     ax, 0x0ff0
        or      bl, ah
        xor     cl, dh
        cmp     edi, ebp
        add     ebp, 1
        inc     ax
        dec     ecx
        inc     bh
        test    eax, ebx
        test    al, 0x80
        add     esi, -5
        sub     di, 0x1234
        and     edx, 0xfff0
        cmp     bx, 0x55
        mov     al, 0x7f
        mov     ah, al
        mov     bx, ax
        mov     ecx, ebx
        xchg    eax, edx
        xchg    bl, ch
        xchg    si, di
        nop
        cbw
        cwde
        cdq
        cwd
        mov     al, 0x80
        cbw
        lea     si, [bx+si+0x12]
        lea     di, [bp+di-4]
        lea     eax, [ebx+ecx*4+0x100]
        lea     edx, [esi*2+eax]
        lea     cx, [bx]
        stc
        cmc
        clc
        std
        cld
        mov     cx, 5
1:      add     ax, cx
        dec     cx
        jnz     1b
        cmp     ax, bx
        jl      2f
        jmp     3f
2:      mov     dx, 1
3:      mov     ebx, 0xfffffffe
        add     ebx, 3
        jc      4f
        mov     si, 0xdead
4:      jo      5f
        jno     5f
        mov     di, 0xbeef
5:      cmp     ebx, 1
        jbe     6f
        mov     bp, 0x1111
6:      js      7f
        jp      7f
        mov     bp, 0x2222
7:      mov     eax, 0x7ffffff0
        add     eax, 0x20
        jg      8f
        jle     8f
8:      jmp     far_target_ptr
far_back:
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
far_target_ptr:
        ljmp    0xF000, far_back
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
