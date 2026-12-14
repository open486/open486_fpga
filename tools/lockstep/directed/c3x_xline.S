# Core 3 (85 MHz timing, fix 5: the dcache engine keeps the read line unshifted, E_NEXT selects the bytes): loads of
# 2, 4, 8 (FILD m64) and 10 (FLD m80) bytes at every offset 9..15 of a line - line-crossing loads, served by the
# engine - with the line in each of the four ways of one set (four lines 4 KB apart; a fifth evicts), so the engine
# hits (E_CMP) and misses (E_FILL); then the same through a PCD page (uncached: E_UNC, paging on) and with CR0.CD set
# after WBINVD (misses uncached). The bytes are 80h-FEh, so every 10-byte window is a valid extended real and every
# FLD m80 / FSTP m80 is exact. (The A0000 window is not used: QEMU's VGA memory model differs - see c3v_vga.S.)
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
        .set    D, 0xF0000
# the loads at [ebx + o]: 2 bytes (AX), 4 (EDX), 8 (FILD / FISTP m64: ESI, EDI), 10 (FLD / FSTP m80: ESI, EDI, BP)
        .macro  LOADS o
        mov     ax, [ebx + \o]
        mov     edx, [ebx + \o]
        fild    qword ptr [ebx + \o]
        fistp   qword ptr [0x5000]
        mov     esi, [0x5000]
        mov     edi, [0x5004]
        fld     tbyte ptr [ebx + \o]
        fstp    tbyte ptr [0x5010]
        mov     esi, [0x5010]
        mov     edi, [0x5014]
        mov     bp, [0x5018]
        .endm
        .macro  ALLOFF
        LOADS   9
        LOADS   10
        LOADS   11
        LOADS   12
        LOADS   13
        LOADS   14
        LOADS   15
        .endm
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        fninit
        # data 40000h-45FFFh: bytes 80h-FEh
        mov     edi, 0x40000
        mov     ecx, 0x6000
        mov     edx, 0x12345678
1:      imul    edx, edx, 1103515245
        add     edx, 12345
        mov     eax, edx
        shr     eax, 16
        or      al, 0x80
        cmp     al, 0xFF
        jne     2f
        dec     al
2:      stosb
        dec     ecx
        jnz     1b
        wbinvd
        # (1) cached: lines 40200h + k * 1000h (one set, k = 0..3: the four ways; k = 4 evicts); passes 0-2 over
        #     k = 0..3 (fills, then hits), passes 3-4 over k = 0..4 (evictions)
        mov     ecx, 0
pass:   xor     eax, eax
        cmp     ecx, 3
        mov     eax, 4
        jb      3f
        mov     eax, 5
3:      mov     [0x5020], eax                   # the number of lines this pass
        mov     dword ptr [0x5024], 0
way:    mov     ebx, [0x5024]
        shl     ebx, 12
        add     ebx, 0x40200
        ALLOFF
        inc     dword ptr [0x5024]
        mov     eax, [0x5024]
        cmp     eax, [0x5020]
        jne     way
        inc     ecx
        cmp     ecx, 5
        jne     pass
        # (2) paging: linear 400000h + k * 1000h -> 40000h + k * 1000h, PCD (uncached); 0-4 MB identity
        mov     edi, 0x20000
        mov     ecx, 3072
        xor     eax, eax
        rep     stosd
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20004], 0x22003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 1024
4:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     4b
        mov     edi, 0x22000
        mov     eax, 0x40013                    # P | W | PCD
        mov     ecx, 6
5:      stosd
        add     eax, 0x1000
        dec     ecx
        jnz     5b
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     6f
6:      mov     dword ptr [0x5024], 0
pcdw:   mov     ebx, [0x5024]
        shl     ebx, 12
        add     ebx, 0x400200
        ALLOFF
        add     ebx, 0x1F0 - 0x200              # (and in another set, two lines crossing a page's end: 4011F0h..)
        cmp     dword ptr [0x5024], 4
        je      7f
        add     ebx, 0xE00
        ALLOFF
7:      inc     dword ptr [0x5024]
        cmp     dword ptr [0x5024], 5
        jne     pcdw
        # (3) CR0.CD after WBINVD: misses are uncached (the identity-mapped lines, through the cacheable PTEs)
        wbinvd
        mov     eax, cr0
        or      eax, 0x40000000
        mov     cr0, eax
        mov     dword ptr [0x5024], 0
cdw:    mov     ebx, [0x5024]
        shl     ebx, 12
        add     ebx, 0x40300
        ALLOFF
        inc     dword ptr [0x5024]
        cmp     dword ptr [0x5024], 4
        jne     cdw
        mov     eax, cr0
        and     eax, 0x3FFFFFFF                 # CD and PG off
        mov     cr0, eax
        jmp     8f
8:      mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
