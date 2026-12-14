# Gate: a code line miss held by c3_mem's `spend` (a committed store to its page - or one sharing its spend bit - not
# in the write buffer yet) while stores into a page code was read from (cfilt) fill the icache invalidation queue.
# Before the fix the fetcher emptied iq only when idle (not while it waited for the line), stores were refused at
# iq_n > 4, the store queue never emptied, so `spend` never cleared: a deadlock (C3h1 on the board: the Win95 splash
# in HMA code, and Quake). Here: a routine in page 86000h (cfilt set: code was read there) stores to 8 lines of its own
# page, then jumps to a line not fetched before - in 23000h (shares 86000h's spend bit) or in 86000h itself.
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
# the routine (copied to 16 fresh places in 86000h and in 23000h): a straight run of stores - PUSHes into the stack in
# 86000h's page, MOVs to 8 lines of it - long enough that the fetch runs ahead into lines not read yet while they commit
rtn:    push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        push    ecx
        push    eax
        mov     ebp, [ebp + edi - 0x20000]   # a load that misses (a fresh line each call): the stores wait behind it
        add     esi, ebp
        push    edi
        push    ecx
        mov     edi, edx
        mov     ecx, 64
        rep stosd
        pop     ecx
        pop     edi
        mov     [edx+0x000], eax
        mov     [edx+0x010], ecx
        mov     [edx+0x020], eax
        mov     [edx+0x030], ecx
        mov     [edx+0x040], eax
        mov     [edx+0x050], ecx
        mov     [edx+0x060], eax
        mov     [edx+0x070], ecx
        mov     [edx+0x080], eax
        mov     [edx+0x090], ecx
        mov     [edx+0x0A0], eax
        mov     [edx+0x0B0], ecx
        mov     [edx+0x0C0], eax
        mov     [edx+0x0D0], ecx
        mov     [edx+0x0E0], eax
        mov     [edx+0x0F0], ecx
        mov     [edx+0x100], eax
        mov     [edx+0x110], ecx
        mov     [edx+0x120], eax
        mov     [edx+0x130], ecx
        mov     [edx+0x140], eax
        mov     [edx+0x150], ecx
        mov     [edx+0x160], eax
        mov     [edx+0x170], ecx
        mov     [edx+0x180], eax
        mov     [edx+0x190], ecx
        mov     [edx+0x1A0], eax
        mov     [edx+0x1B0], ecx
        mov     [edx+0x1C0], eax
        mov     [edx+0x1D0], ecx
        mov     [edx+0x1E0], eax
        mov     [edx+0x1F0], ecx
        mov     [edx+0x200], eax
        mov     [edx+0x210], ecx
        mov     [edx+0x220], eax
        mov     [edx+0x230], ecx
        mov     [edx+0x240], eax
        mov     [edx+0x250], ecx
        mov     [edx+0x260], eax
        mov     [edx+0x270], ecx
        mov     [edx+0x280], eax
        mov     [edx+0x290], ecx
        mov     [edx+0x2A0], eax
        mov     [edx+0x2B0], ecx
        mov     [edx+0x2C0], eax
        mov     [edx+0x2D0], ecx
        mov     [edx+0x2E0], eax
        mov     [edx+0x2F0], ecx
        mov     [edx+0x300], eax
        mov     [edx+0x310], ecx
        mov     [edx+0x320], eax
        mov     [edx+0x330], ecx
        mov     [edx+0x340], eax
        mov     [edx+0x350], ecx
        mov     [edx+0x360], eax
        mov     [edx+0x370], ecx
        mov     [edx+0x380], eax
        mov     [edx+0x390], ecx
        mov     [edx+0x3A0], eax
        mov     [edx+0x3B0], ecx
        mov     [edx+0x3C0], eax
        mov     [edx+0x3D0], ecx
        mov     [edx+0x3E0], eax
        mov     [edx+0x3F0], ecx
        add     esi, eax
        rol     esi, 1
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        pop     ebp
        add     esi, ecx
        ret
rtn_end:
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # the copies: 86000h + i * 200h, 23000h + i * 200h (i < 4; 86800h-86BFFh: the stored lines, 86FF0h: the stack)
        xor     ebx, ebx
1:      mov     edi, ebx
        shl     edi, 9
        add     edi, 0x86000
        mov     esi, offset rtn + 0xF0000
        mov     ecx, rtn_end - rtn
        rep movsb
        mov     edi, ebx
        shl     edi, 9
        add     edi, 0x23000
        mov     esi, offset rtn + 0xF0000
        mov     ecx, rtn_end - rtn
        rep movsb
        inc     ebx
        cmp     ebx, 4
        jb      1b
        mov     esp, 0x86FF0
        mov     edx, 0x86800
        xor     esi, esi
        mov     edi, 3 * 64
3:      xor     ebx, ebx
2:      lea     eax, [ebx + edi + 0x11]
        lea     ecx, [ebx + 0x77]
        mov     ebp, ebx
        shl     ebp, 9
        add     ebp, 0x86000
        call    ebp
        mov     ebp, ebx
        shl     ebp, 9
        add     ebp, 0x23000
        call    ebp
        inc     ebx
        cmp     ebx, 4
        jb      2b
        # again from fresh lines: the copies are rewritten (their lines invalidated) before the next round
        xor     ebx, ebx
4:      mov     eax, ebx
        shl     eax, 9
        inc     byte ptr [eax + 0x86000 + 0x10]       # the lines right after the load (its miss holds the stores)
        dec     byte ptr [eax + 0x86000 + 0x10]
        inc     byte ptr [eax + 0x86000 + 0x20]
        dec     byte ptr [eax + 0x86000 + 0x20]
        inc     byte ptr [eax + 0x23000 + 0x10]
        dec     byte ptr [eax + 0x23000 + 0x10]
        inc     byte ptr [eax + 0x23000 + 0x20]
        dec     byte ptr [eax + 0x23000 + 0x20]
        inc     ebx
        cmp     ebx, 4
        jb      4b
        sub     edi, 64
        jnz     3b
        mov     eax, esi
        mov     esp, 0x7000
        mov     al, 0xEE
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
