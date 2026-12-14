# Core 3 step 3: a write to the read-only page 403000h (CR0.WP) at the end: #PF (step 3: delivered through the IDT - the handler takes
# the error code into EDX and CR2 into EBP, then ends the test).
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
idtr:   .word   0x77
        .long   0x30000
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        mov     eax, offset pfh + 0xF0000                # IDT at 30000h: vector 14 -> pfh (32-bit interrupt gate)
        mov     word ptr [0x30070], ax
        mov     word ptr [0x30072], 0x08
        mov     word ptr [0x30074], 0x8E00
        shr     eax, 16
        mov     word ptr [0x30076], ax
        lidt    [0xF0000 + idtr]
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
        mov     eax, [esi+0x3010]
        mov     dword ptr [esi+0x3010], eax
5:      mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
pfh:    pop     edx                                 # the error code
        mov     ebp, cr2
        jmp     5b
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
