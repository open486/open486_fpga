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
        mov     ds, ax
        mov     es, ax
        mov     ebx, 7
        mov     cl, 3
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
        mov     ebx, 7
        mov     cl, 3
        call 7f
7:      pop esi
        lea eax, [esi+(8f-7b)]
        mov [0x4100], eax
        lea eax, [esi+(6f-7b)]
        mov [0x4104], eax
        mov dword ptr [0x4108], 0x12345678
        jmp 5f
        .p2align 4
8:      ret
        .p2align 4
6:      jmp dword ptr [0x4100]
        .p2align 4
9:      ret 8
5:
        # block: loop only
        mov al, 1
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        dec ecx
        jnz 1b
        # block: direct call + ret
        mov al, 2
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        call 8b
        dec ecx
        jnz 1b
        # block: call [mem] + ret
        mov al, 3
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        call dword ptr [0x4100]
        dec ecx
        jnz 1b
        # block: call eax + ret
        mov al, 4
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        mov eax, [0x4100]
        call eax
        dec ecx
        jnz 1b
        # block: call [mem] + jmp [mem] + ret
        mov al, 5
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        call dword ptr [0x4104]
        dec ecx
        jnz 1b
        # block: push x2, direct call, ret 8
        mov al, 6
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        push ebx
        push ebx
        call 9b
        dec ecx
        jnz 1b
        # block: push [mem], pop
        mov al, 7
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        push dword ptr [0x4108]
        pop eax
        dec ecx
        jnz 1b
        # block: leave/enter by hand
        mov al, 8
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        push ebp
        mov ebp, esp
        mov eax, [ebp]
        leave
        dec ecx
        jnz 1b
        # block: setcc
        mov al, 9
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        cmp ebx, ecx
        sete dl
        dec ecx
        jnz 1b
        # block: movzx [m8]
        mov al, 10
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        movzx eax, byte ptr [0x4108]
        dec ecx
        jnz 1b
        # block: imul r,r
        mov al, 11
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        imul edx, ebx
        dec ecx
        jnz 1b
        # block: shld
        mov al, 12
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        shld edx, ebx, 3
        dec ecx
        jnz 1b
        # block: cdq+idiv
        mov al, 13
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        mov eax, 1000
        cdq
        idiv ebx
        dec ecx
        jnz 1b
        # block: fnstsw ax
        mov al, 14
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        fcom st(1)
        fnstsw ax
        test ah, 0x41
        dec ecx
        jnz 1b
        # block: fistp + load
        mov al, 15
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        fld st(0)
        fistp dword ptr [0x4110]
        mov eax, [0x4110]
        dec ecx
        jnz 1b
        # block: fstp + int load
        mov al, 16
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        fld st(0)
        fstp dword ptr [0x4110]
        mov eax, [0x4110]
        dec ecx
        jnz 1b
        # block: fnstcw/fldcw pair
        mov al, 17
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        fnstcw [0x4120]
        fldcw [0x4120]
        dec ecx
        jnz 1b
        # block: test [mem], imm
        mov al, 18
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        test byte ptr [0x4108], 4
        dec ecx
        jnz 1b
        # block: cmp [mem], imm
        mov al, 19
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        cmp dword ptr [0x4108], 4
        dec ecx
        jnz 1b
        # block: and [mem], imm
        mov al, 20
        out 0x80, al
        fninit
        fld1
        fld1
        mov ecx, 200
        .p2align 4
1:
        and dword ptr [0x4108], -1
        dec ecx
        jnz 1b
        mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
9:      hlt
        jmp     9b
        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
