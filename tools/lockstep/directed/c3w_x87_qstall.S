# Core 3 (stallw): the Quake timedemo hard stall on C3w5 at QUAKE.EXE 2F618 (fmul dword [edx+0B48C0h]) and the
# C3q5 one at 19DF2 (fmul dword [edx]): x87 load-op instructions right after FILD m32 / FST m32 / FXCH, CR0.NE = 0
# (Quake under CWSDPMI: CR0 = 80000011h). The sequences as QUAKE.EXE has them, in loops (data: small floats).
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
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   0xF0000 + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     eax, cr0
        and     eax, 0xFFFFFFDF                 # NE = 0, as CWSDPMI
        or      eax, 0x10
        mov     cr0, eax
        fninit
        mov     ebp, 0x30000
        mov     esi, 0x40000
        mov     ecx, 64
3:      mov     eax, ecx
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        fstp    dword ptr [esi+ecx*4-4]
        mov     word ptr [ebp+ecx*2-2], cx
        dec     ecx
        jnz     3b
        mov     ebx, 400
4:      mov     edx, ebx
        and     edx, 0x1C
        mov     ecx, 0x31000
        mov     eax, 5
        # QUAKE.EXE 2F5F3: movsx eax, word [ebp+eax*2+8]; push eax; fild dword [esp]; add esp, 4; fst dword [esp+2Ch]
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        fst     dword ptr [esp-0x40]
        mov     eax, 6
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        fst     dword ptr [esp-0x3C]
        mov     eax, 7
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        fst     dword ptr [esp-0x38]
        fxch    st(2)
        fmul    dword ptr [edx+esi]
        fxch    st(1)
        fmul    dword ptr [esi+edx+4]
        faddp   st(1), st
        fxch    st(1)
        fmul    dword ptr [esi+edx+8]
        faddp   st(1), st
        fld     dword ptr [esi+edx+12]
        fsubrp  st(1), st
        fstp    dword ptr [ecx+ebx*4]
        # QUAKE.EXE 19DE9: fadd dword [eax+0Ch]; fstp dword [ecx+0Ch]; fld dword [eax+10h]; fmul dword [edx]; ...
        lea     eax, [esi+edx]
        lea     edx, [esi+0x40]
        fld     dword ptr [eax]
        fadd    dword ptr [eax+12]
        fstp    dword ptr [ecx+12]
        fld     dword ptr [eax+16]
        fmul    dword ptr [edx]
        fld     dword ptr [eax+20]
        fmul    dword ptr [edx+16]
        faddp   st(1), st
        fld     dword ptr [eax+24]
        fmul    dword ptr [edx+32]
        faddp   st(1), st
        fstp    dword ptr [ecx+16]
        mov     edi, [ecx+16]
        add     edi, [ecx+ebx*4]
        dec     ebx
        jnz     4b
        fnstsw  ax
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
