# Directed lockstep test (core 2, C6 MOVS change, 20 Nov 2026): REP MOVS / MOVS / LODS / STOS / CMPS whose stores or
# loads fault on not-present pages, and back-to-back store -> load pairs (same and other addresses, line-crossing
# stores, 16-bit addressing). C6 steps ESI with MOVS's load and puts it back from a checkpoint when the store faults;
# loads may go ahead of a store in W. ESI / EDI / ECX at every fault (the handler sums them) and the copied data
# must match a 486.
# Paging on, identity map of the first 4 MB; pages 20000h-27000h start not present; the #PF handler maps CR2's page
# and adds ESI + EDI + ECX into EBP (counted per fault in EDX's top byte).
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_movs_pf.S real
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
        cld
        # source data at 30000h: a pattern
        mov     edi, 0x30000
        mov     eax, 0x01020304
        mov     ecx, 0x1000
5:      stosd
        add     eax, 0x11111111
        loop    5b
        # 1. REP MOVSD into a not-present page: the first store faults (element 0), then one in the middle
        mov     esi, 0x30000
        mov     edi, 0x20000
        mov     ecx, 0x500                      # 0x1400 bytes: crosses into 21000h (also not present)
        rep movsd
        add     ebp, esi
        add     ebp, edi
        # 2. REP MOVSB unaligned, crossing pages, into not-present 22FFDh..
        mov     esi, 0x30003
        mov     edi, 0x22FF0
        mov     ecx, 0x31
        rep movsb
        add     ebp, edi
        # 3. REP MOVSD from a not-present page (the load faults; ESI must not move)
        mov     esi, 0x23FF8
        mov     edi, 0x31000
        mov     ecx, 8
        rep movsd
        add     ebp, esi
        # 4. MOVSW with 16-bit addressing (SI / DI wrap) into a not-present page
        mov     esi, 0x0FFFE
        mov     edi, 0x0
        push    es
        mov     ax, 0x40                        # data32, base 24000h (not present)
        mov     es, ax
        .byte   0x67, 0x66
        movsw
        .byte   0x67, 0x66
        movsw
        pop     es
        add     ebp, esi
        add     ebp, edi
        # 5. store -> load pairs: same address, other address same page offset, line-crossing store
        mov     ebx, 0x32000
        mov     dword ptr [ebx], 0x11223344
        mov     eax, [ebx]
        mov     dword ptr [ebx + 0x1000], 0x55667788
        mov     ecx, [ebx]
        mov     dword ptr [ebx + 0x0E], 0xAABBCCDD
        mov     esi, [ebx + 0x10]
        mov     word ptr [ebx + 0x3F], 0xEEFF
        mov     edi, [ebx + 0x3C]
        push    0x12345678
        pop     edx
        add     ebp, eax
        add     ebp, ecx
        add     ebp, esi
        add     ebp, edi
        add     ebp, edx
        # 6. LODSD / STOSD / CMPSD across not-present pages
        mov     esi, 0x25FFC
        lodsd
        lodsd
        mov     edi, 0x26FFC
        stosd
        stosd
        mov     esi, 0x30000
        mov     edi, 0x20000
        mov     ecx, 0x10
        repe cmpsd
        add     ebp, esi
        add     ebp, edi
        add     ebp, ecx
        # checksums of what was copied
        mov     esi, 0x20000
        xor     eax, eax
        mov     ecx, 0x1400 / 4
6:      add     eax, [esi]
        rol     eax, 1
        add     esi, 4
        loop    6b
        mov     esi, 0x22FF0
        mov     ecx, 0x34 / 4
7:      add     eax, [esi]
        rol     eax, 1
        add     esi, 4
        loop    7b
        mov     ebx, [0x31000]
        mov     ecx, [0x3101C]
        mov     esi, [0x24000]
        mov     edi, [0x27000]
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
