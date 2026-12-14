# Core 3 build step 3: a paged copy of a pm32 test (tools/lockstep/directed/c3n_*.S, c3_mk.py output).
#   python3 tools/lockstep/c3_paged.py IN.S OUT.S [--remap]
# Inserts after the pm32 prologue's `mov esp, 0x7000`: a page directory at 3F0000h, one page table at 3F1000h that
# maps 0-4 MB onto itself (P | W, supervisor), CR3, CR0.PG | WP, a jump. Plain loops (no rep stosd: core 3 step 1).
# Everything the test does then goes through the TLB (loads, stores, code); the trace must match QEMU's as before.
# --remap: linear pages 6000h (the stack below 7000h), 30000h, 31000h, 70000h (c3_rand.py's data) on physical pages
# 90000h-93000h instead (so a translation that is ignored shows up).
import sys
PRO = """        # ---- paging on (c3_paged.py): identity map 0-4 MB ----
        mov     edi, 0x3F0000
        mov     ecx, 1024
        xor     eax, eax
81:     mov     [edi], eax
        add     edi, 4
        dec     ecx
        jnz     81b
        mov     dword ptr [0x3F0000], 0x3F1003
        mov     edi, 0x3F1000
        mov     eax, 3
        mov     ecx, 1024
82:     mov     [edi], eax
        add     eax, 0x1000
        add     edi, 4
        dec     ecx
        jnz     82b
%REMAP%        mov     eax, 0x3F0000
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80010000
        mov     cr0, eax
        jmp     83f
83:
        # ---- end paging ----
"""
REMAP = ''.join('        mov     dword ptr [0x%X], 0x%X\n' % (0x3F1000 + lp * 4, pp | 3)
                for lp, pp in ((0x6, 0x90000), (0x30, 0x91000), (0x31, 0x92000), (0x70, 0x93000)))
PRO = PRO.replace('%REMAP%', REMAP if '--remap' in sys.argv else '')
src = open(sys.argv[1]).read()
key = 'mov     esp, 0x7000\n'
i = src.index(key) + len(key)
open(sys.argv[2], 'w').write(src[:i] + PRO + src[i:])
