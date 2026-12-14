# Core 2, chunk C3 part 3 (real mode): far CALL/JMP/RET (direct, indirect, RETF n), INT n / INT3 /
# INTO / IRET through the IVT, #DE (divide error) and #BR (BOUND) delivered as exceptions,
# LDS/LES/LSS/LFS/LGS, CPUID, SALC.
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
        # IVT entries (segment F000): 0 #DE, 3 INT3, 4 INTO, 5 #BR, 0x40 INT 40h
        mov     word ptr [0*4], offset h_de
        mov     word ptr [0*4+2], 0xF000
        mov     word ptr [3*4], offset h_int3
        mov     word ptr [3*4+2], 0xF000
        mov     word ptr [4*4], offset h_into
        mov     word ptr [4*4+2], 0xF000
        mov     word ptr [5*4], offset h_br
        mov     word ptr [5*4+2], 0xF000
        mov     word ptr [0x40*4], offset h_40
        mov     word ptr [0x40*4+2], 0xF000
        mov     ax, 0x1000
        mov     ds, ax
        # far transfers
        lcall   0xF000, OFFSET far1
        mov     word ptr [0x10], offset far2
        mov     word ptr [0x12], 0xF000
        .byte   0xFF, 0x1E, 0x10, 0x00          # call far [0x10]
        mov     dword ptr [0x20], offset far3
        mov     word ptr [0x24], 0xF000
        .byte   0x66, 0xFF, 0x1E, 0x20, 0x00    # call far [0x20] (32-bit)
        mov     word ptr [0x30], offset fj
        mov     word ptr [0x32], 0xF000
        .byte   0xFF, 0x2E, 0x30, 0x00          # jmp far [0x30]
        mov     si, 0xdead
fj:     ljmp    0xF000, OFFSET fj2
        mov     si, 0xbeef
fj2:    push    0x1111
        lcall   0xF000, OFFSET far4
        # INT n / INT3 / INTO / IRET
        mov     ax, 5
        int     0x40
        int3
        mov     al, 0x7f
        add     al, 1
        into
        mov     al, 1
        add     al, 1
        into
        pushf
        pop     bx
        # #DE: the handler skips the 2-byte div
        mov     cl, 0
        mov     ax, 1234
        div     cl
        mov     ax, 0xffff
        mov     dx, 0xffff
        mov     cx, 1
        div     cx
        # #BR: the handler fixes AX
        mov     word ptr [0x40], 10
        mov     word ptr [0x42], 20
        mov     ax, 25
        bound   ax, [0x40]
        # LxS
        mov     word ptr [0x50], 0x1234
        mov     word ptr [0x52], 0x2000
        mov     dword ptr [0x58], 0x89abcdef
        mov     word ptr [0x5c], 0x3000
        les     di, [0x50]
        lds     si, [0x50]
        mov     ax, 0x1000
        mov     ds, ax
        lfs     ebx, [0x58]
        lgs     cx, [0x50]
        lss     sp, [0x50]
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        # CPUID, SALC
        xor     eax, eax
        cpuid
        # (leaf 1 not compared: QEMU reports its own CPU model there, we report a 486)
        stc
        salc
        clc
        salc
        mov     al, 0
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
far1:   mov     ax, 1
        retf
far2:   mov     ax, 2
        retf
far3:   mov     ax, 3
        .byte   0x66
        retf                                    # (32-bit RETF: the call pushed 32-bit CS:EIP)
far4:   mov     bp, sp
        mov     ax, [bp+4]
        retf    2
h_40:   add     ax, 0x40
        iret
h_int3: mov     dx, 3
        iret
h_into: mov     dx, 4
        iret
h_de:   push    bp
        mov     bp, sp
        add     word ptr [bp+2], 2
        pop     bp
        mov     dx, 0xde
        iret
h_br:   mov     ax, 15
        iret
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
