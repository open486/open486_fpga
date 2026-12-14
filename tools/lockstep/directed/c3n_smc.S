# Core 3 build step 3: self-modifying code with paging off. Code written to RAM (30000h) and called; changed and
# called again (icache line invalidation); a store into the bytes right after itself (W's restart after the
# store, the fetch waiting for it to be written); a loop rewriting an immediate 40 bytes ahead of itself.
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
        # code at 30000h: mov eax, 12345678h ; add eax, ebx ; ret
        mov     dword ptr [0x30000], 0x345678B8
        mov     dword ptr [0x30004], 0xC3D80112
        # 30100h: mov byte ptr [30110h], 48h ; 9 x nop ; inc eax (-> dec eax) ; ret
        mov     dword ptr [0x30100], 0x011005C6
        mov     dword ptr [0x30104], 0x90480003
        mov     dword ptr [0x30108], 0x90909090
        mov     dword ptr [0x3010C], 0x90909090
        mov     dword ptr [0x30110], 0x0000C340
        # 30200h: a loop that rewrites its own immediate 40 bytes ahead (inside the prefetched bytes):
        #   mov ecx, 3 ; 1: mov dword ptr [30230h], ecx ; nop x 32 ; ... add eax, imm32 (at 30230h - 1) ; dec ecx ; jnz 1b ; ret
        mov     edi, 0x30200
        mov     dword ptr [edi], 0x000003B9          # mov ecx, 3
        mov     byte ptr [edi+4], 0x00
        mov     word ptr [edi+5], 0x0D89             # mov [disp32], ecx
        mov     dword ptr [edi+7], 0x00030230
        mov     ecx, 0x24
        lea     ebx, [edi+11]
1:      mov     byte ptr [ebx], 0x90
        inc     ebx
        dec     ecx
        jnz     1b
        mov     byte ptr [edi+0x2F], 0x05            # add eax, imm32 (imm at 30230h)
        mov     dword ptr [edi+0x30], 0x7
        mov     byte ptr [edi+0x34], 0x49            # dec ecx
        mov     word ptr [edi+0x35], 0xCF75          # jnz 30205h (rel8 = 05h - 37h = CEh)... fixed below
        mov     byte ptr [edi+0x36], 0xCE
        mov     byte ptr [edi+0x37], 0xC3
        mov     ebx, 0x1000
        mov     eax, 0x30000
        call    eax
        mov     ecx, eax
        mov     dword ptr [0x30001], 0x11111111
        mov     eax, 0x30000
        call    eax
        mov     edx, eax
        mov     byte ptr [0x30006], 0xC8
        mov     eax, 0x30000
        call    eax
        mov     eax, 100
        mov     edi, 0x30100
        call    edi
        mov     ebx, eax
        call    edi
        mov     ecx, eax
        xor     eax, eax
        mov     edi, 0x30200
        call    edi
        mov     edx, eax
        mov     eax, [0x30230]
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
