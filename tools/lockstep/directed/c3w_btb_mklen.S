# Core 3 (85 MHz timing, fix 7c: D2's mark checks from the prefix-OR of the marks): instructions of length 1..12 with
# a trained aliasing BTB entry ending on each of their bytes in turn. A short jump (EB 01) whose last byte is at
# linear X is taken three times (the BTB learns it), then the instruction under test runs with its byte j at
# X + 800000h (the BTB tag holds bits 22:4 only: the entry marks that byte). Two placements: (a) inside a page
# (complete: mk_low / mk_last), (b) across a page end into a page just invalidated (INVLPG: the fetch stops at the
# untranslated page, D2 holds an incomplete instruction - C_PFC - with the mark on one of the bytes it has: mk_have).
# Includes prefixed instructions (66, 3E) and microcoded ones (XCHG with memory). Each instruction
# is followed by RET; EAX and a data word are folded into a checksum (ESI at the end).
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
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
gdtr:   .word   23
        .long   B + gdt
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # paging: 0-4 MB and 8-12 MB identity (page directory 20000h, tables 21000h / 23000h)
        mov     edi, 0x20000
        mov     ecx, 4096
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20008], 0x23003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     edi, 0x23000
        mov     eax, 0x800003
        mov     ecx, 1024
2:      stosd
        add     eax, 0x1000
        loop    2b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     3f
3:      xor     esi, esi
        mov     ebp, 0x30000
        mov     edi, 0x30000                    # data words at [ebp + 0 .. 3Fh]
        mov     ecx, 16
        mov     eax, 0x01020304
4:      stosd
        add     eax, 0x11111111
        loop    4b
        mov     dword ptr [0x5000], OFFSET B + itab  # the entry
ent:    mov     ebx, [0x5000]
        movzx   ecx, byte ptr [ebx]             # n
        test    ecx, ecx
        jz      fin
        mov     dword ptr [0x5004], 0           # j
        mov     dword ptr [0x5008], 0           # placement
case:   # S: (a) 900400h + 40h * j; (b) 901000h - (j + 1) (byte j the last one before the page end)
        mov     eax, [0x5004]
        cmp     dword ptr [0x5008], 0
        jne     5f
        shl     eax, 6
        add     eax, 0x900400
        jmp     6f
5:      neg     eax
        add     eax, 0x901000 - 1
6:      mov     [0x500C], eax                   # S
        # the instruction and a RET at S
        mov     edi, eax
        lea     esi, [ebx + 1]
        push    ecx
        rep     movsb
        mov     byte ptr [edi], 0xC3
        pop     ecx
        # the training jump: EB 01 at X - 1 (X = S + j - 800000h), 90, C3
        mov     edi, [0x500C]
        add     edi, [0x5004]
        sub     edi, 0x800000 + 1
        mov     dword ptr [edi], 0xC39001EB
        mov     [0x5010], edi
        mov     edx, 3
7:      call    dword ptr [0x5010]
        dec     edx
        jnz     7b
        mov     edx, [0x500C]
        invlpg  [edx + 0x20]                    # (b: the page after the end; a: the page itself)
        mov     eax, 0x5A5A5A5A
        call    dword ptr [0x500C]
        add     [0x5014], eax                   # the fold (memory: ESI is the copy pointer above)
        mov     eax, [ebp + 0x10]
        add     [0x5014], eax
        mov     eax, [0x5014]
        rol     eax, 3
        mov     [0x5014], eax
        # the training bytes cleared, next case
        mov     edi, [0x5010]
        mov     dword ptr [edi], 0x90909090
        inc     dword ptr [0x5004]
        mov     eax, [0x5004]
        cmp     dword ptr [0x5008], 0
        jne     8f
        cmp     eax, ecx                        # (a) j = 0 .. n - 1
        jb      case
        mov     dword ptr [0x5004], 0
        mov     dword ptr [0x5008], 1
        cmp     ecx, 1
        jne     case
        jmp     9f
8:      lea     edx, [eax + 1]                  # (b) j = 0 .. n - 2 (the instruction crosses the page end)
        cmp     edx, ecx
        jb      case
9:      add     dword ptr [0x5000], 13
        jmp     ent
fin:    mov     esi, [0x5014]
        mov     eax, cr0
        and     eax, 0x7FFFFFFF
        mov     cr0, eax
        jmp     10f
10:     mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
# the instructions: length, then 12 bytes (EBP = 30000h; [ebp + 10h] is a data word)
        .macro  I n, b:vararg
        .byte   \n, \b
        .fill   12 - \n, 1, 0x90
        .endm
itab:   I 1, 0x40                                       # inc eax
        I 2, 0x01, 0xC8                                 # add eax, ecx
        I 3, 0x83, 0xC0, 0x05                           # add eax, 5
        I 4, 0x8D, 0x44, 0x24, 0x04                     # lea eax, [esp + 4]
        I 4, 0x66, 0x83, 0xC0, 0x07                     # add ax, 7 (a prefix)
        I 5, 0xB8, 0x78, 0x56, 0x34, 0x12               # mov eax, 12345678h
        I 6, 0x81, 0xC0, 0x44, 0x33, 0x22, 0x11         # add eax, 11223344h
        I 7, 0x8D, 0x84, 0x25, 0x10, 0x00, 0x00, 0x00   # lea eax, [ebp + 10h] (SIB, disp32)
        I 8, 0x81, 0x44, 0x25, 0x10, 0x09, 0x08, 0x07, 0x06   # add dword [ebp + 10h] (SIB, disp8), 06070809h
        I 9, 0x66, 0x81, 0x85, 0x10, 0x00, 0x00, 0x00, 0x34, 0x12   # add word [ebp + 10h], 1234h
        I 10, 0x81, 0x85, 0x10, 0x00, 0x00, 0x00, 0x78, 0x56, 0x34, 0x12   # add dword [ebp + 10h], 12345678h
        I 11, 0x81, 0x84, 0x25, 0x10, 0x00, 0x00, 0x00, 0x21, 0x43, 0x65, 0x07   # add [ebp + 10h] (SIB), 7654321h
        I 12, 0x3E, 0x81, 0x84, 0x25, 0x10, 0x00, 0x00, 0x00, 0x11, 0x11, 0x01, 0x00   # ds: add ..., 10111h
        I 3, 0x0F, 0xC1, 0xC0                           # xadd eax, eax
        I 6, 0x87, 0x85, 0x10, 0x00, 0x00, 0x00         # xchg eax, [ebp + 10h] (microcoded)
        I 2, 0x66, 0x40                                 # inc ax (a prefix)
        I 10, 0xF7, 0x85, 0x10, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x80   # test dword [ebp + 10h], 80000001h
        .byte   0
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
