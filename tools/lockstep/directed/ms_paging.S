# Directed lockstep test (mode switching with paging, as DOS extenders' raw / XMS path and Windows 95 do): page tables
# built in real mode (CR3 loaded in real mode), RM -> PM+PG in one MOV CR0, accesses through a mapping that is not
# identity (linear 400000h -> 100000h, 800000h -> 180000h), a PTE changed + INVLPG, back to real mode clearing PG and
# PE in one MOV CR0 (from identity-mapped code), and in two steps (PG first, then PE); PE first then PG separately;
# CR3 reloaded while paging is off; real mode afterwards reads the physical addresses through a 4G DS cache.
# 5 rounds.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_paging.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set PD, 0x20000
        .set PT0, 0x21000
        .set PT1, 0x22000
        .set PT2, 0x23000
        .text
_start: cli
        cld
        mov     eax, cr0                        # CD / NW off: QEMU resets CR0 to 60000010h, our cores to 10h
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        mov     es, ax
        lgdt    cs:[gdtr]
        # unreal DS / ES first (to reach 100000h+ from real mode)
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET 1f
1:      mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        # page directory: 0-4M -> PT0 (identity), 4M-8M -> PT1, 8M-12M -> PT2
        mov     edi, PD
        mov     ecx, 1024
        xor     eax, eax
        addr32 rep stosd
        mov     dword ptr [edi - 4096], PT0 + 0x007
        mov     dword ptr [edi - 4096 + 4], PT1 + 0x007
        mov     dword ptr [edi - 4096 + 8], PT2 + 0x007
        mov     edi, PT0
        mov     eax, 0x007
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     3b
        mov     edi, PT1                        # 400000h.. -> 100000h..
        mov     eax, 0x100007
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     3b
        mov     edi, PT2                        # 800000h.. -> 180000h..
        mov     eax, 0x180007
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     3b
        # markers
        mov     edi, 0x100000
        mov     dword ptr [edi], 0x11000011
        mov     dword ptr [edi + 0x40000], 0x14000014
        mov     edi, 0x180000
        mov     dword ptr [edi], 0x18000018
        mov     bp, 5
round:
# ---- A: CR3 in real mode, PE + PG at once
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000001
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   0xF0000 + OFFSET pa
        .word   0x08
        .code32
pa:     mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     ebx, [0x400000]                 # 11000011
        mov     ecx, [0x800000]                 # 18000018
        add     dword ptr [0x800004], 0x01010101
        mov     dword ptr [PT1], 0x140007       # 400000h -> 140000h
        invlpg  [0x400000]
        mov     edx, [0x400000]                 # 14000014
        mov     dword ptr [PT1], 0x100007
        mov     eax, cr3
        mov     cr3, eax                        # flush
        mov     esi, [0x400000]                 # 11000011
        ljmp    0x18, OFFSET a16
        .code16
a16:    mov     eax, cr0
        and     eax, 0x7FFFFFFE                 # PG and PE off at once
        mov     cr0, eax
        ljmp    0xF000, OFFSET ra
ra:     xor     ax, ax
        mov     ss, ax
        mov     edi, 0x180004
        mov     edi, [edi]                      # physical, the add above
        addr32 mov     ebx, [0x400000]                 # (paging off: physical 400000h)
# ---- B: PE first, then PG; PG off first, then PE
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET b16
b16:    mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     short 1f                        # (identity mapped: no far jump needed)
1:      addr32 mov ecx, [0x400000]
        addr32 mov     edx, [0x800004]
        addr32 mov     dword ptr [0x400008], 0xBEEFBEEF
        mov     eax, cr0
        and     eax, 0x7FFFFFFF                 # PG off, PE stays
        mov     cr0, eax
        addr32 mov     esi, [0x100008]                 # physical now: BEEFBEEF
        mov     eax, PT0
        mov     cr3, eax                        # CR3 changed with paging off (a wrong directory)
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET rb
rb:     mov     ebx, cr0
        mov     ecx, cr3
        dec     bp
        jnz     round
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF              # 08: 32-bit code, flat
        .quad   0x00CF92000000FFFF              # 10: 32-bit data, flat 4G
        .quad   0x00009A0F0000FFFF              # 18: 16-bit code, base F0000h
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   0xF0000 + gdt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
