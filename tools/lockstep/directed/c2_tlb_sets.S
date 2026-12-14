# Directed lockstep test (TLB organisation, 21 Nov 2026): many pages in ONE TLB set, so the set's 4 ways are
# replaced again and again (the lockstep random modes map 16 pages that land in 16 different sets and never
# replace an entry), plus everything that must make a stale entry disappear: INVLPG, a CR3 write (flush-all)
# followed by a fill of another page of the same set, a write to a clean entry (the D bit walk), A / D bits
# cleared by software and set again by the walk, a not-present page mapped by the #PF handler. All of it is
# coherent (every PTE change is followed by INVLPG or a CR3 write), so a 486 and QEMU agree.
# Paging on; PD[0] -> PT0: identity map of the first 4 MB; PD[1] -> PT1: linear 400000h + n * 10000h (n = 0..31,
# all with linear[15:12] = 0, i.e. TLB set 0 in cpu_tlb) -> frame 50000h + n * 1000h, whose first dword is n * 1111h.
# EBP accumulates a checksum (values read, A / D bits), EDX counts #PFs.
# Run: tools/lockstep/run.sh tools/lockstep/directed/c2_tlb_sets.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set PD, 0x10000
        .set PT, 0x11000
        .set PT1, 0x12000
        .set LIN, 0x400000
        .set FR, 0x50000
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
        mov     edi, PD
        xor     eax, eax
        mov     ecx, 2048                       # PD and PT (PT1 below)
        rep stosd
        mov     edi, PT1
        mov     ecx, 1024
        rep stosd
        mov     dword ptr [PD], PT + 3
        mov     dword ptr [PD + 4], PT1 + 3
        mov     edi, PT
        mov     eax, 3
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        # PT1: page n at index n * 16 -> frame FR + n * 1000h; frames hold n * 1111h
        xor     ebx, ebx
0:      mov     eax, ebx
        shl     eax, 12
        add     eax, FR
        mov     ecx, ebx
        imul    ecx, ecx, 0x1111
        mov     [eax], ecx
        mov     [eax + 4], ecx
        or      eax, 3
        mov     ecx, ebx
        shl     ecx, 4
        mov     [PT1 + ecx * 4], eax
        inc     ebx
        cmp     ebx, 32
        jb      0b
        and     dword ptr [PT1 + 30 * 16 * 4], ~1    # page 30 starts not present
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000                 # PG, WP
        mov     cr0, eax
        jmp     2f
2:      xor     ebp, ebp
        xor     edx, edx
        # 1. reads of pages 0..15, forwards then backwards, twice (16 tags in a 4-way set: constant replacement)
        mov     esi, 2
3:      xor     ebx, ebx
4:      mov     eax, ebx
        shl     eax, 16
        add     ebp, [LIN + eax]
        rol     ebp, 3
        inc     ebx
        cmp     ebx, 16
        jb      4b
5:      dec     ebx
        mov     eax, ebx
        shl     eax, 16
        add     ebp, [LIN + eax + 4]
        rol     ebp, 5
        test    ebx, ebx
        jnz     5b
        dec     esi
        jnz     3b
        # 2. a small working set (3 pages) re-read often, with one other page in between (should mostly hit)
        mov     ecx, 40
6:      add     ebp, [LIN + 0x10000]
        add     ebp, [LIN + 0x20000]
        add     ebp, [LIN + 0x30000]
        mov     eax, ecx
        and     eax, 7
        add     eax, 8
        shl     eax, 16
        add     ebp, [LIN + eax]
        rol     ebp, 1
        loop    6b
        # 3. writes to pages that are in the TLB clean (read before): the write walks again to set D
        add     ebp, [LIN + 0x40000]
        add     ebp, [LIN + 0x50000]
        mov     dword ptr [LIN + 0x40000 + 8], 0xA5A5A5A5
        mov     dword ptr [LIN + 0x50000 + 8], 0x5A5A5A5A
        add     dword ptr [LIN + 0x60000 + 8], 0x77                  # RMW on a page not in the TLB
        mov     eax, [LIN + 0x40000 + 8]
        add     ebp, eax
        # 4. the A / D bits of PT1's 32 pages
        call    sumad
        # 5. INVLPG: page 3 remapped to page 20's frame
        add     ebp, [LIN + 0x30000]
        mov     eax, FR + 20 * 0x1000 + 3
        mov     [PT1 + 3 * 16 * 4], eax
        invlpg  [LIN + 0x30000]
        add     ebp, [LIN + 0x30000]
        rol     ebp, 7
        # 6. flush-all: page 5 in the TLB, remapped to page 21's frame, CR3 written; then page 6 (same set) is
        #    filled first (the first fill after the flush), then page 5 must walk and see the new frame
        add     ebp, [LIN + 0x50000]
        add     ebp, [LIN + 0x70000]
        add     ebp, [LIN + 0x80000]
        mov     eax, FR + 21 * 0x1000 + 3
        mov     [PT1 + 5 * 16 * 4], eax
        mov     eax, FR + 22 * 0x1000 + 3
        mov     [PT1 + 7 * 16 * 4], eax
        mov     eax, cr3
        mov     cr3, eax
        add     ebp, [LIN + 0x60000]
        add     ebp, [LIN + 0x50000]
        add     ebp, [LIN + 0x70000]
        rol     ebp, 9
        # and the same for a write: page 8 remapped to page 23's frame, CR3, store to page 9 then page 8
        mov     eax, FR + 23 * 0x1000 + 3
        mov     [PT1 + 8 * 16 * 4], eax
        mov     eax, cr3
        mov     cr3, eax
        mov     dword ptr [LIN + 0x90000 + 12], 0x99
        mov     dword ptr [LIN + 0x80000 + 12], 0x88
        add     ebp, [FR + 23 * 0x1000 + 12]
        add     ebp, [FR + 8 * 0x1000 + 12]
        # 7. A / D cleared by software for pages 0..15, CR3 written, some pages read / written again
        xor     ebx, ebx
7:      mov     ecx, ebx
        shl     ecx, 4
        and     dword ptr [PT1 + ecx * 4], ~0x60
        inc     ebx
        cmp     ebx, 16
        jb      7b
        mov     eax, cr3
        mov     cr3, eax
        add     ebp, [LIN + 0x00000]
        add     ebp, [LIN + 0x20000]
        mov     dword ptr [LIN + 0xA0000 + 16], 1
        add     ebp, [LIN + 0xB0000]
        call    sumad
        # 8. a not-present page (30): the #PF handler maps it; then a read-only page (31) written at CPL 0 with
        #    WP = 1 -> #PF, the handler makes it writable
        add     ebp, [LIN + 30 * 0x10000]
        and     dword ptr [PT1 + 31 * 16 * 4], ~2
        invlpg  [LIN + 31 * 0x10000]
        add     ebp, [LIN + 31 * 0x10000]
        mov     dword ptr [LIN + 31 * 0x10000 + 8], 0x31
        add     ebp, [LIN + 31 * 0x10000 + 8]
        # 9. INVLPG of a page in a set that a flush-all made stale, then refill of the set
        mov     eax, cr3
        mov     cr3, eax
        invlpg  [LIN + 0x10000]
        add     ebp, [LIN + 0x10000]
        add     ebp, [LIN + 0xC0000]
        add     ebp, [LIN + 0xD0000]
        add     ebp, [LIN + 0xE0000]
        add     ebp, [LIN + 0xF0000]
        add     ebp, [LIN + 0x10000]
        call    sumad
        # 10. a full set at a flush-all: CR3 written, pages 16..19 read (filling the set's 4 ways in order),
        #     17..19 remapped to the frames of 24..26, CR3 written, page 16 read first (the first fill), then
        #     17..19 must walk and see their new frames (nothing else touches TLB set 0 in between)
        mov     eax, cr3
        mov     cr3, eax
        add     ebp, [LIN + 16 * 0x10000]
        add     ebp, [LIN + 17 * 0x10000]
        add     ebp, [LIN + 18 * 0x10000]
        add     ebp, [LIN + 19 * 0x10000]
        mov     dword ptr [PT1 + 17 * 16 * 4], FR + 24 * 0x1000 + 3
        mov     dword ptr [PT1 + 18 * 16 * 4], FR + 25 * 0x1000 + 3
        mov     dword ptr [PT1 + 19 * 16 * 4], FR + 26 * 0x1000 + 3
        mov     eax, cr3
        mov     cr3, eax
        add     ebp, [LIN + 16 * 0x10000]
        rol     ebp, 3
        add     ebp, [LIN + 17 * 0x10000]
        rol     ebp, 3
        add     ebp, [LIN + 18 * 0x10000]
        rol     ebp, 3
        add     ebp, [LIN + 19 * 0x10000]
        mov     ebx, ebp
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
        ljmp    0xF000, OFFSET 8f
8:      xor     ax, ax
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
sumad:  xor     ebx, ebx                        # EBP += the A / D bits of PT1's 32 pages
9:      mov     ecx, ebx
        shl     ecx, 4
        mov     eax, [PT1 + ecx * 4]
        and     eax, 0x60
        add     ebp, eax
        rol     ebp, 1
        inc     ebx
        cmp     ebx, 32
        jb      9b
        ret

        .org    0x8100                          # the GDT
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08 code32
        .quad   0x00CF92000000FFFF              # 10 data32
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF              # 30 code16, base F0000
        .quad   0x000092000000FFFF              # 38 data16, base 0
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
        .org    0x9000                          # #PF: make CR2's PT1 page present and writable, count, retry
pf:     push    eax
        push    ecx
        mov     eax, cr2
        mov     ecx, eax
        sub     ecx, LIN
        shr     ecx, 12
        or      dword ptr [PT1 + ecx * 4], 3
        invlpg  [eax]
        add     ebp, [esp + 8]                  # the error code
        add     edx, 1
        pop     ecx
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
