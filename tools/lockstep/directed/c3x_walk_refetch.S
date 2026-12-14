# Core 3 (board C3h10, Win95 GDI #GP 05BC): KERNEL32 QT_Thunk's `66 CB` RETF lost its POPs' ESP. A load in the
# middle of a microcoded routine walked (the CS descriptor's high dword): W restarts the routine at that micro-op
# (rsu, nothing undone - the POPs' ESP is committed). The front end refetched the instruction and its code page missed
# too (the descriptor's walk had evicted it from the TLB set): that code-fetch walk restart (C_PFC, not microcoded)
# undid the registers to the instruction's checkpoint - ESP back to before the POPs - and resumed the routine after
# them (rsu_lv), so ESP stayed 4 short.
# Here: the case instructions run from RAM at the end of page 113000 (the prefetcher crosses into 114000, so the
# restart looks 113000 up again); their CS / SS / DS descriptors (the GDT at 13000), or the second
# half of their frame / far pointer (page 93000), share TLB set 19 (linear[16:12]) with it. Each round INVLPGs set
# 19, fills 3 of its ways with other pages and enters the case (the code page takes the 4th way): the walk mid-routine
# evicts the way the round-robin pointer points at. 0..3 extra misses elsewhere before it: one round in four evicts
# the code page. Cases (each with a descriptor-page walk and a frame / pointer-page walk):
#   RETF o16 (66 CB) on a 16-bit SS (B = 0, base 90000), RETF o32, RETF 8, RETF / IRETD to ring 3, IRET o16, IRETD,
#   CALL FAR ptr / m16:32, JMP FAR ptr / m16:32, LSS, POP SS, POP DS, LDS, LES, MOV DS.
#   tools/core3/lsrun.sh pm32 tools/lockstep/directed/c3x_walk_refetch.S
        .intel_syntax noprefix
        .code16
        .set SIM_PORT, 0x888C
        .set B, 0xF0000
        .set GDTR, 0x13000                      # the GDT (RAM): TLB set 19, as the case page 113000
        .set PD, 0x20000
        .set PT, 0x21000
        .set CI, 0x8000                         # the case index
        .set KK, 0x8004                         # the round (extra misses before the case)
        .set CEND, 0x114000                     # the case runs from RAM, ending at page 113000's end (TLB set 19)
        .set NK, 8
        .text
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        lgdtd   cs:[gdtr]
        lidtd   cs:[idtr]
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
        mov     esi, OFFSET B + gdt             # the GDT to RAM
        mov     edi, GDTR
        mov     ecx, (gdt_end - gdt) / 4
        rep     movsd
        lgdt    [B + gdtr2]
        mov     ax, 0x28
        ltr     ax
        mov     edi, PD                         # paging: the first 4 MB identity, user, writable
        xor     eax, eax
        mov     ecx, 1024
        rep     stosd
        mov     dword ptr [PD], PT + 7
        mov     edi, PT
        mov     eax, 7
        mov     ecx, 1024
1:      stosd
        add     eax, 0x1000
        loop    1b
        mov     eax, PD
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     2f
2:      xor     eax, eax                        # the pages the rounds touch read as 0 (RTL and QEMU)
        mov     [0x33000], eax
        mov     [0x53000], eax
        mov     [0x73000], eax
        mov     [0x45000], eax
        mov     [CEND], eax
        mov     [CI], eax
        xor     ebx, ebx
        xor     ecx, ecx
        xor     edx, edx
        xor     esi, esi
        xor     edi, edi
        xor     ebp, ebp
c_loop: cmp     dword ptr [CI], OFFSET NCASE
        jae     fin
        mov     dword ptr [KK], 0
k_loop: mov     ebx, [CI]
        shl     ebx, 5
        add     ebx, OFFSET B + ctab
        mov     esi, [ebx + 24]                 # the frame / pointer to its place
        mov     edi, [ebx + 8]
        mov     ecx, [ebx + 20]
        rep     movsw
        mov     esi, [ebx]                      # the case's bytes to the end of page 113000 (the prefetcher runs on
        mov     ecx, [ebx + 28]                 #  into 114000: the restart looks the code page up again)
        mov     edi, CEND
        sub     edi, ecx
        rep     movsb
        mov     ebp, OFFSET B + tgt
        mov     eax, [ebx + 16]
        mov     ss, ax
        mov     esp, [ebx + 12]
        mov     eax, [CEND]                     # (page 114000 in the TLB: the prefetcher's translation moves on to it)
        invlpg  [GDTR]                          # TLB set 19 empty
        mov     ecx, [KK]
        jecxz   2f
1:      invlpg  [0x45000]                       # extra misses: the round-robin victim moves
        mov     eax, [0x45000]
        dec     ecx
        jnz     1b
2:      test    byte ptr [ebx + 4], 1
        jnz     3f
        mov     eax, [0x33000]                  # the descriptor page walks
        mov     eax, [0x53000]
        mov     eax, [0x73000]
        jmp     4f
3:      mov     eax, [GDTR]                     # the frame / pointer page (93000) walks
        mov     eax, [0x33000]
        mov     eax, [0x53000]
4:      mov     esi, [ebx + 8]
        mov     eax, CEND
        sub     eax, [ebx + 28]
        jmp     eax                             # the case (page 113000: the set's 4th way)

next_k: mov     ax, 0x10
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     esp, 0x7000
        inc     dword ptr [KK]
        cmp     dword ptr [KK], NK
        jb      k_loop
        inc     dword ptr [CI]
        jmp     c_loop

h41:    jmp     next_k                          # INT 41h from ring 3

fin:    mov     al, 0xEE
        out     0x80, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
done:   hlt
        jmp     done

# ---- the cases: insn, mode (0: descriptor page walks, 1: the frame's / pointer's 2nd part walks), frame linear,
#      ESP, SS, frame words, frame data
        .macro  CASE insn, mode, lin, esp, ss, nw, data
        .long   B + \insn, \mode, \lin, \esp, \ss, \nw, B + \data, \insn\()_e - \insn
        .endm
        .align  32
ctab:   CASE    c_retf16, 0, 0x92800, 0x2800, 0x38, 2, f_retf16
        CASE    c_retf16, 1, 0x92FFE, 0x2FFE, 0x38, 2, f_retf16
        CASE    c_retf32, 0, 0x92800, 0x92800, 0x10, 4, f_retf32
        CASE    c_retf32, 1, 0x92FFC, 0x92FFC, 0x10, 4, f_retf32
        CASE    c_retf8, 0, 0x92800, 0x92800, 0x10, 8, f_retf8
        CASE    c_retf8, 1, 0x92FFC, 0x92FFC, 0x10, 8, f_retf8
        CASE    c_retf32, 0, 0x92800, 0x92800, 0x10, 8, f_retfo
        CASE    c_retf32, 1, 0x92FFC, 0x92FFC, 0x10, 8, f_retfo
        CASE    c_retf32, 1, 0x92FF8, 0x92FF8, 0x10, 8, f_retfo
        CASE    c_iret16, 0, 0x92800, 0x2800, 0x38, 3, f_iret16
        CASE    c_iret16, 1, 0x92FFE, 0x2FFE, 0x38, 3, f_iret16
        CASE    c_iret16, 1, 0x92FFC, 0x2FFC, 0x38, 3, f_iret16
        CASE    c_iretd, 0, 0x92800, 0x92800, 0x10, 6, f_iretd
        CASE    c_iretd, 1, 0x92FFC, 0x92FFC, 0x10, 6, f_iretd
        CASE    c_iretd, 1, 0x92FF8, 0x92FF8, 0x10, 6, f_iretd
        CASE    c_iretd, 0, 0x92800, 0x92800, 0x10, 10, f_iredo
        CASE    c_iretd, 1, 0x92FFC, 0x92FFC, 0x10, 10, f_iredo
        CASE    c_iretd, 1, 0x92FF4, 0x92FF4, 0x10, 10, f_iredo
        CASE    c_callf, 0, 0x92800, 0x92800, 0x10, 0, f_retf32
        CASE    c_callf, 1, 0x93004, 0x93004, 0x10, 0, f_retf32
        CASE    c_callfm, 0, 0x92800, 0x92700, 0x10, 3, f_ptr
        CASE    c_callfm, 1, 0x92FFC, 0x92700, 0x10, 3, f_ptr
        CASE    c_jmpf, 0, 0x92800, 0x92800, 0x10, 0, f_retf32
        CASE    c_jmpfm, 0, 0x92800, 0x92700, 0x10, 3, f_ptr
        CASE    c_jmpfm, 1, 0x92FFC, 0x92700, 0x10, 3, f_ptr
        CASE    c_lss, 0, 0x92800, 0x92700, 0x10, 3, f_pss
        CASE    c_lss, 1, 0x92FFC, 0x92700, 0x10, 3, f_pss
        CASE    c_popss, 0, 0x92800, 0x92800, 0x10, 2, f_ss
        CASE    c_popss, 1, 0x93000, 0x93000, 0x10, 2, f_ss
        CASE    c_popds, 0, 0x92800, 0x92800, 0x10, 2, f_ds
        CASE    c_popds, 1, 0x93000, 0x93000, 0x10, 2, f_ds
        CASE    c_pop16ds, 0, 0x92800, 0x2800, 0x38, 1, f_ds
        CASE    c_lds, 0, 0x92800, 0x92700, 0x10, 3, f_pds
        CASE    c_lds, 1, 0x92FFC, 0x92700, 0x10, 3, f_pds
        CASE    c_les, 0, 0x92800, 0x92700, 0x10, 3, f_pds
        CASE    c_les, 1, 0x92FFC, 0x92700, 0x10, 3, f_pds
        CASE    c_movds, 0, 0x92800, 0x92700, 0x10, 0, f_ds
ctab_end:
        .set NCASE, (ctab_end - ctab) / 32
f_retf16: .word t16, 0x30
f_retf32: .long B + tgt, 0x08
f_retf8:  .long B + tgt, 0x08, 0x11111111, 0x22222222
f_retfo:  .long B + r3t, 0x1B, 0x6800, 0x23
f_iret16: .word t16, 0x30, 0x0002
f_iretd:  .long B + tgt, 0x08, 0x00000002
f_iredo:  .long B + r3t, 0x1B, 0x00000002, 0x6800, 0x23
f_ptr:    .long B + tgt
          .word 0x08
f_pss:    .long 0x92400
          .word 0x10
f_pds:    .long 0x12345678
          .word 0x40
f_ss:     .long 0x10
f_ds:     .long 0x40

        .org    0x3000                          # the cases' bytes (copied to RAM; fall-through: JMP EBP to tgt)
c_retf16: .byte 0x66, 0xCB
c_retf16_e:
c_retf32: retf
c_retf32_e:
c_retf8:  .byte 0xCA, 8, 0
c_retf8_e:
c_iret16: .byte 0x66, 0xCF
c_iret16_e:
c_iretd:  iretd
c_iretd_e:
c_callf:  .byte 0x9A
          .long B + tgt
          .word 0x08
c_callf_e:
c_callfm: call  fword ptr [esi]
c_callfm_e:
c_jmpf:   .byte 0xEA
          .long B + tgt
          .word 0x08
c_jmpf_e:
c_jmpfm:  jmp   fword ptr [esi]
c_jmpfm_e:
c_lss:    lss   esp, [esi]
          jmp   ebp
c_lss_e:
c_popss:  pop   ss
          jmp   ebp
c_popss_e:
c_popds:  pop   ds
          jmp   ebp
c_popds_e:
c_pop16ds: .byte 0x66
          pop   ds
          jmp   ebp
c_pop16ds_e:
c_lds:    lds   edi, [esi]
          jmp   ebp
c_lds_e:
c_les:    les   edi, [esi]
          jmp   ebp
c_les_e:
c_movds:  mov   eax, 0x40
          mov   ds, ax
          jmp   ebp
c_movds_e:

        .org    0x4000                          # the targets (F4000)
tgt:    mov     ecx, esp                        # (ESP and the frame left on the stack: compared)
        jmp     next_k
t16:    mov     ecx, esp                        # (CS 30: 32-bit, base F0000)
        .byte   0xEA
        .long   B + next_k
        .word   0x08
r3t:    mov     ecx, esp                        # ring 3 (CS 1B)
        int     0x41

        .org    0x8000
tss:    .long   0, 0x6000, 0x10
        .org    0x8100
gdt:    .quad   0
        .quad   0x00CF9B000000FFFF              # 08 code32 ring 0
        .quad   0x00CF93000000FFFF              # 10 data32 ring 0
        .quad   0x00CFFB000000FFFF              # 18 (1B) code32 ring 3
        .quad   0x00CFF3000000FFFF              # 20 (23) data32 ring 3
        .word   0x0067, 0x8000                  # 28 TSS (32-bit, available) at F8000
        .byte   0x0F, 0x89, 0x00, 0x00
        .quad   0x00409B0F0000FFFF              # 30 code32 ring 0, base F0000, limit FFFF (the o16 returns' target)
        .quad   0x000093090000FFFF              # 38 data16 ring 0, base 90000, B = 0 (the 16-bit stack)
        .quad   0x00CF93000000FFFF              # 40 data32 ring 0 (LDS / POP DS)
gdt_end:
        .org    0x8400                          # the IDT
idt:    .rept   0x41
        .word   unexp, 0x08, 0x8E00, 0x000F
        .endr
        .word   h41, 0x08, 0xEE00, 0x000F       # 41 (DPL 3)
idt_end:
        .org    0x8800
gdtr:   .word   gdt_end - gdt - 1
        .long   B + gdt
gdtr2:  .word   gdt_end - gdt - 1
        .long   GDTR
idtr:   .word   idt_end - idt - 1
        .long   B + idt

        .org    0xE200
unexp:  mov     al, 0xBD                        # (an unexpected fault: POST BD - stop)
        out     0x80, al
        hlt
        jmp     unexp

        .code16
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
