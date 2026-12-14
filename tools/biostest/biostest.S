# BIOSTEST.COM - calls the system BIOS's services one by one from DOS and reports each result
# (function, CF, AH, values, OK / FAIL). Run it on the board (BIOSTEST > RESULT.TXT to keep a copy),
# compare runs on different BIOSes / cores. Then the disk tests again with all free DOS memory taken and
# overwritten (as Wolf3D does - the old EBDA block is reused then).
# Build: tools/biostest/build.sh -> build/biostest/BIOSTEST.COM
        .intel_syntax noprefix
        .code16
        .text
        .org    0x100
start:  cld
        mov     [seg_ds], cs
        mov     dx, OFFSET s_title
        call    puts
        # keep 128 KB for the program and its buffers, give the rest back to DOS
        mov     bx, 0x2000
        mov     ah, 0x4A
        int     0x21
        mov     ax, cs
        add     ax, 0x1000
        mov     [seg_a], ax                     # two 32 KB buffers above the program's 64 KB
        add     ax, 0x0800
        mov     [seg_b], ax

        call    t_basic
        call    t_ebda
        call    t_disk
        call    t_mem
        call    t_time
        call    t_kbd_mouse

        mov     dx, OFFSET s_press
        call    puts
        call    t_pressure

        mov     dx, OFFSET s_sum1
        call    puts
        mov     ax, [nfail]
        call    hex16
        mov     dx, OFFSET s_sum2
        call    puts
        mov     ax, 0x4C00
        int     0x21

#==================================================================== basics
t_basic:
        mov     dx, OFFSET s_int11
        call    puts
        int     0x11
        call    hex16
        call    nl
        mov     dx, OFFSET s_int12
        call    puts
        int     0x12
        call    hex16
        cmp     ax, 512
        call    okif_ae
        ret

#==================================================================== EBDA: 40:0Eh, its size, INT 15h C1h
t_ebda:
        push    es
        mov     dx, OFFSET s_ebda
        call    puts
        xor     ax, ax
        mov     es, ax
        mov     ax, es:[0x40E]
        mov     [ebda], ax
        call    hex16
        mov     al, ' '
        call    putc
        mov     es, [ebda]
        mov     al, es:[0]
        call    hex8
        call    nl
        mov     dx, OFFSET s_c1
        call    puts
        mov     ah, 0xC1
        stc
        int     0x15
        call    cf_ah
        mov     ax, es
        call    hex16
        cmp     ax, [ebda]
        call    okif_eq
        pop     es
        ret

#==================================================================== disk
t_disk:
        # 00h reset
        mov     dx, OFFSET s_13_00
        call    puts
        mov     ah, 0x00
        mov     dl, 0x80
        int     0x13
        call    cf_ah
        call    okif_nc
        # 01h status
        mov     dx, OFFSET s_13_01
        call    puts
        mov     ah, 0x01
        mov     dl, 0x80
        int     0x13
        call    cf_ah
        mov     al, ' '
        call    putc
        call    nl
        # 08h parameters
        mov     dx, OFFSET s_13_08
        call    puts
        mov     ah, 0x08
        mov     dl, 0x80
        int     0x13
        pushf
        call    cf_ah
        mov     ax, cx
        call    hex16
        mov     al, ' '
        call    putc
        mov     al, dh
        call    hex8
        mov     al, ' '
        call    putc
        mov     al, dl
        call    hex8
        popf
        call    okif_nc
        # 41h extensions
        mov     dx, OFFSET s_13_41
        call    puts
        mov     ah, 0x41
        mov     bx, 0x55AA
        mov     dl, 0x80
        int     0x13
        pushf
        call    cf_ah
        mov     ax, bx
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, cx
        call    hex16
        popf
        jc      nzf1
        cmp     bx, 0xAA55
        call    okif_eq
        # 48h parameters: total sectors
        mov     dx, OFFSET s_13_48
        call    puts
        mov     word ptr [params], 0x1A
        mov     si, OFFSET params
        mov     ah, 0x48
        mov     dl, 0x80
        int     0x13
        pushf
        call    cf_ah
        mov     eax, [params + 16]
        mov     [total], eax
        call    hex32
        popf
        call    okif_nc
        # sector 0: CHS (02h) and LBA (42h), compared; 55AAh at the end
        mov     dx, OFFSET s_13_02
        call    puts
        push    es
        push    ds
        pop     es
        mov     bx, OFFSET buf1
        mov     ax, 0x0201
        mov     cx, 0x0001
        mov     dx, 0x0080
        int     0x13
        pop     es
        pushf
        call    cf_ah
        mov     ax, [buf1 + 510]
        call    hex16
        popf
        jc      nzf1
        cmp     word ptr [buf1 + 510], 0xAA55
        call    okif_eq
        mov     dx, OFFSET s_13_42
        call    puts
        xor     eax, eax
        mov     di, OFFSET buf2
        mov     cx, 1
        call    xread
        pushf
        call    cf_ah
        popf
        jc      nzf1
        mov     si, OFFSET buf1
        mov     di, OFFSET buf2
        mov     cx, 256
        push    es
        push    ds
        pop     es
        repe cmpsw
        pop     es
        call    okif_eq
        # 64 sectors in one call vs 64 single-sector calls (LBA 63)
        mov     dx, OFFSET s_multi
        call    puts
        call    multi_vs_single
        call    okif_eq
        # past the end: an error, not a hang
        mov     dx, OFFSET s_end
        call    puts
        mov     eax, [total]
        mov     di, OFFSET buf2
        mov     cx, 1
        call    xread
        pushf
        call    cf_ah
        popf
        cmc                             # (CF set = OK here)
        call    okif_nc
        # 200 random sectors, each read twice, compared
        mov     dx, OFFSET s_rand
        call    puts
        call    random_reads
        call    okif_eq
        ret

# EAX = LBA, CX = sectors, DS:DI = buffer -> CF, AH (42h)
xread:
        mov     word ptr [dap], 0x10
        mov     [dap + 2], cx
        mov     [dap + 4], di
        mov     [dap + 6], ds
        mov     [dap + 8], eax
        mov     dword ptr [dap + 12], 0
        mov     si, OFFSET dap
        mov     ah, 0x42
        mov     dl, 0x80
        int     0x13
        ret
# EAX = LBA, CX = sectors, ES:DI (any segment) -> CF, AH
xread_es:
        mov     word ptr [dap], 0x10
        mov     [dap + 2], cx
        mov     [dap + 4], di
        mov     [dap + 6], es
        mov     [dap + 8], eax
        mov     dword ptr [dap + 12], 0
        mov     si, OFFSET dap
        mov     ah, 0x42
        mov     dl, 0x80
        int     0x13
        ret

multi_vs_single:                        # ZF = equal (and no errors)
        push    es
        mov     es, [seg_a]
        xor     di, di
        mov     eax, 63
        mov     cx, 64
        call    xread_es
        jc      8f
        mov     es, [seg_b]
        xor     di, di
        mov     eax, 63
        mov     bx, 64
1:      push    eax
        push    bx
        mov     cx, 1
        call    xread_es
        pop     bx
        pop     eax
        jc      8f
        add     di, 512
        inc     eax
        dec     bx
        jnz     1b
        push    ds
        mov     ds, [seg_a]
        mov     es, cs:[seg_b]
        xor     si, si
        xor     di, di
        mov     cx, 64 * 256
        repe cmpsw
        pop     ds
        pop     es
        ret
8:      mov     al, '!'
        call    putc
        call    cf_ah
        or      al, 1                   # ZF = 0
        pop     es
        ret

random_reads:                           # ZF = all equal
        mov     word ptr [cnt], 200
1:      call    rnd                     # EAX = LBA below total - 8
        push    eax
        mov     di, OFFSET buf1
        mov     cx, 1
        call    xread
        pop     eax
        jc      8f
        mov     di, OFFSET buf2
        mov     cx, 1
        call    xread
        jc      8f
        mov     si, OFFSET buf1
        mov     di, OFFSET buf2
        mov     cx, 256
        push    es
        push    ds
        pop     es
        repe cmpsw
        pop     es
        jne     9f
        dec     word ptr [cnt]
        jnz     1b
        ret                             # (ZF = 1 from the last compare)
8:      mov     al, '!'
        call    putc
        call    cf_ah
9:      mov     al, '@'
        call    putc
        mov     ax, [cnt]
        call    hex16
        or      al, 1
        ret

rnd:    mov     eax, [seed]
        imul    eax, eax, 1103515245
        add     eax, 12345
        mov     [seed], eax
        xor     edx, edx
        mov     ecx, [total]
        sub     ecx, 8
        div     ecx
        mov     eax, edx
        ret

#==================================================================== memory: 88h, E801h, E820h, C0h, 87h
t_mem:
        mov     dx, OFFSET s_88
        call    puts
        mov     ah, 0x88
        clc
        int     0x15
        pushf
        call    cf_ah
        call    hex16
        popf
        call    okif_nc
        mov     dx, OFFSET s_e801
        call    puts
        mov     ax, 0xE801
        clc
        int     0x15
        pushf
        call    cf_ah
        mov     ax, cx
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, dx
        call    hex16
        popf
        call    okif_nc
        mov     dx, OFFSET s_e820
        call    puts
        push    es
        push    ds
        pop     es
        xor     ebx, ebx
        mov     word ptr [cnt], 0
1:      mov     eax, 0xE820
        mov     edx, 0x534D4150
        mov     ecx, 20
        mov     di, OFFSET buf1
        int     0x15
        jc      2f
        cmp     eax, 0x534D4150
        jne     2f
        inc     word ptr [cnt]
        mov     eax, [buf1 + 4]          # (base high)
        mov     eax, [buf1]
        call    hex32
        mov     al, '+'
        call    putc
        mov     eax, [buf1 + 8]
        call    hex32
        mov     al, '/'
        call    putc
        mov     al, [buf1 + 16]
        call    hex8
        mov     al, ' '
        call    putc
        test    ebx, ebx
        jz      2f
        cmp     word ptr [cnt], 16
        jb      1b
2:      pop     es
        cmp     word ptr [cnt], 2
        call    okif_ae
        mov     dx, OFFSET s_c0
        call    puts
        push    es
        mov     ah, 0xC0
        int     0x15
        pushf
        call    cf_ah
        mov     ax, es
        call    hex16
        mov     al, ':'
        call    putc
        mov     ax, bx
        call    hex16
        popf
        pop     es
        call    okif_nc
        # 87h: 512 bytes to 2 MB and back
        mov     dx, OFFSET s_87
        call    puts
        mov     si, OFFSET buf1                 # a pattern
        mov     cx, 512
        xor     al, al
1:      mov     [si], al
        add     al, 37
        inc     si
        loop    1b
        mov     eax, OFFSET buf1
        call    lin_of
        mov     ebx, 0x200000
        call    move87                          # buf1 -> 2 MB
        jc      7f
        mov     eax, OFFSET buf2
        call    lin_of
        xchg    eax, ebx
        call    move87                          # 2 MB -> buf2
        jc      7f
        mov     si, OFFSET buf1
        mov     di, OFFSET buf2
        mov     cx, 256
        push    es
        push    ds
        pop     es
        repe cmpsw
        pop     es
        call    okif_eq
        ret
7:      call    cf_ah
        jmp     nzf1

lin_of:                                 # EAX = offset in DS -> linear
        push    edx
        movzx   eax, ax
        movzx   edx, word ptr [seg_ds]
        shl     edx, 4
        add     eax, edx
        pop     edx
        ret
move87:                                 # EAX = source linear, EBX = destination linear, 512 bytes -> CF, AH
        push    es
        push    si
        push    ds
        pop     es
        push    eax
        mov     di, OFFSET gdt87
        mov     cx, 24
        xor     ax, ax
        rep stosw
        pop     eax
        mov     word ptr [gdt87 + 0x10], 0xFFFF         # source: limit, base 0-23, access 93h, base 24-31
        mov     [gdt87 + 0x12], ax
        shr     eax, 16
        mov     [gdt87 + 0x14], al
        mov     byte ptr [gdt87 + 0x15], 0x93
        mov     [gdt87 + 0x17], ah
        mov     eax, ebx
        mov     word ptr [gdt87 + 0x18], 0xFFFF         # destination
        mov     [gdt87 + 0x1A], ax
        shr     eax, 16
        mov     [gdt87 + 0x1C], al
        mov     byte ptr [gdt87 + 0x1D], 0x93
        mov     [gdt87 + 0x1F], ah
        mov     si, OFFSET gdt87
        mov     cx, 256
        mov     ah, 0x87
        int     0x15
        pop     si
        pop     es
        ret

#==================================================================== time: INT 1Ah, INT 15h 86h
t_time:
        mov     dx, OFFSET s_1a00
        call    puts
        xor     ah, ah
        int     0x1A
        mov     ax, cx
        call    hex16
        mov     ax, dx
        call    hex16
        call    nl
        mov     dx, OFFSET s_1a02
        call    puts
        mov     ah, 0x02
        int     0x1A
        pushf
        call    cf_ah
        mov     ax, cx
        call    hex16
        mov     al, ':'
        call    putc
        mov     al, dh
        call    hex8
        popf
        call    okif_nc
        mov     dx, OFFSET s_1a04
        call    puts
        mov     ah, 0x04
        int     0x1A
        pushf
        call    cf_ah
        mov     ax, cx
        call    hex16
        mov     al, '-'
        call    putc
        mov     ax, dx
        call    hex16
        popf
        call    okif_nc
        mov     dx, OFFSET s_86
        call    puts
        xor     ah, ah
        int     0x1A
        mov     [tick0], dx
        mov     ah, 0x86
        mov     cx, 0x0007              # 500 ms: 0007A120h us
        mov     dx, 0xA120
        int     0x15
        pushf
        call    cf_ah
        xor     ah, ah
        int     0x1A
        sub     dx, [tick0]
        mov     ax, dx
        call    hex16                   # ticks elapsed: ~9
        popf
        jc      nzf1
        cmp     ax, 6
        jb      nzf1
        cmp     ax, 14
        ja      nzf1
        cmp     ax, ax
        call    okif_eq
        ret

#==================================================================== keyboard, mouse
t_kbd_mouse:
        mov     dx, OFFSET s_1602
        call    puts
        mov     ah, 0x02
        int     0x16
        call    hex8
        call    nl
        mov     dx, OFFSET s_1612
        call    puts
        mov     ah, 0x12
        int     0x16
        call    hex16
        call    nl
        mov     dx, OFFSET s_c205       # PS/2 mouse services the mouse driver probes with
        call    puts
        mov     ax, 0xC205
        mov     bh, 3
        int     0x15
        call    cf_ah
        call    nl
        mov     dx, OFFSET s_c201
        call    puts
        mov     ax, 0xC201
        mov     bx, 0xEEEE
        int     0x15
        call    cf_ah
        mov     ax, bx
        call    hex16                   # BH = ID (00), BL = AAh
        call    nl
        mov     dx, OFFSET s_c204
        call    puts
        mov     ax, 0xC204
        mov     bh, 0xEE
        int     0x15
        call    cf_ah
        mov     al, bh
        call    hex8
        call    nl
        mov     dx, OFFSET s_c206
        call    puts
        mov     ax, 0xC206
        mov     bh, 0
        mov     bl, 0xEE
        int     0x15
        call    cf_ah
        mov     al, bl
        call    hex8
        mov     al, ' '
        call    putc
        mov     al, cl
        call    hex8
        mov     al, ' '
        call    putc
        mov     al, dl
        call    hex8
        call    nl
        mov     dx, OFFSET s_33
        call    puts
        xor     ax, ax
        mov     es, ax
        mov     ax, es:[0x33 * 4 + 2]
        push    ds
        pop     es
        test    ax, ax
        jz      1f
        xor     ax, ax
        int     0x33
        call    hex16
        mov     al, ' '
        call    putc
        mov     ax, bx
        call    hex16
        call    nl
        ret
1:      mov     dx, OFFSET s_nodrv
        call    puts
        ret

#==================================================================== the disk tests under memory pressure
t_pressure:
        mov     bx, 0xFFFF
        mov     ah, 0x48
        int     0x21                    # fails: BX = the largest block
        mov     [pbl], bx
        mov     ah, 0x48
        int     0x21
        jc      9f
        mov     [pseg], ax
        mov     dx, OFFSET s_took
        call    puts
        mov     ax, [pbl]
        call    hex16
        mov     al, '@'
        call    putc
        mov     ax, [pseg]
        call    hex16
        call    nl
        mov     bx, [pbl]               # fill it with CCh, 4 KB (256 paragraphs) at a time
        mov     dx, [pseg]
        push    es
1:      test    bx, bx
        jz      3f
        mov     es, dx
        xor     di, di
        mov     cx, 256 * 8             # (words of 16 paragraphs * 256 = 4 KB)
        cmp     bx, 256
        jae     2f
        mov     cx, bx
        shl     cx, 3
2:      mov     ax, 0xCCCC
        rep stosw
        add     dx, 256
        sub     bx, 256
        jae     1b
3:      pop     es
        call    t_ebda
        call    t_disk
        mov     es, [pseg]
        mov     ah, 0x49
        int     0x21
        push    ds
        pop     es
        ret
9:      mov     dx, OFFSET s_noalloc
        call    puts
        ret

#==================================================================== output
puts:   push    ax                      # DS:DX = '$'-terminated
        mov     ah, 0x09
        int     0x21
        pop     ax
        ret
putc:   push    ax
        push    dx
        mov     dl, al
        mov     ah, 0x02
        int     0x21
        pop     dx
        pop     ax
        ret
nl:     push    ax
        mov     al, 13
        call    putc
        mov     al, 10
        call    putc
        pop     ax
        ret
hex32:  push    eax
        shr     eax, 16
        call    hex16
        pop     eax
hex16:  push    ax
        mov     al, ah
        call    hex8
        pop     ax
hex8:   push    ax
        shr     al, 4
        call    hexd
        pop     ax
        push    ax
        call    hexd
        pop     ax
        ret
hexd:   and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     putc
        add     al, 7
        jmp     putc
cf_ah:  pushf                           # "CF=x AH=yy " (all registers kept)
        push    dx
        push    ax
        mov     dx, OFFSET s_cf
        call    puts
        mov     al, '0'
        jnc     1f
        mov     al, '1'
1:      call    putc
        mov     dx, OFFSET s_ah
        call    puts
        pop     ax
        push    ax
        mov     al, ah
        call    hex8
        mov     al, ' '
        call    putc
        pop     ax
        pop     dx
        popf
        ret
okif_eq:jne     fail
ok:     mov     dx, OFFSET s_ok
        call    puts
        ret
okif_nc:jc      fail
        jmp     ok
okif_ae:jb      fail
        jmp     ok
nzf1:   or      sp, sp                  # (a call failed with CF: make the equality check fail)
        jmp     okif_eq
fail:   inc     word ptr [nfail]
        mov     dx, OFFSET s_fail
        call    puts
        ret

#==================================================================== data
s_title: .ascii "BIOSTEST - system BIOS services, one by one\r\n$"
s_int11: .ascii "INT 11h equipment      $"
s_int12: .ascii "INT 12h base memory KB $"
s_ebda:  .ascii "EBDA 40:0Eh, size KB   $"
s_c1:    .ascii "INT 15h C1h EBDA seg   $"
s_13_00: .ascii "INT 13h 00h reset      $"
s_13_01: .ascii "INT 13h 01h status     $"
s_13_08: .ascii "INT 13h 08h params     $"
s_13_41: .ascii "INT 13h 41h ext check  $"
s_13_48: .ascii "INT 13h 48h sectors    $"
s_13_02: .ascii "INT 13h 02h CHS LBA 0  $"
s_13_42: .ascii "INT 13h 42h LBA 0 =CHS $"
s_multi: .ascii "42h 64 sect = 64 x 1   $"
s_end:   .ascii "42h past the end: err  $"
s_rand:  .ascii "42h 200 random x2 same $"
s_88:    .ascii "INT 15h 88h ext KB     $"
s_e801:  .ascii "INT 15h E801h          $"
s_e820:  .ascii "INT 15h E820h $"
s_c0:    .ascii "INT 15h C0h config     $"
s_87:    .ascii "INT 15h 87h move 2MB   $"
s_1a00:  .ascii "INT 1Ah 00h ticks      $"
s_1a02:  .ascii "INT 1Ah 02h RTC time   $"
s_1a04:  .ascii "INT 1Ah 04h RTC date   $"
s_86:    .ascii "INT 15h 86h 500ms ticks$"
s_1602:  .ascii "INT 16h 02h shifts     $"
s_1612:  .ascii "INT 16h 12h ext shifts $"
s_33:    .ascii "INT 33h mouse reset    $"
s_c205:  .ascii "INT 15h C205h init 3   $"
s_c201:  .ascii "INT 15h C201h reset    $"
s_c204:  .ascii "INT 15h C204h type     $"
s_c206:  .ascii "INT 15h C206h status   $"
s_nodrv: .ascii "(no mouse driver)\r\n$"
s_press: .ascii "\r\n--- again with all free DOS memory taken and filled with CCh ---\r\n$"
s_took:  .ascii "took paragraphs @ seg  $"
s_noalloc: .ascii "(could not allocate)\r\n$"
s_cf:    .ascii "CF=$"
s_ah:    .ascii " AH=$"
s_ok:    .ascii " OK\r\n$"
s_fail:  .ascii " FAIL\r\n$"
s_sum1:  .ascii "\r\nfailures: $"
s_sum2:  .ascii "\r\n$"
        .p2align 2
seed:   .long   0x12345678
total:  .long   0
nfail:  .word   0
cnt:    .word   0
tick0:  .word   0
ebda:   .word   0
seg_a:  .word   0
seg_b:  .word   0
seg_ds: .word   0
pbl:    .word   0
pseg:   .word   0
        .p2align 2
dap:    .fill   16, 1, 0
params: .fill   32, 1, 0
gdt87:  .fill   48, 1, 0
        .p2align 4
buf1:   .fill   512, 1, 0
buf2:   .fill   512, 1, 0
