# Directed lockstep test (CPU586, pentium_spec.md 7.2): CMPXCHG8B m64 (0F C7 /1) in flat 32-bit protected mode, no
# paging. Equal and unequal (low half, high half, both); the other flags kept (CF PF AF SF OF set, then clear); the
# 67 prefix (16-bit addressing), LOCK; addressing forms (base, base + index *
# scale + displacement, an absolute address, SS / ES overrides); unaligned operands and every offset FF8h-FFFh of a
# page (the two dwords in two pages). #UD: the register form (with and without LOCK), /0 and /2-/7. The results go to
# registers: EDX:EAX, ZF (and the rest of EFLAGS by PUSHFD), the operand read back. The page-crossing faults (paging,
# not present / read-only / supervisor) and the 66 prefix (QEMU: #UD) are in the self-checking p5_cx8s.S.
# lockstep-cpu: 586
# tools/lockstep/run.sh tools/lockstep/directed/p5_cx8.S pm32
        .intel_syntax noprefix
        .code16
        .set B, 0xF0000
        .set IDT, 0x3000
        .set RECOVER, 0x6F0
        .set M, 0x10000                         # the operands
        .set M16, 0x8000                        # (67: below 64 KB)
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
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, IDT                        # the IDT: a stub per vector
        mov     ecx, 256
        mov     eax, OFFSET B + stubs
1:      mov     [edi], ax
        mov     word ptr [edi + 2], 0x08
        mov     word ptr [edi + 4], 0x8E00
        mov     edx, eax
        shr     edx, 16
        mov     [edi + 6], dx
        add     eax, 16
        add     edi, 8
        dec     ecx
        jnz     1b
        lidt    [B + idtr]
        mov     dword ptr [RECOVER], 0

        # ---- equal / unequal, flags kept: each case with the arithmetic flags set, then clear
        mov     ebp, 0x8D7                      # OF SF AF PF CF set (ZF set too: must follow the compare)
        call    cases
        mov     ebp, 0x002
        call    cases

        # ---- LOCK (the 66 prefix is ignored on our core, as on a Pentium, but QEMU raises #UD for it: p5_cx8s.S)
        call    fill
        mov     eax, 0x11111111
        mov     edx, 0x22222222
        lock cmpxchg8b qword ptr [ebx]
        call    rd
        mov     eax, 0x55555555                 # (not equal)
        lock cmpxchg8b qword ptr [ebx]
        call    rd

        # ---- addressing forms
        call    fill
        mov     esi, M - 0x40
        mov     edi, 0x10
        mov     eax, 0x11111111
        mov     edx, 0x22222222
        cmpxchg8b qword ptr [esi + edi * 4]     # base + index * 4
        call    rd
        mov     eax, 0x33333333
        mov     edx, 0x44444444
        mov     ecx, 0x66666666
        mov     esi, M - 0x40                   # (rd changed ESI / EDI)
        mov     edi, 0x10
        cmpxchg8b qword ptr [esi + edi * 2 + 0x20]
        call    rd
        mov     ecx, 0x77777777
        cmpxchg8b qword ptr ds:[M]              # an absolute address
        call    rd
        mov     ecx, 0x12345678
        cmpxchg8b qword ptr es:[ebx]            # segment overrides
        call    rd
        mov     ebp, esp
        mov     esp, M + 0x100
        mov     dword ptr [M + 0x100], 0xAAAA5555
        mov     dword ptr [M + 0x104], 0x5555AAAA
        mov     eax, 0xAAAA5555
        mov     edx, 0x5555AAAA
        cmpxchg8b qword ptr [esp]               # (SS by the base)
        mov     esi, [M + 0x100]
        mov     edi, [M + 0x104]
        mov     esp, ebp

        # ---- 67: 16-bit addressing
        mov     dword ptr [M16], 0x01020304
        mov     dword ptr [M16 + 4], 0x05060708
        mov     ebx, 0x7000
        mov     esi, 0x0F00
        mov     eax, 0x01020304
        mov     edx, 0x05060708
        mov     ecx, 0x0A0B0C0D
        mov     ebp, 0x90909090
        addr16 cmpxchg8b qword ptr [bx + si + 0x100]
        mov     esi, [M16]
        mov     edi, [M16 + 4]
        mov     esi, 0x0F00
        mov     eax, 0x01020304
        addr16 cmpxchg8b qword ptr [bx + si + 0x100]     # (not equal now)
        mov     esi, [M16]
        mov     edi, [M16 + 4]
        mov     ebx, 0x8000
        addr16 cmpxchg8b qword ptr [bx]
        mov     esi, [M16]

        # ---- unaligned, and every offset FF8h-FFFh of a page (the two dwords in two pages)
        mov     ebx, M + 0x203
        call    one
        mov     ebx, M + 0xFF8
2:      call    one
        inc     ebx
        cmp     ebx, M + 0x1000
        jb      2b

        # ---- #UD: register form, LOCK on it, /0 and /2-/7 (memory forms)
        mov     ebx, M
        mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0xC8                # cmpxchg8b eax
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0xF0, 0x0F, 0xC7, 0xCB          # lock cmpxchg8b ebx
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x03                # /0 [ebx]
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x13                # /2
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x1B                # /3
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x23                # /4
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x2B                # /5
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x33                # /6
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0x0F, 0xC7, 0x3B                # /7
3:      mov     dword ptr [RECOVER], OFFSET B + 3f
        .byte   0xF0, 0x0F, 0xC7, 0x03          # lock /0
3:      mov     dword ptr [RECOVER], 0
        mov     eax, [M]                        # (memory untouched by all of them)
        mov     edx, [M + 4]
        mov     al, 0xEE
        out     0x80, al
done:   hlt
        jmp     done

# the operand at EBX: 11111111 22222222
fill:   mov     ebx, M
        mov     dword ptr [ebx], 0x11111111
        mov     dword ptr [ebx + 4], 0x22222222
        ret
# the operand back into ESI / EDI, EFLAGS into EBP
rd:     pushfd
        pop     ebp
        mov     esi, [ebx]
        mov     edi, [ebx + 4]
        ret
# EFLAGS (EBP) then CMPXCHG8B [EBX]: equal; low differs; high differs; both differ
cases:  call    fill
        mov     ecx, 0x44444444
        mov     eax, 0x11111111
        mov     edx, 0x22222222
        push    ebp
        popfd
        push    ebx
        mov     ebx, 0x33333333
        mov     edi, [esp]
        cmpxchg8b qword ptr [edi]               # equal: ZF, m64 <- ECX:EBX
        pop     ebx
        call    rd
        call    fill
        mov     eax, 0x11111110                 # low differs: m64 kept (written back), EDX:EAX <- m64
        mov     edx, 0x22222222
        push    dword ptr [esp + 4]
        popfd
        cmpxchg8b qword ptr [ebx]
        call    rd
        mov     eax, 0x11111111
        mov     edx, 0xA2222222                 # high differs
        push    dword ptr [esp + 4]
        popfd
        cmpxchg8b qword ptr [ebx]
        call    rd
        not     eax                             # both differ
        not     edx
        push    dword ptr [esp + 4]
        popfd
        cmpxchg8b qword ptr [ebx]
        call    rd
        mov     ebp, [esp + 4]
        ret
# at EBX: unequal, then equal (EDX:EAX from the first)
one:    mov     dword ptr [ebx], 0x89ABCDEF
        mov     dword ptr [ebx + 4], 0x01234567
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 0xFEDCBA98
        push    ebx
        cmpxchg8b qword ptr [ebx]
        pop     ebx
        mov     esi, ebx
        mov     ebx, 0x76543210
        cmpxchg8b qword ptr [esi]
        mov     ebx, esi
        call    rd
        ret

# the exception stubs (16 bytes each): EAX = the vector, EBP = the error code, back to the recovery address
        .p2align 4
stubs:
        .irp    v, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        .if     (\v == 8) || ((\v >= 10) && (\v <= 14)) || (\v == 17)
        .else
        push    0
        .endif
        push    \v
        jmp     xh
        .p2align 4
        .endr
        .rept   224
        push    0
        push    0xFF
        jmp     xh
        .p2align 4
        .endr
xh:     pop     eax                             # the vector
        pop     ebp                             # the error code
        mov     ecx, ss:[RECOVER]
        test    ecx, ecx
        jz      unexp
        mov     dword ptr ss:[RECOVER], 0
        mov     [esp], ecx
        iretd
unexp:  mov     al, 0xBF
        out     0x80, al
4:      hlt
        jmp     4b

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
idtr:   .word   256 * 8 - 1
        .long   IDT
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
