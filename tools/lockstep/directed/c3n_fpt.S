# Core 3 step 5: x87 throughput. Timed loops of 100 iterations (post codes 0x10.. stamp the cycles); CPI of a section =
# (cycles - loop overhead) / instructions. Sections: 10 loop overhead; 11 FADD st, st(1) (dependent); 12 FMUL st, st(1) (dependent); 13 FADD st(i) independent; 14 FLD m64 / FSTP m64 pairs; 15 FLD m64 x4, FSTP m64 x4; 16 FADD m64 (load-op); 17 FADD + 3 integer ALU; 18 integer ALU only (12); 19 FNSTSW AX after FADD; 1a FSTP m64 then load; 1b FLD m64 / FSTP st(0) pairs; 1c FLD m32 / FSTP st(0) pairs; 1d FMUL m32; 1e filter: FLD m32, FMUL m32, FADDP; 1f FXCH st(1); 20 FCOM, FNSTSW AX, SAHF, JA; 21 FST m64 + 3 integer ALU; 22 FLD m64, FMUL m64, FSTP m64.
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
        mov     esi, 0x30000
        mov     edi, 0x31000
        xor     eax, eax
        xor     ebx, ebx
        xor     edx, edx
        fninit
        mov     ecx, 32
1:      fld1
        fstp    qword ptr [esi+ecx*8-8]
        fld1
        fstp    qword ptr [edi+ecx*8-8]
        dec     ecx
        jnz     1b
        fld1
        fld1
        fldz
        mov     al, 0x10
        out     0x80, al
        mov     ecx, 100
        .p2align 4
40:
        dec     ecx
        jnz     40b
        mov     al, 0x11
        out     0x80, al
        mov     ecx, 100
        .p2align 4
41:
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        fadd    st, st(1)
        dec     ecx
        jnz     41b
        mov     al, 0x12
        out     0x80, al
        mov     ecx, 100
        .p2align 4
42:
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        fmul    st, st(1)
        dec     ecx
        jnz     42b
        mov     al, 0x13
        out     0x80, al
        mov     ecx, 100
        .p2align 4
43:
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        fadd    st(1), st
        fadd    st(2), st
        dec     ecx
        jnz     43b
        mov     al, 0x14
        out     0x80, al
        mov     ecx, 100
        .p2align 4
44:
        fld     qword ptr [esi+0]
        fstp    qword ptr [edi+0]
        fld     qword ptr [esi+8]
        fstp    qword ptr [edi+8]
        fld     qword ptr [esi+16]
        fstp    qword ptr [edi+16]
        fld     qword ptr [esi+24]
        fstp    qword ptr [edi+24]
        fld     qword ptr [esi+32]
        fstp    qword ptr [edi+32]
        fld     qword ptr [esi+40]
        fstp    qword ptr [edi+40]
        fld     qword ptr [esi+48]
        fstp    qword ptr [edi+48]
        fld     qword ptr [esi+56]
        fstp    qword ptr [edi+56]
        dec     ecx
        jnz     44b
        mov     al, 0x15
        out     0x80, al
        mov     ecx, 100
        .p2align 4
45:
        fld     qword ptr [esi+0]
        fld     qword ptr [esi+8]
        fld     qword ptr [esi+16]
        fld     qword ptr [esi+24]
        fstp    qword ptr [edi+0]
        fstp    qword ptr [edi+8]
        fstp    qword ptr [edi+16]
        fstp    qword ptr [edi+24]
        fld     qword ptr [esi+0]
        fld     qword ptr [esi+8]
        fld     qword ptr [esi+16]
        fld     qword ptr [esi+24]
        fstp    qword ptr [edi+0]
        fstp    qword ptr [edi+8]
        fstp    qword ptr [edi+16]
        fstp    qword ptr [edi+24]
        dec     ecx
        jnz     45b
        mov     al, 0x16
        out     0x80, al
        mov     ecx, 100
        .p2align 4
46:
        fadd    qword ptr [esi+0]
        fadd    qword ptr [esi+8]
        fadd    qword ptr [esi+16]
        fadd    qword ptr [esi+24]
        fadd    qword ptr [esi+32]
        fadd    qword ptr [esi+40]
        fadd    qword ptr [esi+48]
        fadd    qword ptr [esi+56]
        fadd    qword ptr [esi+0]
        fadd    qword ptr [esi+8]
        fadd    qword ptr [esi+16]
        fadd    qword ptr [esi+24]
        fadd    qword ptr [esi+32]
        fadd    qword ptr [esi+40]
        fadd    qword ptr [esi+48]
        fadd    qword ptr [esi+56]
        dec     ecx
        jnz     46b
        mov     al, 0x17
        out     0x80, al
        mov     ecx, 100
        .p2align 4
47:
        fadd    st, st(1)
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fadd    st, st(1)
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fadd    st, st(1)
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fadd    st, st(1)
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        dec     ecx
        jnz     47b
        mov     al, 0x18
        out     0x80, al
        mov     ecx, 100
        .p2align 4
48:
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        dec     ecx
        jnz     48b
        mov     al, 0x19
        out     0x80, al
        mov     ecx, 100
        .p2align 4
49:
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        fadd    st, st(1)
        fnstsw  ax
        dec     ecx
        jnz     49b
        mov     al, 0x1a
        out     0x80, al
        mov     ecx, 100
        .p2align 4
50:
        fld     qword ptr [esi]
        fstp    qword ptr [edi]
        mov     eax, [edi]
        add     ebx, eax
        fld     qword ptr [esi]
        fstp    qword ptr [edi]
        mov     eax, [edi]
        add     ebx, eax
        fld     qword ptr [esi]
        fstp    qword ptr [edi]
        mov     eax, [edi]
        add     ebx, eax
        fld     qword ptr [esi]
        fstp    qword ptr [edi]
        mov     eax, [edi]
        add     ebx, eax
        dec     ecx
        jnz     50b
        mov     al, 0x1b
        out     0x80, al
        mov     ecx, 100
        .p2align 4
51:
        fld     qword ptr [esi+0]
        fstp    st(0)
        fld     qword ptr [esi+8]
        fstp    st(0)
        fld     qword ptr [esi+16]
        fstp    st(0)
        fld     qword ptr [esi+24]
        fstp    st(0)
        fld     qword ptr [esi+32]
        fstp    st(0)
        fld     qword ptr [esi+40]
        fstp    st(0)
        fld     qword ptr [esi+48]
        fstp    st(0)
        fld     qword ptr [esi+56]
        fstp    st(0)
        dec     ecx
        jnz     51b
        mov     al, 0x1c
        out     0x80, al
        mov     ecx, 100
        .p2align 4
52:
        fld     dword ptr [esi+4]
        fstp    st(0)
        fld     dword ptr [esi+12]
        fstp    st(0)
        fld     dword ptr [esi+20]
        fstp    st(0)
        fld     dword ptr [esi+28]
        fstp    st(0)
        fld     dword ptr [esi+36]
        fstp    st(0)
        fld     dword ptr [esi+44]
        fstp    st(0)
        fld     dword ptr [esi+52]
        fstp    st(0)
        fld     dword ptr [esi+60]
        fstp    st(0)
        dec     ecx
        jnz     52b
        mov     al, 0x1d
        out     0x80, al
        mov     ecx, 100
        .p2align 4
53:
        fmul    dword ptr [esi+4]
        fmul    dword ptr [esi+12]
        fmul    dword ptr [esi+20]
        fmul    dword ptr [esi+28]
        fmul    dword ptr [esi+36]
        fmul    dword ptr [esi+44]
        fmul    dword ptr [esi+52]
        fmul    dword ptr [esi+60]
        fmul    dword ptr [esi+4]
        fmul    dword ptr [esi+12]
        fmul    dword ptr [esi+20]
        fmul    dword ptr [esi+28]
        fmul    dword ptr [esi+36]
        fmul    dword ptr [esi+44]
        fmul    dword ptr [esi+52]
        fmul    dword ptr [esi+60]
        dec     ecx
        jnz     53b
        mov     al, 0x1e
        out     0x80, al
        mov     ecx, 100
        .p2align 4
54:
        fld     dword ptr [esi+4]
        fmul    dword ptr [edi+4]
        faddp   st(1), st
        fld     dword ptr [esi+12]
        fmul    dword ptr [edi+12]
        faddp   st(1), st
        fld     dword ptr [esi+20]
        fmul    dword ptr [edi+20]
        faddp   st(1), st
        fld     dword ptr [esi+28]
        fmul    dword ptr [edi+28]
        faddp   st(1), st
        fld     dword ptr [esi+36]
        fmul    dword ptr [edi+36]
        faddp   st(1), st
        fxch    st(1)
        dec     ecx
        jnz     54b
        mov     al, 0x1f
        out     0x80, al
        mov     ecx, 100
        .p2align 4
55:
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        fxch    st(1)
        dec     ecx
        jnz     55b
        mov     al, 0x20
        out     0x80, al
        mov     ecx, 100
        .p2align 4
56:
        fcom    st(1)
        fnstsw  ax
        sahf
        ja      1f
1:
        fcom    st(1)
        fnstsw  ax
        sahf
        ja      1f
1:
        fcom    st(1)
        fnstsw  ax
        sahf
        ja      1f
1:
        fcom    st(1)
        fnstsw  ax
        sahf
        ja      1f
1:
        dec     ecx
        jnz     56b
        mov     al, 0x21
        out     0x80, al
        mov     ecx, 100
        .p2align 4
57:
        fst     qword ptr [edi+0]
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fst     qword ptr [edi+8]
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fst     qword ptr [edi+16]
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        fst     qword ptr [edi+24]
        add     eax, 1
        add     ebx, 1
        add     edx, 1
        dec     ecx
        jnz     57b
        mov     al, 0x22
        out     0x80, al
        mov     ecx, 100
        .p2align 4
58:
        fld     qword ptr [esi+0]
        fmul    qword ptr [esi+8]
        fstp    qword ptr [edi+0]
        fld     qword ptr [esi+8]
        fmul    qword ptr [esi+16]
        fstp    qword ptr [edi+8]
        fld     qword ptr [esi+16]
        fmul    qword ptr [esi+24]
        fstp    qword ptr [edi+16]
        fld     qword ptr [esi+24]
        fmul    qword ptr [esi+32]
        fstp    qword ptr [edi+24]
        fld     qword ptr [esi+32]
        fmul    qword ptr [esi+40]
        fstp    qword ptr [edi+32]
        fxch    st(1)
        dec     ecx
        jnz     58b
        mov     al, 0x23
        out     0x80, al
        fnstsw  ax
        mov     ebx, eax
        fstp    qword ptr [edi]
        mov     eax, [edi]
        mov     edx, [edi+4]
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
