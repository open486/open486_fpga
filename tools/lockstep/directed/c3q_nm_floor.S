# Core 3 (quake): the exact sequence before C3g1's Quake hang. CR0.NE = 0 (CWSDPMI); TS set (CWSDPMI's task switch
# back into the client); Quake 10019FB1h: fnstcw [esp+24h]; mov edx, [esp+24h]; mov dh, 0Ch; mov [esp+20h], edx;
# fldcw [esp+20h] -> #NM -> CWSDPMI's handler (a 386 interrupt gate into 16-bit ring-0 code: push eax; mov eax, cr0;
# and al, F3h; mov cr0, eax; pop eax; iretd) -> fldcw again; fistl; pop; fldcw [esp+24h]; fmul; fldt; fsubp; fstpl
# the argument; call floor() (push ebp; mov ebp, esp; sub esp, 8; fnstcw [ebp-4]; FWAIT; mov ax, [ebp-4]; and / or;
# fldcw; fldl; frndint; fldcw; ret). Rounds with all exceptions masked (FWAIT must go on: the FPU is not left busy),
# then rounds with the precision exception unmasked (ES pending at the FWAIT: before the fix core 3 stalled there for
# ever - it is the board's state: IRQ 13 first, then the FWAIT never ends). Interrupts off (IRQ 13 not delivered).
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
        fninit
        xor     edi, edi
        xor     esi, esi                        # round
round:  fninit
        mov     ax, 0x007F                      # Quake: single precision, all masked
        cmp     esi, 4
        jb      1f
        mov     ax, 0x005F                      # rounds 4-7: PM unmasked
1:      mov     [0x5000], ax
        fldcw   [0x5000]
        mov     esp, 0x6F00
        fld     dword ptr [B + vals + esi * 4]
        fld     st(0)
        fld1
        fld     dword ptr [B + three]
        fdivp   st(1), st                       # inexact: PE (unmasked in rounds 4-7: ES)
        fstp    tbyte ptr [esp + 0x14]
        mov     eax, cr0
        or      al, 0x08                        # TS (the task switch back into the client)
        mov     cr0, eax
        fnstcw  [esp + 0x24]                    # 10019FB1h (#NM here: the first x87 instruction after TS)
        mov     edx, [esp + 0x24]
        mov     dh, 0x0C
        mov     [esp + 0x20], edx
        mov     eax, cr0
        or      al, 0x08                        # TS again: the #NM lands on the FLDCW as on the board
        mov     cr0, eax
        fldcw   [esp + 0x20]                    # 10019FBFh: #NM
        sub     esp, 4
        fist    dword ptr [esp]
        pop     eax
        add     edi, eax
        fldcw   [esp + 0x24]
        fmul    dword ptr [B + three]
        fld     tbyte ptr [esp + 0x14]
        fsubp   st(1), st
        sub     esp, 8
        fstp    qword ptr [esp]
        call    floor                           # 10019FE2h
        add     esp, 8
        sub     esp, 4
        fistp   dword ptr [esp]
        pop     eax
        add     edi, eax
        fstp    st(0)
        fnclex
        inc     esi
        cmp     esi, 8
        jne     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
floor:  push    ebp                             # DJGPP floor() (1004ED68h)
        mov     ebp, esp
        sub     esp, 8
        fnstcw  [ebp - 4]
        fwait                                   # 1004ED71h
        mov     ax, [ebp - 4]
        and     ax, 0xF3FF
        or      ax, 0x0400
        mov     [ebp - 2], ax
        .byte   0x66
        fldcw   [ebp - 2]
        fld     qword ptr [ebp + 8]
        frndint
        .byte   0x66
        fldcw   [ebp - 4]
        mov     esp, ebp
        pop     ebp
        ret
        .p2align 2
three:  .float  3.0
vals:   .float  2.5, -7.25, 100.75, -0.4, 3.6, -1234.5, 0.75, -2.2
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
