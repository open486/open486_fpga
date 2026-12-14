# Core 3 (quake): the BTB prefix alias (fa6c249) the way Quake / CWSDPMI meets it. CWSDPMI runs the DJGPP client at
# linear base 10000000h (paged) and reflects every interrupt to real-mode code in low memory: low linear addresses
# train the BTB (tag = linear bits 22:10, set = bits 9:4), and the client's code at 10000000h + the same offset hits
# those entries. Here a taken jz ending at linear 2849h (target 289Ch) is trained; the "client" routine at 10002840h
# (paged: physical 202840h) is DJGPP's modfl idiom - fnstcw / fwait / mov ax, [ebp-4] (66h prefix AT 10002849h) /
# or ax, 0C00h / mov [ebp-2], ax / fldcw / fld / frndint / fldcw / fistp - so the alias marks the 66h prefix. Before
# the fix D2 restarted at 289Bh (target - prefixes) in low memory (here: mov eax, 2; ret - a wrong result, the x87
# stack left with an extra value). The routines alternate (train, client, train, ...) with a different value each round.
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
        mov     fs, ax
        mov     ss, ax
        mov     esp, 0x7000
        # page tables: PD 90000h; PT0 91000h identity 0-4 MB; PT1 92000h: linear 10000000h + 4K * i -> 200000h + 4K * i
        mov     edi, 0x90000
        mov     ecx, 3 * 1024
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x90000], 0x91003
        mov     dword ptr [0x90000 + 0x40 * 4], 0x92003
        mov     edi, 0x91000
        mov     eax, 0x003
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     1b
        mov     edi, 0x92000
        mov     eax, 0x200003
        mov     ecx, 16
1:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     1b
        mov     eax, 0x90000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000022                 # PG, NE, MP
        and     eax, ~0x0C                      # TS, EM clear
        mov     cr0, eax
        jmp     2f
2:      fninit
        # training code ("real-mode DOS") at 2845h: 39 C0 (cmp eax, eax); 90; 74 52 (jz 289Ch, last byte at 2849h);
        # 289Ch: EB 02; 28A0h: C3
        mov     dword ptr [0x2845], 0x7490C039
        mov     byte ptr [0x2849], 0x52
        mov     word ptr [0x289C], 0x02EB
        mov     byte ptr [0x28A0], 0xC3
        # client at 10002840h (the modfl idiom; 66h prefix at 10002849h)
        mov     edi, 0x10002840
        mov     esi, offset client_img + 0xF0000
        mov     ecx, client_end - client_img
        rep     movsb
        # data: [10003000h + 8 * i] doubles, [10003F00h] the control-word slots
        mov     edi, 0x10003000
        mov     esi, offset vals + 0xF0000
        mov     ecx, vals_end - vals
        rep     movsb
        mov     ebp, 0x10003F00
        xor     ebx, ebx
        xor     edx, edx
        mov     ecx, 8
1:      push    ecx
        mov     eax, 0x2845
        call    eax                             # train (each round: the entry stays hot)
        mov     eax, 0x2845
        call    eax
        mov     esi, 0x10003000
        lea     esi, [esi + ecx * 8 - 8]
        mov     edi, 0x10003100
        mov     eax, 0x10002840
        call    eax
        add     ebx, eax
        fnstsw  ax
        movzx   eax, ax
        add     edx, eax                        # (the x87 TOP: an extra value left on the stack shows here)
        pop     ecx
        cmp     ecx, 5
        jne     3f
        # from round 4 on the wrong path is different code: 289Bh: 90; B8 02 00 00 00 (mov eax, 2); C3
        mov     dword ptr [0x289B], 0x0002B890
        mov     dword ptr [0x289F], 0xC30000
3:      dec     ecx
        jnz     1b
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

client_img:                                     # at 10002840h
        fnstcw  [ebp - 4]                       # 2840 D9 7D FC
        fwait                                   # 2843 9B
        nop                                     # 2844
        nop
        nop
        nop
        nop                                     # 2848
        mov     ax, [ebp - 4]                   # 2849 66 8B 45 FC
        or      ax, 0x0C00                      # 284D 66 0D 00 0C
        mov     [ebp - 2], ax                   # 2851 66 89 45 FE
        fldcw   [ebp - 2]
        fld     qword ptr [esi]
        frndint
        fldcw   [ebp - 4]
        fistp   dword ptr [edi]
        mov     eax, [edi]
        ret
client_end:
        .p2align 3
vals:   .double 1.06, -2.5, 3.75, 1234.999, -0.5, 7.0, 99.99, 0.06
vals_end:
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
