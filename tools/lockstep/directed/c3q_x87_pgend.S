# Core 3 (quake, C3q3 board trail): a multi-piece x87 memory instruction that ends right at a page boundary whose next
# page's translation is not in the TLB. D2 marks such an instruction serializing (d2_pfm: W restarts after it, so the
# next page is fetched again) - but the table path set U_SER on every micro-op, so the first piece's commit restarted
# at the next instruction and the other pieces were lost: Quake's FSTPT at 10019FA8 (ending at 10019FACh, the next
# code page untranslated) stored one piece of three; the FPU's two other pieces stayed in the result FIFO and the next
# stores (floor()'s FNSTCW) took them - FNSTCW wrote 0000h / 4003h, floor() then loaded CW 0000h (all unmasked):
# the x87 error and IRQ 13. Here: FSTP m80 / m64, FLD m80 / m64, FNSTENV, FNSAVE, FRSTOR each ending at a page end with
# the next page's TLB entry invalidated, then FNSTCW / FNSTSW / results read back.
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set PD, 0x10000
        .set PT, 0x11000
        .text
_start: cli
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
gdtr:   .word   23
        .long   B + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     edi, PD                         # identity map of the first 4 MB
        xor     eax, eax
        mov     ecx, 1024
        rep stosd
        mov     dword ptr [PD], PT + 3
        mov     edi, PT
        mov     eax, 3
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        and     eax, ~0x2E
        mov     cr0, eax
        jmp     2f
2:      xor     eax, eax                        # (CR0's CD / NW: QEMU differs)
        xor     esi, esi
        xor     edi, edi
        xor     ebp, ebp
        mov     dword ptr [0x5400], 0x40400000  # 3.0f
        fninit
        fld1
        fld     dword ptr [0x5400]
        fsave   [0x5200]                        # a valid FRSTOR image (3.0, 1.0)
        mov     ebx, 0
round:  fninit
        fld1
        fld     dword ptr [0x5400]
        fdivp   st(1), st                       # 1/3
        fld     st(0)
        fld     st(0)
        invlpg  [B + 0x3000]
        jmp     s1
r1:     call    chk
        invlpg  [B + 0x4000]
        jmp     s2
r2:     call    chk
        invlpg  [B + 0x5000]
        jmp     s3
r3:     call    chk
        invlpg  [B + 0x6000]
        jmp     s4
r4:     call    chk
        invlpg  [B + 0x7000]
        jmp     s5
r5:     call    chk
        invlpg  [B + 0x8000]
        jmp     s6
r6:     call    chk
        invlpg  [B + 0x9000]
        jmp     s7
r7:     call    chk
        fistp   dword ptr [0x5300]
        add     edi, [0x5300]
        fistp   dword ptr [0x5300]
        add     edi, [0x5300]
        # the stored data
        add     ebp, [0x5000]
        add     ebp, [0x5004]
        movzx   eax, word ptr [0x5008]
        add     ebp, eax
        add     ebp, [0x5010]
        add     ebp, [0x5014]
        movzx   eax, word ptr [0x5100]
        add     ebp, eax
        movzx   eax, word ptr [0x5104]
        and     eax, 0xFDFF
        add     ebp, eax
        movzx   eax, word ptr [0x5108]
        add     ebp, eax
        inc     ebx
        cmp     ebx, 3
        jne     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
chk:    fnstcw  [0x5500]                        # (a store right after: takes a leftover piece if one is there)
        movzx   eax, word ptr [0x5500]
        add     esi, eax
        fnstsw  [0x5504]
        and     word ptr [0x5504], 0xFDFF
        movzx   eax, word ptr [0x5504]
        add     esi, eax
        ret
        .org    0x3000 - 6
s1:     fstp    tbyte ptr [0x5000]              # ends at F3000h
        jmp     r1
        .org    0x4000 - 6
s2:     fst     qword ptr [0x5010]              # ends at F4000h
        jmp     r2
        .org    0x5000 - 6
s3:     fld     tbyte ptr [0x5000]              # ends at F5000h
        jmp     r3
        .org    0x6000 - 6
s4:     fnstenv [0x5100]                        # ends at F6000h
        jmp     r4
        .org    0x7000 - 6
s5:     fld     qword ptr [0x5010]              # ends at F7000h
        jmp     r5
        .org    0x8000 - 7
s6:     fsave   [0x5180]                        # (FWAIT + FNSAVE: 7 bytes) ends at F8000h
        jmp     r6
        .org    0x9000 - 6
s7:     frstor  [0x5200]                        # ends at F9000h
        jmp     r7
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
