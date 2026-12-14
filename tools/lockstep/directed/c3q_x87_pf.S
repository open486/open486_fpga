# Core 3 (quake): x87 loads and stores whose memory operand is on a not-present page (Quake under CWSDPMI: demand
# paging, #PF err 6 all the time) - the store's ABORT and the FPU's state restore (k_cw / flags / top / tags), with
# sticky masked flags (PE) set and masks partly changed; page-crossing m64 / m80 / FNSTENV / FNSAVE images whose second
# page is the absent one; FLDCW / FLDENV / FRSTOR from absent pages. Control / status words and results are summed;
# the stored images are checked. Paging on, identity map; pages 20000h-27000h are made not present every round, the
# #PF handler maps CR2's page.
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
        lgdt    cs:[gdtr]
        lidt    cs:[idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA                      # ljmp 0x08:(B + pm32), 32-bit offset
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # page directory: entry 0 -> PT; PT: identity, present + writable, except 20000h-23000h
        mov     edi, PD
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
        mov     ebx, 0x20
0:      and     dword ptr [PT + ebx * 4], ~1
        inc     ebx
        cmp     ebx, 0x28
        jb      0b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      xor     ebp, ebp
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        mov     eax, cr0
        and     eax, ~0x2E                      # NE, TS, EM, MP clear
        mov     cr0, eax
        mov     word ptr [0x30000], 0x0C7F
        mov     dword ptr [0x30004], 0x40400000
        mov     dword ptr [0x30008], 0
        mov     dword ptr [0x3000C], 0x40080000
        xor     ecx, ecx
round:  push    ecx
        mov     ebx, 0x20                       # pages 20000h-27000h absent again
0:      and     dword ptr [PT + ebx * 4], ~1
        mov     eax, ebx
        shl     eax, 12
        invlpg  [eax]
        inc     ebx
        cmp     ebx, 0x28
        jb      0b
        fninit
        fld1
        fld     dword ptr [0x30004]
        fdivp   st(1), st                       # PE
        fld     st(0)
        test    byte ptr [esp], 1
        jz      1f
        mov     word ptr [0x30010], 0x027F
        fldcw   [0x30010]
1:      fst     dword ptr [0x20000]             # m32 store, absent page
        call    chk
        fstp    qword ptr [0x20FFC]             # crosses into 21000h (absent)
        call    chk
        fld     st(0)
        fstp    tbyte ptr [0x21FFA]             # m80 crossing into 22000h
        call    chk
        fnstcw  [0x22FFF]                       # m16 crossing into 23000h
        call    chk
        fnstenv [0x23FF0]                       # environment crossing into 24000h
        call    chk
        fldcw   [0x30000]
        fnsave  [0x24F90]                       # FNSAVE image crossing into 25000h (then FINIT)
        call    chk
        frstor  [0x24F90]
        call    chk
        mov     ax, [0x30000]
        mov     [0x25FFF], ax                   # (integer store maps 25000h... and 26000h)
        fldcw   [0x25FFF]                       # (crosses into 26000h)
        call    chk
        fld     dword ptr [0x27000]             # load from an absent page
        call    chk
        fistp   dword ptr [0x30100]
        add     edi, [0x30100]
        fistp   dword ptr [0x30100]
        add     edi, [0x30100]
        # the stored data
        mov     ebx, 0x20000
        mov     eax, [ebx]
        add     edi, eax
        mov     eax, [0x20FFC]
        add     edi, eax
        mov     eax, [0x21000]
        add     edi, eax
        mov     eax, [0x21FFA]
        add     edi, eax
        mov     eax, [0x21FFE]
        add     edi, eax
        movzx   eax, word ptr [0x22002]
        add     edi, eax
        movzx   eax, word ptr [0x22FFF]
        add     edi, eax
        movzx   eax, word ptr [0x23FF0]
        add     edi, eax
        movzx   eax, word ptr [0x23FF4]
        and     eax, 0xFDFF
        add     edi, eax
        movzx   eax, word ptr [0x23FF8]
        add     edi, eax
        movzx   eax, word ptr [0x24F90]
        add     edi, eax
        movzx   eax, word ptr [0x24F94]
        and     eax, 0xFDFF
        add     edi, eax
        pop     ecx
        inc     ecx
        cmp     ecx, 4
        jne     round
        jmp     9f
chk:    fnstcw  [0x30020]
        movzx   eax, word ptr [0x30020]
        add     esi, eax
        fnstsw  [0x30024]
        and     word ptr [0x30024], 0xFDFF
        movzx   eax, word ptr [0x30024]
        add     esi, eax
        ret
9:      mov     ebx, edx
        mov     ecx, ebp
        # back to real mode
        mov     eax, cr0
        and     eax, 0x7FFFFFFF
        mov     cr0, eax
        .byte   0xEA
        .long   rm16
        .word   0x30
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 4f
4:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .code32
        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF              # 30 code16, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
        .quad   0x00CF92024000FFFF              # 40 data32, base 24000h
gdt_end:
        .org    0x8200                          # the IDT: 08 #DF, 0E #PF
idt:    .org    idt + 8 * 8
        .word   0x9200, 0x08, 0x8E00, 0x000F
        .org    idt + 14 * 8
        .word   0x9000, 0x08, 0x8E00, 0x000F
idt_end:
        .org    0x8500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0x8100
idtr:   .word   idt_end - idt - 1
        .long   B + 0x8200
        .org    0x9000                          # #PF: map CR2's page, count, retry
pf:     push    eax
        mov     eax, cr2
        shr     eax, 12
        or      dword ptr [PT + eax * 4], 1
        shl     eax, 12
        invlpg  [eax]
        add     ebp, esi
        add     ebp, edi
        add     ebp, ecx
        add     edx, 0x01000000
        pop     eax
        add     esp, 4                          # the error code
        iretd
        .org    0x9200                          # #DF (wrong): stop here
df:     mov     ecx, 0xDFDFDFDF
        jmp     df
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
