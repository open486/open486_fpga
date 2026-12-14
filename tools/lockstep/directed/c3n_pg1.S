# Core 3 build step 3 (memory side): paging. A page directory at 20000h: entry 0 -> PT0 (21000h, 0-4 MB identity,
# P | W), entry 1 -> PT1 (22000h: linear 400000h + n * 1000h). PT1: 0 -> 10000h, 1 -> 11000h, 2 -> 10000h (an alias of
# 0), 3 -> 12000h read-only, 4 -> 13000h (A / D checked), 5 -> 14000h and 6 -> 15000h (code), 7 -> 16000h (code);
# the rest not present. CR0.PG | WP. Loads, stores, read-modify-write, bytes / words, aliases (a store through one
# linear page read through the other, also right behind it), page-crossing loads and stores, push / pop on a mapped
# stack, A / D bits read back from the PTEs / PDE, INVLPG and a CR3 reload after a PTE change, code in mapped pages
# (a call, the code changed through its own linear page and called again, a store into the bytes right after itself,
# an instruction crossing into an untranslated page, one ending exactly at a page end); WBINVD / INVD.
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
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        # data 10000h-16FFFh: x += 9E3779B9h
        mov     edi, 0x10000
        mov     ecx, 0x1C00
        mov     eax, 0x11223344
1:      mov     [edi], eax
        add     eax, 0x9E3779B9
        add     edi, 4
        dec     ecx
        jnz     1b
        # code at 14000h (linear 405000h): mov eax, 12345678h ; add eax, ebx ; ret
        mov     dword ptr [0x14000], 0x345678B8
        mov     dword ptr [0x14004], 0xC3D80112
        # 14100h (405100h): mov byte ptr [405110h], 48h ; 9 x nop ; inc eax (-> dec eax) ; ret
        mov     dword ptr [0x14100], 0x511005C6
        mov     dword ptr [0x14104], 0x90480040
        mov     dword ptr [0x14108], 0x90909090
        mov     dword ptr [0x1410C], 0x90909090
        mov     dword ptr [0x14110], 0x0000C340
        # 405FFDh: mov eax, DEADBEEFh (crossing into 406000h) ; ret
        mov     dword ptr [0x14FFC], 0xBEEFB890
        mov     dword ptr [0x15000], 0x90C3DEAD
        # 406FFBh: mov eax, 11223344h (ends at the page's end) ; 407000h: ret
        mov     dword ptr [0x15FF8], 0xB8909090
        mov     dword ptr [0x15FFC], 0x11223344
        mov     dword ptr [0x16000], 0x909090C3
        # page directory and tables
        mov     edi, 0x20000
        mov     ecx, 2048
        xor     eax, eax
2:      mov     [edi], eax
        add     edi, 4
        dec     ecx
        jnz     2b
        mov     dword ptr [0x20000], 0x21003
        mov     dword ptr [0x20004], 0x22003
        mov     edi, 0x21000
        mov     eax, 3
        mov     ecx, 1024
3:      mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     3b
        mov     dword ptr [0x22000], 0x10003
        mov     dword ptr [0x22004], 0x11003
        mov     dword ptr [0x22008], 0x10003
        mov     dword ptr [0x2200C], 0x12001
        mov     dword ptr [0x22010], 0x13003
        mov     dword ptr [0x22014], 0x14003
        mov     dword ptr [0x22018], 0x15003
        mov     dword ptr [0x2201C], 0x16003
        mov     eax, 0x20000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000
        mov     cr0, eax
        jmp     4f
4:      mov     esi, 0x400000
        # loads, the alias, a read-only page
        mov     eax, [esi]
        mov     ebx, [esi+0x1000]
        mov     ecx, [esi+0x2000]
        mov     edx, [esi+0x3004]
        mov     ebp, [esi+0x2ffc]
        # stores and the alias
        mov     dword ptr [esi+8], 0xCAFEBABE
        mov     eax, [esi+0x2008]
        mov     dword ptr [esi+0x200C], 0x12345678
        mov     ebx, [esi+0x0C]
        add     dword ptr [esi+0x10], 5
        mov     ecx, [esi+0x2010]
        add     [esi+0x2010], ecx
        mov     edx, [esi+0x10]
        mov     byte ptr [esi+0x21], 0x77
        movzx   eax, word ptr [esi+0x2020]
        mov     word ptr [esi+0x2032], 0xBEEF
        mov     ebx, [esi+0x30]
        # page-crossing loads and stores
        mov     eax, [esi+0xFFE]
        mov     ebx, [esi+0x1FFD]
        mov     dword ptr [esi+0xFFD], 0xA1B2C3D4
        mov     eax, [esi+0x1000]
        mov     ebx, [esi+0xFFC]
        mov     ecx, [esi+0x2FFC]
        mov     word ptr [esi+0x1FFF], 0x6655
        mov     edx, [esi+0x1FFC]
        mov     ebp, [esi]
        # A / D bits: read 404000h, read its PTE; write, read it again; the PDE; PT0's entry for the code page
        mov     eax, [esi+0x4000]
        mov     ebx, [0x22010]
        mov     dword ptr [esi+0x4004], ebx
        mov     ecx, [0x22010]
        mov     edx, [0x20004]
        mov     ebp, [0x213C0]
        mov     eax, [0x22000]
        mov     ebx, [0x22008]
        mov     ecx, [0x2200C]
        mov     edx, [0x22004]
        # push / pop on a mapped stack (402800h = 10800h)
        mov     ebp, esp
        lea     esp, [esi+0x2800]
        push    eax
        push    0x55AA
        push    ebx
        pop     ecx
        pop     edx
        pop     edi
        mov     eax, [esi+0x7F4]
        mov     ebx, [esi+0x7F8]
        mov     esp, ebp
        # INVLPG after a PTE change; a CR3 reload
        mov     dword ptr [0x22000], 0x11003
        invlpg  [esi]
        mov     eax, [esi]
        mov     ebx, [esi+4]
        mov     dword ptr [0x22000], 0x12003
        mov     eax, cr3
        mov     cr3, eax
        mov     ecx, [esi]
        mov     dword ptr [0x22000], 0x10003
        mov     edx, 0x400000
        invlpg  [edx]
        mov     edx, [esi]
        mov     eax, [0x22000]
        # code in a mapped page; changed through its own page, called again
        mov     ebx, 0x1000
        mov     eax, 0x405000
        call    eax
        mov     ecx, eax
        mov     dword ptr [0x405001], 0x11111111
        mov     eax, 0x405000
        call    eax
        mov     edx, eax
        mov     byte ptr [0x405006], 0xC8
        mov     eax, 0x405000
        call    eax
        # a store into the bytes right after itself
        mov     eax, 100
        mov     edi, 0x405100
        call    edi
        mov     ebx, eax
        call    edi
        mov     ecx, eax
        # an instruction crossing into an untranslated code page; one ending at a page's end
        mov     eax, 0x405FFD
        call    eax
        mov     ebx, eax
        mov     eax, 0x406FFB
        call    eax
        mov     ecx, eax
        mov     eax, [0x22014]
        mov     ebx, [0x22018]
        mov     ecx, [0x2201C]
        # INVD / WBINVD (write-through caches: nothing is lost), then the data and the code again
        wbinvd
        mov     eax, [esi+8]
        invd
        mov     ebx, [esi+0x200C]
        mov     eax, 0x405000
        call    eax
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
