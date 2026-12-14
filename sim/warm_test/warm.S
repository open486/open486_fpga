# Warm reset (BTN0) test ROM for sim/pc_soc (ROM=warm_test, run with +warm_at=N): the first boot marks low memory
# (DDR3 keeps it over a warm reset) and then loops on memory traffic - REP MOVSD over 64 KB of RAM, writes and reads
# of the VGA's text memory - until the testbench pulls the reset. The second boot finds the mark, prints PASS and
# exits. A core / memory system that does not come back from the reset times out.
        .intel_syntax noprefix
        .set DBG_PORT, 0x8888
        .set SIM_PORT, 0x888C
        .text
        .code16
_start: cli
        cld
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7000
        mov     ds, ax
        cmp     dword ptr [0x600], 0x5A5A1234
        je      second
        mov     dword ptr [0x600], 0x5A5A1234
        mov     al, 'R'
        mov     dx, DBG_PORT
        out     dx, al
        mov     ebx, 0
1:      mov     ax, 0x1000
        mov     ds, ax
        mov     ax, 0x2000
        mov     es, ax
        xor     si, si
        xor     di, di
        mov     cx, 0x4000
        rep     movsd
        mov     ax, 0xB800
        mov     es, ax
        xor     di, di
        mov     eax, ebx
        mov     cx, 0x400
        rep     stosd
        mov     ds, ax
        mov     ax, 0xB800
        mov     ds, ax
        xor     si, si
        mov     cx, 0x400
2:      lodsd
        add     ebx, eax
        loop    2b
        inc     ebx
        jmp     1b
second: mov     dx, DBG_PORT
        mov     al, 'P'
        out     dx, al
        mov     al, 'A'
        out     dx, al
        mov     al, 'S'
        out     dx, al
        out     dx, al
        mov     al, 10
        out     dx, al
        xor     al, al
        mov     dx, SIM_PORT
        out     dx, al
3:      hlt
        jmp     3b
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
