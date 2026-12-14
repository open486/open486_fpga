# Core 3 (stallw): the Quake timedemo hard stall on C3w5 (QUAKE.EXE 2F618, fmul dword [edx+0B48C0h] never
# committed; W waited, no restart). Just before it: #NM on 2F6BB `fstp st(0)` (CWSDPMI sets TS; its handler clears TS
# and IRETs), then FILD m32 / FST m32 / FXCH / FMUL m32. The loop sets TS at one of four places (iteration & 3) so the
# #NM lands on FSTP st(0), FILD, FST or FMUL; CR0.NE = 0 as under CWSDPMI. Paging on, the TLB emptied each iteration.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0x00009A0F0000FFFF              # 18 code16, base F0000h (CWSDPMI's ring-0 code)
gdtr:   .word   31
        .long   B + gdt
idtr:   .word   0x7FF
        .long   0x1000
        # CWSDPMI's #NM handler (CWSDPMI.EXE image 40A3h)
nmh:    push    eax
        mov     eax, cr0
        and     al, 0xF3
        mov     cr0, eax
        pop     eax
        iretd
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # IDT at 1000h: vector 7 -> 0018:nmh, 386 interrupt gate
        mov     edi, 0x1000
        mov     ecx, 0x200
        xor     eax, eax
        rep     stosd
        mov     eax, OFFSET nmh
        or      eax, 0x00180000
        mov     [0x1000 + 7 * 8], eax
        mov     dword ptr [0x1000 + 7 * 8 + 4], 0x00008E00
        lidt    [B + idtr]
        mov     eax, cr0
        and     eax, ~0x2E                      # NE, TS, EM, MP clear
        mov     cr0, eax
        # paging on (identity, 0-4 MB): the board's loads after #NM took TLB-miss walks (load-walk restarts)
        mov     edi, 0x20000
        mov     ecx, 2048
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21007
        mov     edi, 0x21000
        mov     eax, 7
        mov     ecx, 1024
6:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     6b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     7f
7:
        fninit
        mov     ebp, 0x30000
        mov     esi, 0x40000
        mov     ecx, 64
3:      mov     [0x5000], ecx
        fild    dword ptr [0x5000]
        fstp    dword ptr [esi+ecx*4-4]
        mov     word ptr [ebp+ecx*2-2], cx
        dec     ecx
        jnz     3b
        xor     edi, edi
        mov     ebx, 300
4:      mov     edx, ebx
        and     edx, 0x1C
        mov     eax, cr3                        # every iteration: an empty TLB (walks on the x87 loads)
        mov     cr3, eax
        mov     ecx, ebx
        and     ecx, 3
        fld1
        cmp     ecx, 0
        jne     5f
        call    setts
5:      fstp    st(0)                           # 2F6BB
        mov     eax, 5
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        cmp     ecx, 1
        jne     5f
        call    setts
5:      fild    dword ptr [esp]
        add     esp, 4
        fst     dword ptr [esp-0x40]
        mov     eax, 6
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        cmp     ecx, 2
        jne     5f
        call    setts
5:      fst     dword ptr [esp-0x3C]
        mov     eax, 7
        movsx   eax, word ptr [ebp+eax*2+8]
        push    eax
        fild    dword ptr [esp]
        add     esp, 4
        fst     dword ptr [esp-0x38]
        fxch    st(2)
        cmp     ecx, 3
        jne     5f
        call    setts
5:      fmul    dword ptr [edx+esi]             # 2F618
        fxch    st(1)
        fmul    dword ptr [esi+edx+4]
        faddp   st(1), st
        fxch    st(1)
        fmul    dword ptr [esi+edx+8]
        faddp   st(1), st
        fld     dword ptr [esi+edx+12]
        fsubrp  st(1), st
        fnstsw  ax
        and     eax, 0x3FFF                     # (no stack fault: one value left; C3 / ES not set)
        add     edi, eax
        fstp    dword ptr [0x31000+ebx*4]
        add     edi, [0x31000+ebx*4]
        dec     ebx
        jnz     4b
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
setts:  push    eax
        mov     eax, cr0
        or      al, 0x08
        mov     cr0, eax
        pop     eax
        ret
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
