# x87 comparisons vs QEMU: FCOMP m64, FCOM ST(1), FUCOM, FTST (FNSTSW AX), and FST m32 (single rounding) - generated
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .text
_start: cli
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdt    cs:[gdtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        .byte   0x66, 0xEA
        .long   B + pm32
        .word   0x08
        .code32
pm32:   mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000

        fninit
        fld     qword ptr [B + c1]
        fld     qword ptr [B + c0]
        fcom    qword ptr [B + c1]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c3]
        fld     qword ptr [B + c2]
        fcom    qword ptr [B + c3]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c5]
        fld     qword ptr [B + c4]
        fcom    qword ptr [B + c5]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c7]
        fld     qword ptr [B + c6]
        fcom    qword ptr [B + c7]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c9]
        fld     qword ptr [B + c8]
        fcom    qword ptr [B + c9]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c11]
        fld     qword ptr [B + c10]
        fcom    qword ptr [B + c11]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c13]
        fld     qword ptr [B + c12]
        fcom    qword ptr [B + c13]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c15]
        fld     qword ptr [B + c14]
        fcom    qword ptr [B + c15]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c17]
        fld     qword ptr [B + c16]
        fcom    qword ptr [B + c17]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c19]
        fld     qword ptr [B + c18]
        fcom    qword ptr [B + c19]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c21]
        fld     qword ptr [B + c20]
        fcom    qword ptr [B + c21]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c23]
        fld     qword ptr [B + c22]
        fcom    qword ptr [B + c23]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c25]
        fld     qword ptr [B + c24]
        fcom    qword ptr [B + c25]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c27]
        fld     qword ptr [B + c26]
        fcom    qword ptr [B + c27]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c29]
        fld     qword ptr [B + c28]
        fcom    qword ptr [B + c29]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c31]
        fld     qword ptr [B + c30]
        fcom    qword ptr [B + c31]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c33]
        fld     qword ptr [B + c32]
        fcom    qword ptr [B + c33]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c35]
        fld     qword ptr [B + c34]
        fcom    qword ptr [B + c35]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c37]
        fld     qword ptr [B + c36]
        fcom    qword ptr [B + c37]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c39]
        fld     qword ptr [B + c38]
        fcom    qword ptr [B + c39]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c41]
        fld     qword ptr [B + c40]
        fcom    qword ptr [B + c41]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c43]
        fld     qword ptr [B + c42]
        fcom    qword ptr [B + c43]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c45]
        fld     qword ptr [B + c44]
        fcom    qword ptr [B + c45]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c47]
        fld     qword ptr [B + c46]
        fcom    qword ptr [B + c47]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c49]
        fld     qword ptr [B + c48]
        fcom    qword ptr [B + c49]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c51]
        fld     qword ptr [B + c50]
        fcom    qword ptr [B + c51]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c53]
        fld     qword ptr [B + c52]
        fcom    qword ptr [B + c53]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c55]
        fld     qword ptr [B + c54]
        fcom    qword ptr [B + c55]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c57]
        fld     qword ptr [B + c56]
        fcom    qword ptr [B + c57]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c59]
        fld     qword ptr [B + c58]
        fcom    qword ptr [B + c59]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c61]
        fld     qword ptr [B + c60]
        fcom    qword ptr [B + c61]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c63]
        fld     qword ptr [B + c62]
        fcom    qword ptr [B + c63]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c65]
        fld     qword ptr [B + c64]
        fcom    qword ptr [B + c65]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c67]
        fld     qword ptr [B + c66]
        fcom    qword ptr [B + c67]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c69]
        fld     qword ptr [B + c68]
        fcom    qword ptr [B + c69]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c71]
        fld     qword ptr [B + c70]
        fcom    qword ptr [B + c71]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c73]
        fld     qword ptr [B + c72]
        fcom    qword ptr [B + c73]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c75]
        fld     qword ptr [B + c74]
        fcom    qword ptr [B + c75]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c77]
        fld     qword ptr [B + c76]
        fcom    qword ptr [B + c77]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c79]
        fld     qword ptr [B + c78]
        fcom    qword ptr [B + c79]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c81]
        fld     qword ptr [B + c80]
        fcom    qword ptr [B + c81]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c83]
        fld     qword ptr [B + c82]
        fcom    qword ptr [B + c83]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c85]
        fld     qword ptr [B + c84]
        fcom    qword ptr [B + c85]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c87]
        fld     qword ptr [B + c86]
        fcom    qword ptr [B + c87]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c89]
        fld     qword ptr [B + c88]
        fcom    qword ptr [B + c89]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c91]
        fld     qword ptr [B + c90]
        fcom    qword ptr [B + c91]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c93]
        fld     qword ptr [B + c92]
        fcom    qword ptr [B + c93]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c95]
        fld     qword ptr [B + c94]
        fcom    qword ptr [B + c95]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c97]
        fld     qword ptr [B + c96]
        fcom    qword ptr [B + c97]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c99]
        fld     qword ptr [B + c98]
        fcom    qword ptr [B + c99]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c101]
        fld     qword ptr [B + c100]
        fcom    qword ptr [B + c101]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c103]
        fld     qword ptr [B + c102]
        fcom    qword ptr [B + c103]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c105]
        fld     qword ptr [B + c104]
        fcom    qword ptr [B + c105]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c107]
        fld     qword ptr [B + c106]
        fcom    qword ptr [B + c107]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c109]
        fld     qword ptr [B + c108]
        fcom    qword ptr [B + c109]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c111]
        fld     qword ptr [B + c110]
        fcom    qword ptr [B + c111]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c113]
        fld     qword ptr [B + c112]
        fcom    qword ptr [B + c113]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c115]
        fld     qword ptr [B + c114]
        fcom    qword ptr [B + c115]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c117]
        fld     qword ptr [B + c116]
        fcom    qword ptr [B + c117]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c119]
        fld     qword ptr [B + c118]
        fcom    qword ptr [B + c119]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c121]
        fld     qword ptr [B + c120]
        fcom    qword ptr [B + c121]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c123]
        fld     qword ptr [B + c122]
        fcom    qword ptr [B + c123]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c125]
        fld     qword ptr [B + c124]
        fcom    qword ptr [B + c125]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c127]
        fld     qword ptr [B + c126]
        fcom    qword ptr [B + c127]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c129]
        fld     qword ptr [B + c128]
        fcom    qword ptr [B + c129]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c131]
        fld     qword ptr [B + c130]
        fcom    qword ptr [B + c131]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c133]
        fld     qword ptr [B + c132]
        fcom    qword ptr [B + c133]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c135]
        fld     qword ptr [B + c134]
        fcom    qword ptr [B + c135]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c137]
        fld     qword ptr [B + c136]
        fcom    qword ptr [B + c137]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c139]
        fld     qword ptr [B + c138]
        fcom    qword ptr [B + c139]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c141]
        fld     qword ptr [B + c140]
        fcom    qword ptr [B + c141]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c143]
        fld     qword ptr [B + c142]
        fcom    qword ptr [B + c143]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c145]
        fld     qword ptr [B + c144]
        fcom    qword ptr [B + c145]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c147]
        fld     qword ptr [B + c146]
        fcom    qword ptr [B + c147]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c149]
        fld     qword ptr [B + c148]
        fcom    qword ptr [B + c149]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c151]
        fld     qword ptr [B + c150]
        fcom    qword ptr [B + c151]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c153]
        fld     qword ptr [B + c152]
        fcom    qword ptr [B + c153]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c155]
        fld     qword ptr [B + c154]
        fcom    qword ptr [B + c155]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c157]
        fld     qword ptr [B + c156]
        fcom    qword ptr [B + c157]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c159]
        fld     qword ptr [B + c158]
        fcom    qword ptr [B + c159]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c161]
        fld     qword ptr [B + c160]
        fcom    qword ptr [B + c161]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c163]
        fld     qword ptr [B + c162]
        fcom    qword ptr [B + c163]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c165]
        fld     qword ptr [B + c164]
        fcom    qword ptr [B + c165]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c167]
        fld     qword ptr [B + c166]
        fcom    qword ptr [B + c167]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c169]
        fld     qword ptr [B + c168]
        fcom    qword ptr [B + c169]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c171]
        fld     qword ptr [B + c170]
        fcom    qword ptr [B + c171]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c173]
        fld     qword ptr [B + c172]
        fcom    qword ptr [B + c173]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c175]
        fld     qword ptr [B + c174]
        fcom    qword ptr [B + c175]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c177]
        fld     qword ptr [B + c176]
        fcom    qword ptr [B + c177]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c179]
        fld     qword ptr [B + c178]
        fcom    qword ptr [B + c179]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c181]
        fld     qword ptr [B + c180]
        fcom    qword ptr [B + c181]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c183]
        fld     qword ptr [B + c182]
        fcom    qword ptr [B + c183]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c185]
        fld     qword ptr [B + c184]
        fcom    qword ptr [B + c185]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c187]
        fld     qword ptr [B + c186]
        fcom    qword ptr [B + c187]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c189]
        fld     qword ptr [B + c188]
        fcom    qword ptr [B + c189]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c191]
        fld     qword ptr [B + c190]
        fcom    qword ptr [B + c191]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c193]
        fld     qword ptr [B + c192]
        fcom    qword ptr [B + c193]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c195]
        fld     qword ptr [B + c194]
        fcom    qword ptr [B + c195]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c197]
        fld     qword ptr [B + c196]
        fcom    qword ptr [B + c197]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c199]
        fld     qword ptr [B + c198]
        fcom    qword ptr [B + c199]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c201]
        fld     qword ptr [B + c200]
        fcom    qword ptr [B + c201]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c203]
        fld     qword ptr [B + c202]
        fcom    qword ptr [B + c203]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c205]
        fld     qword ptr [B + c204]
        fcom    qword ptr [B + c205]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c207]
        fld     qword ptr [B + c206]
        fcom    qword ptr [B + c207]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c209]
        fld     qword ptr [B + c208]
        fcom    qword ptr [B + c209]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c211]
        fld     qword ptr [B + c210]
        fcom    qword ptr [B + c211]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c213]
        fld     qword ptr [B + c212]
        fcom    qword ptr [B + c213]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c215]
        fld     qword ptr [B + c214]
        fcom    qword ptr [B + c215]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c217]
        fld     qword ptr [B + c216]
        fcom    qword ptr [B + c217]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c219]
        fld     qword ptr [B + c218]
        fcom    qword ptr [B + c219]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c221]
        fld     qword ptr [B + c220]
        fcom    qword ptr [B + c221]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c223]
        fld     qword ptr [B + c222]
        fcom    qword ptr [B + c223]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c225]
        fld     qword ptr [B + c224]
        fcom    qword ptr [B + c225]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c227]
        fld     qword ptr [B + c226]
        fcom    qword ptr [B + c227]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c229]
        fld     qword ptr [B + c228]
        fcom    qword ptr [B + c229]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c231]
        fld     qword ptr [B + c230]
        fcom    qword ptr [B + c231]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c233]
        fld     qword ptr [B + c232]
        fcom    qword ptr [B + c233]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c235]
        fld     qword ptr [B + c234]
        fcom    qword ptr [B + c235]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c237]
        fld     qword ptr [B + c236]
        fcom    qword ptr [B + c237]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c239]
        fld     qword ptr [B + c238]
        fcom    qword ptr [B + c239]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c241]
        fld     qword ptr [B + c240]
        fcom    qword ptr [B + c241]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c243]
        fld     qword ptr [B + c242]
        fcom    qword ptr [B + c243]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c245]
        fld     qword ptr [B + c244]
        fcom    qword ptr [B + c245]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c247]
        fld     qword ptr [B + c246]
        fcom    qword ptr [B + c247]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c249]
        fld     qword ptr [B + c248]
        fcom    qword ptr [B + c249]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c251]
        fld     qword ptr [B + c250]
        fcom    qword ptr [B + c251]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c253]
        fld     qword ptr [B + c252]
        fcom    qword ptr [B + c253]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c255]
        fld     qword ptr [B + c254]
        fcom    qword ptr [B + c255]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c257]
        fld     qword ptr [B + c256]
        fcom    qword ptr [B + c257]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c259]
        fld     qword ptr [B + c258]
        fcom    qword ptr [B + c259]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c261]
        fld     qword ptr [B + c260]
        fcom    qword ptr [B + c261]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c263]
        fld     qword ptr [B + c262]
        fcom    qword ptr [B + c263]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c265]
        fld     qword ptr [B + c264]
        fcom    qword ptr [B + c265]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c267]
        fld     qword ptr [B + c266]
        fcom    qword ptr [B + c267]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c269]
        fld     qword ptr [B + c268]
        fcom    qword ptr [B + c269]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c271]
        fld     qword ptr [B + c270]
        fcom    qword ptr [B + c271]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c273]
        fld     qword ptr [B + c272]
        fcom    qword ptr [B + c273]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c275]
        fld     qword ptr [B + c274]
        fcom    qword ptr [B + c275]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c277]
        fld     qword ptr [B + c276]
        fcom    qword ptr [B + c277]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c279]
        fld     qword ptr [B + c278]
        fcom    qword ptr [B + c279]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c281]
        fld     qword ptr [B + c280]
        fcom    qword ptr [B + c281]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c283]
        fld     qword ptr [B + c282]
        fcom    qword ptr [B + c283]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c285]
        fld     qword ptr [B + c284]
        fcom    qword ptr [B + c285]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c287]
        fld     qword ptr [B + c286]
        fcom    qword ptr [B + c287]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c289]
        fld     qword ptr [B + c288]
        fcom    qword ptr [B + c289]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c291]
        fld     qword ptr [B + c290]
        fcom    qword ptr [B + c291]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c293]
        fld     qword ptr [B + c292]
        fcom    qword ptr [B + c293]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c295]
        fld     qword ptr [B + c294]
        fcom    qword ptr [B + c295]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c297]
        fld     qword ptr [B + c296]
        fcom    qword ptr [B + c297]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c299]
        fld     qword ptr [B + c298]
        fcom    qword ptr [B + c299]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c301]
        fld     qword ptr [B + c300]
        fcom    qword ptr [B + c301]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c303]
        fld     qword ptr [B + c302]
        fcom    qword ptr [B + c303]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c305]
        fld     qword ptr [B + c304]
        fcom    qword ptr [B + c305]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c307]
        fld     qword ptr [B + c306]
        fcom    qword ptr [B + c307]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c309]
        fld     qword ptr [B + c308]
        fcom    qword ptr [B + c309]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c311]
        fld     qword ptr [B + c310]
        fcom    qword ptr [B + c311]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c313]
        fld     qword ptr [B + c312]
        fcom    qword ptr [B + c313]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c315]
        fld     qword ptr [B + c314]
        fcom    qword ptr [B + c315]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c317]
        fld     qword ptr [B + c316]
        fcom    qword ptr [B + c317]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c319]
        fld     qword ptr [B + c318]
        fcom    qword ptr [B + c319]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c321]
        fld     qword ptr [B + c320]
        fcom    qword ptr [B + c321]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c323]
        fld     qword ptr [B + c322]
        fcom    qword ptr [B + c323]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c325]
        fld     qword ptr [B + c324]
        fcom    qword ptr [B + c325]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c327]
        fld     qword ptr [B + c326]
        fcom    qword ptr [B + c327]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c329]
        fld     qword ptr [B + c328]
        fcom    qword ptr [B + c329]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c331]
        fld     qword ptr [B + c330]
        fcom    qword ptr [B + c331]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c333]
        fld     qword ptr [B + c332]
        fcom    qword ptr [B + c333]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c335]
        fld     qword ptr [B + c334]
        fcom    qword ptr [B + c335]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c337]
        fld     qword ptr [B + c336]
        fcom    qword ptr [B + c337]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c339]
        fld     qword ptr [B + c338]
        fcom    qword ptr [B + c339]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c341]
        fld     qword ptr [B + c340]
        fcom    qword ptr [B + c341]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c343]
        fld     qword ptr [B + c342]
        fcom    qword ptr [B + c343]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c345]
        fld     qword ptr [B + c344]
        fcom    qword ptr [B + c345]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c347]
        fld     qword ptr [B + c346]
        fcom    qword ptr [B + c347]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c349]
        fld     qword ptr [B + c348]
        fcom    qword ptr [B + c349]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c351]
        fld     qword ptr [B + c350]
        fcom    qword ptr [B + c351]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c353]
        fld     qword ptr [B + c352]
        fcom    qword ptr [B + c353]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c355]
        fld     qword ptr [B + c354]
        fcom    qword ptr [B + c355]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c357]
        fld     qword ptr [B + c356]
        fcom    qword ptr [B + c357]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c359]
        fld     qword ptr [B + c358]
        fcom    qword ptr [B + c359]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c361]
        fld     qword ptr [B + c360]
        fcom    qword ptr [B + c361]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c363]
        fld     qword ptr [B + c362]
        fcom    qword ptr [B + c363]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c365]
        fld     qword ptr [B + c364]
        fcom    qword ptr [B + c365]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c367]
        fld     qword ptr [B + c366]
        fcom    qword ptr [B + c367]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c369]
        fld     qword ptr [B + c368]
        fcom    qword ptr [B + c369]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c371]
        fld     qword ptr [B + c370]
        fcom    qword ptr [B + c371]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c373]
        fld     qword ptr [B + c372]
        fcom    qword ptr [B + c373]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c375]
        fld     qword ptr [B + c374]
        fcom    qword ptr [B + c375]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c377]
        fld     qword ptr [B + c376]
        fcom    qword ptr [B + c377]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c379]
        fld     qword ptr [B + c378]
        fcom    qword ptr [B + c379]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c381]
        fld     qword ptr [B + c380]
        fcom    qword ptr [B + c381]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c383]
        fld     qword ptr [B + c382]
        fcom    qword ptr [B + c383]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c385]
        fld     qword ptr [B + c384]
        fcom    qword ptr [B + c385]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c387]
        fld     qword ptr [B + c386]
        fcom    qword ptr [B + c387]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c389]
        fld     qword ptr [B + c388]
        fcom    qword ptr [B + c389]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c391]
        fld     qword ptr [B + c390]
        fcom    qword ptr [B + c391]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c393]
        fld     qword ptr [B + c392]
        fcom    qword ptr [B + c393]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c395]
        fld     qword ptr [B + c394]
        fcom    qword ptr [B + c395]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c397]
        fld     qword ptr [B + c396]
        fcom    qword ptr [B + c397]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c399]
        fld     qword ptr [B + c398]
        fcom    qword ptr [B + c399]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c401]
        fld     qword ptr [B + c400]
        fcom    qword ptr [B + c401]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c403]
        fld     qword ptr [B + c402]
        fcom    qword ptr [B + c403]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c405]
        fld     qword ptr [B + c404]
        fcom    qword ptr [B + c405]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c407]
        fld     qword ptr [B + c406]
        fcom    qword ptr [B + c407]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c409]
        fld     qword ptr [B + c408]
        fcom    qword ptr [B + c409]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c411]
        fld     qword ptr [B + c410]
        fcom    qword ptr [B + c411]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c413]
        fld     qword ptr [B + c412]
        fcom    qword ptr [B + c413]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c415]
        fld     qword ptr [B + c414]
        fcom    qword ptr [B + c415]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c417]
        fld     qword ptr [B + c416]
        fcom    qword ptr [B + c417]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c419]
        fld     qword ptr [B + c418]
        fcom    qword ptr [B + c419]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c421]
        fld     qword ptr [B + c420]
        fcom    qword ptr [B + c421]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c423]
        fld     qword ptr [B + c422]
        fcom    qword ptr [B + c423]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c425]
        fld     qword ptr [B + c424]
        fcom    qword ptr [B + c425]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c427]
        fld     qword ptr [B + c426]
        fcom    qword ptr [B + c427]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c429]
        fld     qword ptr [B + c428]
        fcom    qword ptr [B + c429]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c431]
        fld     qword ptr [B + c430]
        fcom    qword ptr [B + c431]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c433]
        fld     qword ptr [B + c432]
        fcom    qword ptr [B + c433]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c435]
        fld     qword ptr [B + c434]
        fcom    qword ptr [B + c435]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c437]
        fld     qword ptr [B + c436]
        fcom    qword ptr [B + c437]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c439]
        fld     qword ptr [B + c438]
        fcom    qword ptr [B + c439]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c441]
        fld     qword ptr [B + c440]
        fcom    qword ptr [B + c441]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c443]
        fld     qword ptr [B + c442]
        fcom    qword ptr [B + c443]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c445]
        fld     qword ptr [B + c444]
        fcom    qword ptr [B + c445]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c447]
        fld     qword ptr [B + c446]
        fcom    qword ptr [B + c447]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c449]
        fld     qword ptr [B + c448]
        fcom    qword ptr [B + c449]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c451]
        fld     qword ptr [B + c450]
        fcom    qword ptr [B + c451]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c453]
        fld     qword ptr [B + c452]
        fcom    qword ptr [B + c453]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c455]
        fld     qword ptr [B + c454]
        fcom    qword ptr [B + c455]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c457]
        fld     qword ptr [B + c456]
        fcom    qword ptr [B + c457]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c459]
        fld     qword ptr [B + c458]
        fcom    qword ptr [B + c459]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c461]
        fld     qword ptr [B + c460]
        fcom    qword ptr [B + c461]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c463]
        fld     qword ptr [B + c462]
        fcom    qword ptr [B + c463]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c465]
        fld     qword ptr [B + c464]
        fcom    qword ptr [B + c465]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c467]
        fld     qword ptr [B + c466]
        fcom    qword ptr [B + c467]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c469]
        fld     qword ptr [B + c468]
        fcom    qword ptr [B + c469]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c471]
        fld     qword ptr [B + c470]
        fcom    qword ptr [B + c471]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c473]
        fld     qword ptr [B + c472]
        fcom    qword ptr [B + c473]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c475]
        fld     qword ptr [B + c474]
        fcom    qword ptr [B + c475]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c477]
        fld     qword ptr [B + c476]
        fcom    qword ptr [B + c477]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c479]
        fld     qword ptr [B + c478]
        fcom    qword ptr [B + c479]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c481]
        fld     qword ptr [B + c480]
        fcom    qword ptr [B + c481]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c483]
        fld     qword ptr [B + c482]
        fcom    qword ptr [B + c483]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c485]
        fld     qword ptr [B + c484]
        fcom    qword ptr [B + c485]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c487]
        fld     qword ptr [B + c486]
        fcom    qword ptr [B + c487]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c489]
        fld     qword ptr [B + c488]
        fcom    qword ptr [B + c489]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c491]
        fld     qword ptr [B + c490]
        fcom    qword ptr [B + c491]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c493]
        fld     qword ptr [B + c492]
        fcom    qword ptr [B + c493]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c495]
        fld     qword ptr [B + c494]
        fcom    qword ptr [B + c495]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c497]
        fld     qword ptr [B + c496]
        fcom    qword ptr [B + c497]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c499]
        fld     qword ptr [B + c498]
        fcom    qword ptr [B + c499]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c501]
        fld     qword ptr [B + c500]
        fcom    qword ptr [B + c501]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c503]
        fld     qword ptr [B + c502]
        fcom    qword ptr [B + c503]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c505]
        fld     qword ptr [B + c504]
        fcom    qword ptr [B + c505]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c507]
        fld     qword ptr [B + c506]
        fcom    qword ptr [B + c507]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c509]
        fld     qword ptr [B + c508]
        fcom    qword ptr [B + c509]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c511]
        fld     qword ptr [B + c510]
        fcom    qword ptr [B + c511]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c513]
        fld     qword ptr [B + c512]
        fcom    qword ptr [B + c513]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c515]
        fld     qword ptr [B + c514]
        fcom    qword ptr [B + c515]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c517]
        fld     qword ptr [B + c516]
        fcom    qword ptr [B + c517]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c519]
        fld     qword ptr [B + c518]
        fcom    qword ptr [B + c519]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c521]
        fld     qword ptr [B + c520]
        fcom    qword ptr [B + c521]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c523]
        fld     qword ptr [B + c522]
        fcom    qword ptr [B + c523]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c525]
        fld     qword ptr [B + c524]
        fcom    qword ptr [B + c525]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c527]
        fld     qword ptr [B + c526]
        fcom    qword ptr [B + c527]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c529]
        fld     qword ptr [B + c528]
        fcom    qword ptr [B + c529]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c531]
        fld     qword ptr [B + c530]
        fcom    qword ptr [B + c531]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c533]
        fld     qword ptr [B + c532]
        fcom    qword ptr [B + c533]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c535]
        fld     qword ptr [B + c534]
        fcom    qword ptr [B + c535]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c537]
        fld     qword ptr [B + c536]
        fcom    qword ptr [B + c537]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c539]
        fld     qword ptr [B + c538]
        fcom    qword ptr [B + c539]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c541]
        fld     qword ptr [B + c540]
        fcom    qword ptr [B + c541]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c543]
        fld     qword ptr [B + c542]
        fcom    qword ptr [B + c543]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c545]
        fld     qword ptr [B + c544]
        fcom    qword ptr [B + c545]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c547]
        fld     qword ptr [B + c546]
        fcom    qword ptr [B + c547]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c549]
        fld     qword ptr [B + c548]
        fcom    qword ptr [B + c549]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c551]
        fld     qword ptr [B + c550]
        fcom    qword ptr [B + c551]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c553]
        fld     qword ptr [B + c552]
        fcom    qword ptr [B + c553]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c555]
        fld     qword ptr [B + c554]
        fcom    qword ptr [B + c555]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c557]
        fld     qword ptr [B + c556]
        fcom    qword ptr [B + c557]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c559]
        fld     qword ptr [B + c558]
        fcom    qword ptr [B + c559]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c561]
        fld     qword ptr [B + c560]
        fcom    qword ptr [B + c561]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c563]
        fld     qword ptr [B + c562]
        fcom    qword ptr [B + c563]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c565]
        fld     qword ptr [B + c564]
        fcom    qword ptr [B + c565]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c567]
        fld     qword ptr [B + c566]
        fcom    qword ptr [B + c567]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c569]
        fld     qword ptr [B + c568]
        fcom    qword ptr [B + c569]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c571]
        fld     qword ptr [B + c570]
        fcom    qword ptr [B + c571]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c573]
        fld     qword ptr [B + c572]
        fcom    qword ptr [B + c573]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c575]
        fld     qword ptr [B + c574]
        fcom    qword ptr [B + c575]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c577]
        fld     qword ptr [B + c576]
        fcom    qword ptr [B + c577]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c579]
        fld     qword ptr [B + c578]
        fcom    qword ptr [B + c579]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c581]
        fld     qword ptr [B + c580]
        fcom    qword ptr [B + c581]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c583]
        fld     qword ptr [B + c582]
        fcom    qword ptr [B + c583]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c585]
        fld     qword ptr [B + c584]
        fcom    qword ptr [B + c585]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c587]
        fld     qword ptr [B + c586]
        fcom    qword ptr [B + c587]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c589]
        fld     qword ptr [B + c588]
        fcom    qword ptr [B + c589]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c591]
        fld     qword ptr [B + c590]
        fcom    qword ptr [B + c591]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c593]
        fld     qword ptr [B + c592]
        fcom    qword ptr [B + c593]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c595]
        fld     qword ptr [B + c594]
        fcom    qword ptr [B + c595]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c597]
        fld     qword ptr [B + c596]
        fcom    qword ptr [B + c597]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fld     qword ptr [B + c599]
        fld     qword ptr [B + c598]
        fcom    qword ptr [B + c599]
        fnstsw  ax
        mov     ebx, eax
        fcom    st(1)
        fnstsw  ax
        mov     ecx, eax
        fucom   st(1)
        fnstsw  ax
        mov     edx, eax
        ftst
        fnstsw  ax
        mov     esi, eax
        fst     dword ptr [0x5030]
        mov     edi, [0x5030]
        fcompp
        fnstsw  ax
        fnclex
        fninit
        .byte   0xEA
        .long   rm16
        .word   0x30
        .code16
rm16:   mov     ax, 0x38
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        ljmp    0xF000, OFFSET 2f
2:      xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x7000
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done
        .p2align 3
c0:     .double -9.524089298036277
c1:     .double -9.524089298036277
c2:     .double -9.524089298036277
c3:     .double -48.473527582247435
c4:     .double -9.524089298036277
c5:     .double -0.916239327260308
c6:     .double -9.524089298036277
c7:     .double -0.00088089778966229
c8:     .double -9.524089298036277
c9:     .double -0.005327087247328206
c10:     .double -9.524089298036277
c11:     .double 0.041561924299589895
c12:     .double -9.524089298036277
c13:     .double -1.0
c14:     .double -9.524089298036277
c15:     .double 1.0000000000000002
c16:     .double 713726.0127694991
c17:     .double 713726.0127694991
c18:     .double 713726.0127694991
c19:     .double 5.859537450399053e-06
c20:     .double 713726.0127694991
c21:     .double 9295.155622511335
c22:     .double 713726.0127694991
c23:     .double 759.1299450687021
c24:     .double 713726.0127694991
c25:     .double -4.536955864167247
c26:     .double 713726.0127694991
c27:     .double 0.0
c28:     .double 713726.0127694991
c29:     .double 8.691694759794e-311
c30:     .double 713726.0127694991
c31:     .double 0.9999999999999999
c32:     .double -6.8699859800453345
c33:     .double -6.8699859800453345
c34:     .double -6.8699859800453345
c35:     .double -1.068136944860032e-05
c36:     .double -6.8699859800453345
c37:     .double 4778.317602807685
c38:     .double -6.8699859800453345
c39:     .double -9.398348215504228
c40:     .double -6.8699859800453345
c41:     .double -8300.22477249356
c42:     .double -6.8699859800453345
c43:     .double -0.0
c44:     .double -6.8699859800453345
c45:     .double -8.691694759794e-311
c46:     .double -6.8699859800453345
c47:     .double 3.0
c48:     .double 0.0007100912718085173
c49:     .double 0.0007100912718085173
c50:     .double 0.0007100912718085173
c51:     .double -818658.9250163212
c52:     .double 0.0007100912718085173
c53:     .double -6.85011809719675e-07
c54:     .double 0.0007100912718085173
c55:     .double -347.4132949034705
c56:     .double 0.0007100912718085173
c57:     .double -44.36742006722283
c58:     .double 0.0007100912718085173
c59:     .double 1.0
c60:     .double 0.0007100912718085173
c61:     .double inf
c62:     .double 0.0007100912718085173
c63:     .double 3.0
c64:     .double -63.06793122902468
c65:     .double -63.06793122902468
c66:     .double -63.06793122902468
c67:     .double 7807.609840249787
c68:     .double -63.06793122902468
c69:     .double 6.634032506999562e-06
c70:     .double -63.06793122902468
c71:     .double 68.4854257037064
c72:     .double -63.06793122902468
c73:     .double 9.913832833123984e-06
c74:     .double -63.06793122902468
c75:     .double 1.0
c76:     .double -63.06793122902468
c77:     .double -inf
c78:     .double -48.473527582247435
c79:     .double -9.524089298036277
c80:     .double -48.473527582247435
c81:     .double -48.473527582247435
c82:     .double -48.473527582247435
c83:     .double -0.916239327260308
c84:     .double -48.473527582247435
c85:     .double -0.00088089778966229
c86:     .double -48.473527582247435
c87:     .double -0.005327087247328206
c88:     .double -48.473527582247435
c89:     .double 0.041561924299589895
c90:     .double -48.473527582247435
c91:     .double -1.0
c92:     .double -48.473527582247435
c93:     .double 1.0000000000000002
c94:     .double 5.859537450399053e-06
c95:     .double 713726.0127694991
c96:     .double 5.859537450399053e-06
c97:     .double 5.859537450399053e-06
c98:     .double 5.859537450399053e-06
c99:     .double 9295.155622511335
c100:     .double 5.859537450399053e-06
c101:     .double 759.1299450687021
c102:     .double 5.859537450399053e-06
c103:     .double -4.536955864167247
c104:     .double 5.859537450399053e-06
c105:     .double 0.0
c106:     .double 5.859537450399053e-06
c107:     .double 8.691694759794e-311
c108:     .double 5.859537450399053e-06
c109:     .double 0.9999999999999999
c110:     .double -1.068136944860032e-05
c111:     .double -6.8699859800453345
c112:     .double -1.068136944860032e-05
c113:     .double -1.068136944860032e-05
c114:     .double -1.068136944860032e-05
c115:     .double 4778.317602807685
c116:     .double -1.068136944860032e-05
c117:     .double -9.398348215504228
c118:     .double -1.068136944860032e-05
c119:     .double -8300.22477249356
c120:     .double -1.068136944860032e-05
c121:     .double -0.0
c122:     .double -1.068136944860032e-05
c123:     .double -8.691694759794e-311
c124:     .double -1.068136944860032e-05
c125:     .double 3.0
c126:     .double -818658.9250163212
c127:     .double 0.0007100912718085173
c128:     .double -818658.9250163212
c129:     .double -818658.9250163212
c130:     .double -818658.9250163212
c131:     .double -6.85011809719675e-07
c132:     .double -818658.9250163212
c133:     .double -347.4132949034705
c134:     .double -818658.9250163212
c135:     .double -44.36742006722283
c136:     .double -818658.9250163212
c137:     .double 1.0
c138:     .double -818658.9250163212
c139:     .double inf
c140:     .double -818658.9250163212
c141:     .double 3.0
c142:     .double 7807.609840249787
c143:     .double -63.06793122902468
c144:     .double 7807.609840249787
c145:     .double 7807.609840249787
c146:     .double 7807.609840249787
c147:     .double 6.634032506999562e-06
c148:     .double 7807.609840249787
c149:     .double 68.4854257037064
c150:     .double 7807.609840249787
c151:     .double 9.913832833123984e-06
c152:     .double 7807.609840249787
c153:     .double 1.0
c154:     .double 7807.609840249787
c155:     .double -inf
c156:     .double -0.916239327260308
c157:     .double -9.524089298036277
c158:     .double -0.916239327260308
c159:     .double -48.473527582247435
c160:     .double -0.916239327260308
c161:     .double -0.916239327260308
c162:     .double -0.916239327260308
c163:     .double -0.00088089778966229
c164:     .double -0.916239327260308
c165:     .double -0.005327087247328206
c166:     .double -0.916239327260308
c167:     .double 0.041561924299589895
c168:     .double -0.916239327260308
c169:     .double -1.0
c170:     .double -0.916239327260308
c171:     .double 1.0000000000000002
c172:     .double 9295.155622511335
c173:     .double 713726.0127694991
c174:     .double 9295.155622511335
c175:     .double 5.859537450399053e-06
c176:     .double 9295.155622511335
c177:     .double 9295.155622511335
c178:     .double 9295.155622511335
c179:     .double 759.1299450687021
c180:     .double 9295.155622511335
c181:     .double -4.536955864167247
c182:     .double 9295.155622511335
c183:     .double 0.0
c184:     .double 9295.155622511335
c185:     .double 8.691694759794e-311
c186:     .double 9295.155622511335
c187:     .double 0.9999999999999999
c188:     .double 4778.317602807685
c189:     .double -6.8699859800453345
c190:     .double 4778.317602807685
c191:     .double -1.068136944860032e-05
c192:     .double 4778.317602807685
c193:     .double 4778.317602807685
c194:     .double 4778.317602807685
c195:     .double -9.398348215504228
c196:     .double 4778.317602807685
c197:     .double -8300.22477249356
c198:     .double 4778.317602807685
c199:     .double -0.0
c200:     .double 4778.317602807685
c201:     .double -8.691694759794e-311
c202:     .double 4778.317602807685
c203:     .double 3.0
c204:     .double -6.85011809719675e-07
c205:     .double 0.0007100912718085173
c206:     .double -6.85011809719675e-07
c207:     .double -818658.9250163212
c208:     .double -6.85011809719675e-07
c209:     .double -6.85011809719675e-07
c210:     .double -6.85011809719675e-07
c211:     .double -347.4132949034705
c212:     .double -6.85011809719675e-07
c213:     .double -44.36742006722283
c214:     .double -6.85011809719675e-07
c215:     .double 1.0
c216:     .double -6.85011809719675e-07
c217:     .double inf
c218:     .double -6.85011809719675e-07
c219:     .double 3.0
c220:     .double 6.634032506999562e-06
c221:     .double -63.06793122902468
c222:     .double 6.634032506999562e-06
c223:     .double 7807.609840249787
c224:     .double 6.634032506999562e-06
c225:     .double 6.634032506999562e-06
c226:     .double 6.634032506999562e-06
c227:     .double 68.4854257037064
c228:     .double 6.634032506999562e-06
c229:     .double 9.913832833123984e-06
c230:     .double 6.634032506999562e-06
c231:     .double 1.0
c232:     .double 6.634032506999562e-06
c233:     .double -inf
c234:     .double -0.00088089778966229
c235:     .double -9.524089298036277
c236:     .double -0.00088089778966229
c237:     .double -48.473527582247435
c238:     .double -0.00088089778966229
c239:     .double -0.916239327260308
c240:     .double -0.00088089778966229
c241:     .double -0.00088089778966229
c242:     .double -0.00088089778966229
c243:     .double -0.005327087247328206
c244:     .double -0.00088089778966229
c245:     .double 0.041561924299589895
c246:     .double -0.00088089778966229
c247:     .double -1.0
c248:     .double -0.00088089778966229
c249:     .double 1.0000000000000002
c250:     .double 759.1299450687021
c251:     .double 713726.0127694991
c252:     .double 759.1299450687021
c253:     .double 5.859537450399053e-06
c254:     .double 759.1299450687021
c255:     .double 9295.155622511335
c256:     .double 759.1299450687021
c257:     .double 759.1299450687021
c258:     .double 759.1299450687021
c259:     .double -4.536955864167247
c260:     .double 759.1299450687021
c261:     .double 0.0
c262:     .double 759.1299450687021
c263:     .double 8.691694759794e-311
c264:     .double 759.1299450687021
c265:     .double 0.9999999999999999
c266:     .double -9.398348215504228
c267:     .double -6.8699859800453345
c268:     .double -9.398348215504228
c269:     .double -1.068136944860032e-05
c270:     .double -9.398348215504228
c271:     .double 4778.317602807685
c272:     .double -9.398348215504228
c273:     .double -9.398348215504228
c274:     .double -9.398348215504228
c275:     .double -8300.22477249356
c276:     .double -9.398348215504228
c277:     .double -0.0
c278:     .double -9.398348215504228
c279:     .double -8.691694759794e-311
c280:     .double -9.398348215504228
c281:     .double 3.0
c282:     .double -347.4132949034705
c283:     .double 0.0007100912718085173
c284:     .double -347.4132949034705
c285:     .double -818658.9250163212
c286:     .double -347.4132949034705
c287:     .double -6.85011809719675e-07
c288:     .double -347.4132949034705
c289:     .double -347.4132949034705
c290:     .double -347.4132949034705
c291:     .double -44.36742006722283
c292:     .double -347.4132949034705
c293:     .double 1.0
c294:     .double -347.4132949034705
c295:     .double inf
c296:     .double -347.4132949034705
c297:     .double 3.0
c298:     .double 68.4854257037064
c299:     .double -63.06793122902468
c300:     .double 68.4854257037064
c301:     .double 7807.609840249787
c302:     .double 68.4854257037064
c303:     .double 6.634032506999562e-06
c304:     .double 68.4854257037064
c305:     .double 68.4854257037064
c306:     .double 68.4854257037064
c307:     .double 9.913832833123984e-06
c308:     .double 68.4854257037064
c309:     .double 1.0
c310:     .double 68.4854257037064
c311:     .double -inf
c312:     .double -0.005327087247328206
c313:     .double -9.524089298036277
c314:     .double -0.005327087247328206
c315:     .double -48.473527582247435
c316:     .double -0.005327087247328206
c317:     .double -0.916239327260308
c318:     .double -0.005327087247328206
c319:     .double -0.00088089778966229
c320:     .double -0.005327087247328206
c321:     .double -0.005327087247328206
c322:     .double -0.005327087247328206
c323:     .double 0.041561924299589895
c324:     .double -0.005327087247328206
c325:     .double -1.0
c326:     .double -0.005327087247328206
c327:     .double 1.0000000000000002
c328:     .double -4.536955864167247
c329:     .double 713726.0127694991
c330:     .double -4.536955864167247
c331:     .double 5.859537450399053e-06
c332:     .double -4.536955864167247
c333:     .double 9295.155622511335
c334:     .double -4.536955864167247
c335:     .double 759.1299450687021
c336:     .double -4.536955864167247
c337:     .double -4.536955864167247
c338:     .double -4.536955864167247
c339:     .double 0.0
c340:     .double -4.536955864167247
c341:     .double 8.691694759794e-311
c342:     .double -4.536955864167247
c343:     .double 0.9999999999999999
c344:     .double -8300.22477249356
c345:     .double -6.8699859800453345
c346:     .double -8300.22477249356
c347:     .double -1.068136944860032e-05
c348:     .double -8300.22477249356
c349:     .double 4778.317602807685
c350:     .double -8300.22477249356
c351:     .double -9.398348215504228
c352:     .double -8300.22477249356
c353:     .double -8300.22477249356
c354:     .double -8300.22477249356
c355:     .double -0.0
c356:     .double -8300.22477249356
c357:     .double -8.691694759794e-311
c358:     .double -8300.22477249356
c359:     .double 3.0
c360:     .double -44.36742006722283
c361:     .double 0.0007100912718085173
c362:     .double -44.36742006722283
c363:     .double -818658.9250163212
c364:     .double -44.36742006722283
c365:     .double -6.85011809719675e-07
c366:     .double -44.36742006722283
c367:     .double -347.4132949034705
c368:     .double -44.36742006722283
c369:     .double -44.36742006722283
c370:     .double -44.36742006722283
c371:     .double 1.0
c372:     .double -44.36742006722283
c373:     .double inf
c374:     .double -44.36742006722283
c375:     .double 3.0
c376:     .double 9.913832833123984e-06
c377:     .double -63.06793122902468
c378:     .double 9.913832833123984e-06
c379:     .double 7807.609840249787
c380:     .double 9.913832833123984e-06
c381:     .double 6.634032506999562e-06
c382:     .double 9.913832833123984e-06
c383:     .double 68.4854257037064
c384:     .double 9.913832833123984e-06
c385:     .double 9.913832833123984e-06
c386:     .double 9.913832833123984e-06
c387:     .double 1.0
c388:     .double 9.913832833123984e-06
c389:     .double -inf
c390:     .double 0.041561924299589895
c391:     .double -9.524089298036277
c392:     .double 0.041561924299589895
c393:     .double -48.473527582247435
c394:     .double 0.041561924299589895
c395:     .double -0.916239327260308
c396:     .double 0.041561924299589895
c397:     .double -0.00088089778966229
c398:     .double 0.041561924299589895
c399:     .double -0.005327087247328206
c400:     .double 0.041561924299589895
c401:     .double 0.041561924299589895
c402:     .double 0.041561924299589895
c403:     .double -1.0
c404:     .double 0.041561924299589895
c405:     .double 1.0000000000000002
c406:     .double 0.0
c407:     .double 713726.0127694991
c408:     .double 0.0
c409:     .double 5.859537450399053e-06
c410:     .double 0.0
c411:     .double 9295.155622511335
c412:     .double 0.0
c413:     .double 759.1299450687021
c414:     .double 0.0
c415:     .double -4.536955864167247
c416:     .double 0.0
c417:     .double 0.0
c418:     .double 0.0
c419:     .double 8.691694759794e-311
c420:     .double 0.0
c421:     .double 0.9999999999999999
c422:     .double -0.0
c423:     .double -6.8699859800453345
c424:     .double -0.0
c425:     .double -1.068136944860032e-05
c426:     .double -0.0
c427:     .double 4778.317602807685
c428:     .double -0.0
c429:     .double -9.398348215504228
c430:     .double -0.0
c431:     .double -8300.22477249356
c432:     .double -0.0
c433:     .double -0.0
c434:     .double -0.0
c435:     .double -8.691694759794e-311
c436:     .double -0.0
c437:     .double 3.0
c438:     .double 1.0
c439:     .double 0.0007100912718085173
c440:     .double 1.0
c441:     .double -818658.9250163212
c442:     .double 1.0
c443:     .double -6.85011809719675e-07
c444:     .double 1.0
c445:     .double -347.4132949034705
c446:     .double 1.0
c447:     .double -44.36742006722283
c448:     .double 1.0
c449:     .double 1.0
c450:     .double 1.0
c451:     .double inf
c452:     .double 1.0
c453:     .double 3.0
c454:     .double 1.0
c455:     .double -63.06793122902468
c456:     .double 1.0
c457:     .double 7807.609840249787
c458:     .double 1.0
c459:     .double 6.634032506999562e-06
c460:     .double 1.0
c461:     .double 68.4854257037064
c462:     .double 1.0
c463:     .double 9.913832833123984e-06
c464:     .double 1.0
c465:     .double 1.0
c466:     .double 1.0
c467:     .double -inf
c468:     .double -1.0
c469:     .double -9.524089298036277
c470:     .double -1.0
c471:     .double -48.473527582247435
c472:     .double -1.0
c473:     .double -0.916239327260308
c474:     .double -1.0
c475:     .double -0.00088089778966229
c476:     .double -1.0
c477:     .double -0.005327087247328206
c478:     .double -1.0
c479:     .double 0.041561924299589895
c480:     .double -1.0
c481:     .double -1.0
c482:     .double -1.0
c483:     .double 1.0000000000000002
c484:     .double 8.691694759794e-311
c485:     .double 713726.0127694991
c486:     .double 8.691694759794e-311
c487:     .double 5.859537450399053e-06
c488:     .double 8.691694759794e-311
c489:     .double 9295.155622511335
c490:     .double 8.691694759794e-311
c491:     .double 759.1299450687021
c492:     .double 8.691694759794e-311
c493:     .double -4.536955864167247
c494:     .double 8.691694759794e-311
c495:     .double 0.0
c496:     .double 8.691694759794e-311
c497:     .double 8.691694759794e-311
c498:     .double 8.691694759794e-311
c499:     .double 0.9999999999999999
c500:     .double -8.691694759794e-311
c501:     .double -6.8699859800453345
c502:     .double -8.691694759794e-311
c503:     .double -1.068136944860032e-05
c504:     .double -8.691694759794e-311
c505:     .double 4778.317602807685
c506:     .double -8.691694759794e-311
c507:     .double -9.398348215504228
c508:     .double -8.691694759794e-311
c509:     .double -8300.22477249356
c510:     .double -8.691694759794e-311
c511:     .double -0.0
c512:     .double -8.691694759794e-311
c513:     .double -8.691694759794e-311
c514:     .double -8.691694759794e-311
c515:     .double 3.0
c516:     .double inf
c517:     .double 0.0007100912718085173
c518:     .double inf
c519:     .double -818658.9250163212
c520:     .double inf
c521:     .double -6.85011809719675e-07
c522:     .double inf
c523:     .double -347.4132949034705
c524:     .double inf
c525:     .double -44.36742006722283
c526:     .double inf
c527:     .double 1.0
c528:     .double inf
c529:     .double inf
c530:     .double inf
c531:     .double 3.0
c532:     .double -inf
c533:     .double -63.06793122902468
c534:     .double -inf
c535:     .double 7807.609840249787
c536:     .double -inf
c537:     .double 6.634032506999562e-06
c538:     .double -inf
c539:     .double 68.4854257037064
c540:     .double -inf
c541:     .double 9.913832833123984e-06
c542:     .double -inf
c543:     .double 1.0
c544:     .double -inf
c545:     .double -inf
c546:     .double 1.0000000000000002
c547:     .double -9.524089298036277
c548:     .double 1.0000000000000002
c549:     .double -48.473527582247435
c550:     .double 1.0000000000000002
c551:     .double -0.916239327260308
c552:     .double 1.0000000000000002
c553:     .double -0.00088089778966229
c554:     .double 1.0000000000000002
c555:     .double -0.005327087247328206
c556:     .double 1.0000000000000002
c557:     .double 0.041561924299589895
c558:     .double 1.0000000000000002
c559:     .double -1.0
c560:     .double 1.0000000000000002
c561:     .double 1.0000000000000002
c562:     .double 0.9999999999999999
c563:     .double 713726.0127694991
c564:     .double 0.9999999999999999
c565:     .double 5.859537450399053e-06
c566:     .double 0.9999999999999999
c567:     .double 9295.155622511335
c568:     .double 0.9999999999999999
c569:     .double 759.1299450687021
c570:     .double 0.9999999999999999
c571:     .double -4.536955864167247
c572:     .double 0.9999999999999999
c573:     .double 0.0
c574:     .double 0.9999999999999999
c575:     .double 8.691694759794e-311
c576:     .double 0.9999999999999999
c577:     .double 0.9999999999999999
c578:     .double 3.0
c579:     .double -6.8699859800453345
c580:     .double 3.0
c581:     .double -1.068136944860032e-05
c582:     .double 3.0
c583:     .double 4778.317602807685
c584:     .double 3.0
c585:     .double -9.398348215504228
c586:     .double 3.0
c587:     .double -8300.22477249356
c588:     .double 3.0
c589:     .double -0.0
c590:     .double 3.0
c591:     .double -8.691694759794e-311
c592:     .double 3.0
c593:     .double 3.0
c594:     .double 3.0
c595:     .double 0.0007100912718085173
c596:     .double 3.0
c597:     .double -818658.9250163212
c598:     .double 3.0
c599:     .double -6.85011809719675e-07
        .org    0xE100
gdt:    .quad   0
        .quad   0x00CF9A000000FFFF
        .quad   0x00CF92000000FFFF
        .quad   0
        .quad   0
        .quad   0
        .quad   0x00009A0F0000FFFF
        .quad   0x000092000000FFFF
gdt_end:
        .org    0xE500
gdtr:   .word   gdt_end - gdt - 1
        .long   B + 0xE100
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
