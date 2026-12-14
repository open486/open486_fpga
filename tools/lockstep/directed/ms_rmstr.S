# Directed lockstep test: string instructions in real mode with 32-bit addresses through segment caches left 4G by
# protected mode ("unreal" mode, as loaders copy to extended memory): addr32 REP MOVSD / MOVSB / STOSD / LODSD /
# CMPSD / SCASD with ESI / EDI above 64K and across 64K boundaries, both directions, and 16-bit REP MOVSW wrapping
# at 64K with the 4G limit kept. Checksums of the copies read back into registers.
# Run: tools/lockstep/run.sh tools/lockstep/directed/ms_rmstr.S real
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .text
_start: cli
        cld
        mov     eax, cr0                        # CD / NW off: QEMU resets CR0 to 60000010h, our cores to 10h
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        ljmp    0x18, OFFSET 1f
1:      mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        # a pattern at 0FFF0h..10FF0h (crosses 64K)
        mov     edi, 0xFFF0
        mov     ecx, 0x400
        mov     eax, 0x01020304
3:      addr32 stosd
        add     eax, 0x11111111
        addr32 loop 3b
        # copy it to 1FFF00h (crosses 200000h)
        mov     esi, 0xFFF0
        mov     edi, 0x1FFF00
        mov     ecx, 0x400
        addr32 rep movsd
        mov     ebx, esi
        mov     edx, edi
        # compare
        mov     esi, 0xFFF0
        mov     edi, 0x1FFF00
        mov     ecx, 0x400
        addr32 repe cmpsd
        mov     ebp, ecx
        # byte copy backwards (overlapping, std)
        std
        mov     esi, 0x1FFF00 + 0xFFF
        mov     edi, 0x300000 + 0xFFF
        mov     ecx, 0x1000
        addr32 rep movsb
        cld
        mov     esi, 0x300000
        xor     eax, eax
        xor     edx, edx
        mov     ecx, 0x400
4:      addr32 lodsd
        add     edx, eax
        rol     edx, 1
        addr32 loop 4b
        # scan
        mov     edi, 0x1FFF00
        mov     eax, 0x01020304 + 0x11111111 * 5
        mov     ecx, 0x400
        addr32 repne scasd
        mov     esi, edi
        # 16-bit REP MOVSW from 0F000h: SI / DI wrap at 64K (address size 16), the 4G limit does not matter
        mov     esi, 0x1234F000
        mov     edi, 0x5678F800
        mov     ecx, 0x1000
        mov     ax, 0x1000
        mov     es, ax
        rep movsw
        mov     ax, 0
        mov     es, ax
        mov     edi, 0x10000
        mov     eax, es:[edi + 0x700]
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 3
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
        .quad   0x00009A0F0000FFFF
gdt_end:
gdtr:   .word   gdt_end - gdt - 1
        .long   0xF0000 + gdt
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
