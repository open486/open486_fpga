# Core 2 board bug (19 Nov 2026): Windows' VMM leaves an exception with
#   pop gs; pop fs; pop es; pop ds; popad; add esp, 4; iretd
# and on the board the IRETD sometimes found the stack 4 bytes low (the ADD ESP,4 after POPAD lost):
# a ring-0 #GP at VMM+444 / bad return addresses. This runs that exit (and variants: ADD/SUB/LEA/MOV on
# ESP, PUSH/POP right after POPAD / POP r32 / POP sreg) many times with the stack lines in and out of the
# cache (a 32 KB walk between rounds evicts them). Real mode, 32-bit registers.
        .intel_syntax noprefix
        .code16
        .text
_start:
        cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ax, 0x1000
        mov     ds, ax
        mov     es, ax
        mov     word ptr ss:[0x0400], offset back    # IRET target (IVT is not used: no interrupts)
        mov     bp, 40                  # rounds
round:
        push    bp                      # (the round count, below the frame)
        # build the frame VMM's exit pops: IRET frame, error code, 8 GPRs, ds es fs gs
        pushf
        push    cs
        push    offset back
        push    dword ptr 4             # "error code"
        mov     eax, 0x11111111
        mov     ecx, 0x22222222
        mov     edx, 0x33333333
        mov     ebx, 0x44444444
        mov     esi, 0x66666666
        mov     edi, 0x77777777
        mov     bp, 0x5555
        pushad
        push    ds
        push    es
        push    fs
        push    gs
        mov     bp, sp
        test    word ptr ss:[bp + 8 + 32 + 4 + 6], 1
        jz      1f
        # evict: walk 32 KB at 1000:0000 (reads), so the pops miss
        push    si
        xor     si, si
        mov     cx, 0x2000
2:      mov     eax, [si]
        add     si, 4
        loop    2b
        pop     si
1:      mov     cx, sp
        mov     cx, ss:[esp + 8 + 32 + 4 + 6]   # the round count (below sregs, GPRs, error code, frame)
        and     cx, 3
        cmp     cx, 0
        je      v0
        cmp     cx, 1
        je      v1
        cmp     cx, 2
        je      v2
        jmp     v3
v0:     pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        add     esp, 4
        iret
v1:     pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        lea     esp, [esp + 4]
        iret
v2:     pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        pop     eax                     # (the error code)
        iret
v3:     pop     gs
        pop     fs
        pop     es
        pop     ds
        popad
        add     sp, 4
        mov     eax, esp
        iret
back:   pop     bp
        dec     bp
        jnz     round
        mov     eax, esp
done:   hlt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
