# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Power-on self test: from the reset vector (F000:E05B) to INT 19h.
# The CPU starts at F000:FFF0 with CS base 0xF0000 on the board (no high ROM alias) and
# FFFF0000h in QEMU; both reach here through the far jump at FFF0h.

post_start:
        cli
        cld
        # ---- CMOS shutdown status: a 286-style return from protected mode through a reset
        mov     al, 0x0F
        call    cmos_read
        mov     bl, al
        mov     ax, 0x000F
        call    cmos_write
        xor     ax, ax
        mov     ds, ax
        cmp     bl, 0x05                # EOI, then jump through 40:67h
        jne     1f
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        jmp     dword ptr ds:[0x467]
1:      cmp     bl, 0x0A                # jump through 40:67h
        jne     1f
        jmp     dword ptr ds:[0x467]
1:      # ---- warm boot (1234h at 40:72h): a full hardware reset instead (see inc/config.inc)
        mov     ax, ds:[0x472]
        mov     word ptr ds:[0x472], 0
        cmp     ax, 0x1234
        jne     1f
        call    hw_reset                # returns only if no reset happened
1:
        # ---- stack, caches
        xor     ax, ax
        mov     ss, ax
        mov     sp, 0x7C00
        mov     eax, cr0                # caches on (a 486 starts with CD = NW = 1; our core already 0)
        and     eax, 0x9FFFFFFF
        mov     cr0, eax
        POST    0x01
        call    init_ivt_bda
        POST    0x02
        call    init_pic
        call    init_pit
        call    init_dma
        POST    0x03
        call    init_rtc
        call    init_memory
        POST    0x04
        call    init_fpu
        sti
        POST    0x05
        call    init_kbd
        POST    0x06
        call    init_video
        POST    0x07
        call    scan_option_roms        # (every option ROM before the screen is drawn: their
        POST    0x08                    #  init may set modes or fonts)
        call    init_settings
        call    pos_init                # display positions (CMOS / flash) into the hardware
        call    init_hd
        call    cd_init                 # the CD-ROM drive: its discs from the card's CDROMS partition
        POST    0x09
        call    logo_show               # logo + banner, then the messages below it
        call    summary
        POST    0x0A
        call    logo_hold               # 5 s with the logo on screen (DEL: Setup, a key skips it)
        call    cd_poll_save            # (a disc the CD-ROM menu changed meanwhile: remembered)
        call    nv_arm                  # (the menu's records after the boot: the next free flash slot)
        call    nv_lock                 # (the settings flash: closed until the next reset)
        call    hd_lock                 # (the disk size port likewise)
        call    cd_lock                 # (and the CD-ROM drive's tables)
        call    post_done
        int     0x19
        jmp     .                       # (INT 19h does not return)

# Request a full hardware reset: 8042 pulse (FEh), then port 92h fast reset.
hw_reset:
        mov     cx, 0xFFFF
1:      in      al, P_KBSTAT
        test    al, 2
        loopnz  1b
        mov     al, 0xFE
        out     P_KBSTAT, al
        mov     cx, 0xFFFF
1:      in      al, 0x80                # (a delay)
        loop    1b
        in      al, 0x92
        or      al, 1
        out     0x92, al
        mov     cx, 0xFFFF
1:      in      al, 0x80
        loop    1b
        ret

# ---------------------------------------------------------------- IVT and BDA
init_ivt_bda:
        xor     ax, ax
        mov     es, ax
        xor     di, di
        mov     cx, 256                 # every vector: IRET (no zero vectors)
1:      mov     ax, offset dummy_iret
        stosw
        mov     ax, 0xF000
        stosw
        loop    1b
        xor     ax, ax                  # BDA 40:00-40:FF and 50:00-50:FF: 0
        mov     cx, 256
        rep stosw
        lea     si, vector_table
2:      mov     bx, cs:[si]             # { vector, offset } pairs, segment F000h
        cmp     bx, 0xFFFF
        je      3f
        shl     bx, 2
        mov     ax, cs:[si + 2]
        mov     es:[bx], ax
        mov     word ptr es:[bx + 2], 0xF000
        add     si, 4
        jmp     2b
3:      mov     word ptr es:[0x1F * 4], 0           # data pointers the VGA BIOS fills in
        mov     word ptr es:[0x1F * 4 + 2], 0
        mov     word ptr es:[0x43 * 4], offset font8x8_lo
        mov     word ptr es:[0x41 * 4], E_FDPT0     # fixed disk parameter tables in the EBDA
        mov     word ptr es:[0x41 * 4 + 2], CFG_EBDA_SEG
        mov     word ptr es:[0x46 * 4], E_FDPT1
        mov     word ptr es:[0x46 * 4 + 2], CFG_EBDA_SEG
        # BDA
        mov     ax, 0x40
        mov     ds, ax
        mov     word ptr ds:[B_EBDA], CFG_EBDA_SEG
        mov     word ptr ds:[B_MEMKB], 639
        mov     word ptr ds:[B_KBHEAD], B_KBBUF
        mov     word ptr ds:[B_KBTAIL], B_KBBUF
        mov     word ptr ds:[B_KBSTART], B_KBBUF
        mov     word ptr ds:[B_KBEND], B_KBBUF + 32
        mov     byte ptr ds:[B_KBF3], 0x10          # 101-key keyboard
        mov     word ptr ds:[B_EQUIP], 0x1020       # 80x25 colour, game port (201h), no floppy, no serial / parallel
        # EBDA: 1 KB, cleared
        mov     ax, CFG_EBDA_SEG
        mov     es, ax
        xor     di, di
        xor     ax, ax
        mov     cx, 512
        rep stosw
        mov     byte ptr es:[E_SIZE], 1
        ret

# ---------------------------------------------------------------- PIC, PIT, DMA, RTC
init_pic:
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x70
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xB8                # master: IRQ 0, 1, 2 (cascade), 6 (floppy: left on, as PC BIOSes do; Windows'
                                        # floppy driver waited for ever for it)
        out     0x21, al
        mov     al, 0x9F                # slave: IRQ 13 (x87), 14 (IDE)
        out     0xA1, al
        ret

init_pit:
        mov     al, 0x36                # counter 0: mode 3, 18.2 Hz
        out     0x43, al
        xor     al, al
        out     0x40, al
        out     0x40, al
        mov     al, 0xB6                # counter 2: mode 3, 896 Hz (beep), gate off
        out     0x43, al
        mov     ax, 1331
        out     0x42, al
        mov     al, ah
        out     0x42, al
        in      al, 0x61
        and     al, 0xFC
        out     0x61, al
        ret

init_dma:
        out     0x0D, al                # master clear, both controllers
        out     0xDA, al
        mov     al, 0xC0                # channel 4: cascade
        out     0xD6, al
        xor     al, al
        out     0xD4, al                # unmask channel 4
        mov     al, 0x0F                # channels 0-3 masked
        out     0x0F, al
        mov     al, 0x0E                # channels 5-7 masked, 4 not
        out     0xDE, al
        xor     al, al                  # page registers
        out     0x81, al
        out     0x82, al
        out     0x83, al
        out     0x87, al
        out     0x89, al
        out     0x8A, al
        out     0x8B, al
        out     0x8F, al
        ret

init_rtc:
        mov     ax, 0x260A              # register A: 32.768 kHz, 1024 Hz periodic rate
        call    cmos_write
        mov     al, 0x0B                # register B: 24 h, BCD, no interrupts (keep DST bit)
        call    cmos_read
        and     al, 0x01
        or      al, 0x02
        mov     ah, al
        mov     al, 0x0B
        call    cmos_write
        mov     al, 0x0C
        call    cmos_read
        mov     al, 0x0D
        call    cmos_read
        ret

# ---------------------------------------------------------------- memory
# Base memory: 639 KB + the 1 KB EBDA. Above 1 MB: CMOS 30h/31h (KB, up to 63 MB) and
# 34h/35h (64 KB units above 16 MB) - as QEMU and tools/mkbootcfg.py write them - capped at
# CFG_MAX_MEM_MB. No probing: the board's DDR3 above 128 MB is the framebuffer.
init_memory:
        mov     al, 0x35
        call    cmos_read
        mov     ah, al
        mov     al, 0x34
        call    cmos_read
        movzx   eax, ax
        test    eax, eax
        jz      1f
        shl     eax, 6                  # KB above 16 MB
        add     eax, 15 * 1024
        jmp     2f
1:      mov     al, 0x31
        call    cmos_read
        mov     ah, al
        mov     al, 0x30
        call    cmos_read
        movzx   eax, ax
2:      cmp     eax, (CFG_MAX_MEM_MB - 1) * 1024
        jbe     3f
        mov     eax, (CFG_MAX_MEM_MB - 1) * 1024
3:      push    CFG_EBDA_SEG
        pop     es
        mov     es:[E_EXTKB], eax
        ret

# SI = the CPU's name (cs: string): "Pentium" when CPUID leaf 1 reports family 5 or later, else "486". Keeps the other
# registers (CPUID writes EAX / EBX / ECX / EDX). Both cores have CPUID.
cpu_name:
        push    eax
        push    ebx
        push    ecx
        push    edx
        mov     eax, 1
        cpuid
        lea     si, msg_c486
        and     ah, 0x0F
        cmp     ah, 5
        jb      1f
        lea     si, msg_c586
1:      pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        ret

# ---------------------------------------------------------------- x87
init_fpu:
        push    CFG_EBDA_SEG
        pop     es
        fninit
        push    0x5A5A
        mov     bp, sp
        fnstsw  [bp]
        cmp     byte ptr [bp], 0
        jne     1f
        fnstcw  [bp]
        mov     ax, [bp]
        and     ax, 0x103F
        cmp     ax, 0x003F
        jne     1f
        mov     byte ptr es:[E_FPU], 1
        push    0x40
        pop     ds
        or      word ptr ds:[B_EQUIP], 0x0002
1:      add     sp, 2
        ret

# ---------------------------------------------------------------- video
# The VGA BIOS at C0000h (55 AA, checksum), then POST messages go to the screen too.
init_video:
        call    qemu_load_vga_rom       # (QEMU only, see qemu.S)
        mov     ax, 0xC000
        call    call_option_rom
        jc      1f
        push    CFG_EBDA_SEG
        pop     es
        mov     byte ptr es:[E_VIDEO], 1
1:      ret

# AX = segment: if it holds a valid option ROM (55 AA, size byte, checksum 0), far-call
# its entry (offset 3). CF = no ROM. Returns AX = size in 2 KB units (at least 1).
call_option_rom:
        push    ds
        mov     ds, ax
        cmp     word ptr ds:[0], 0xAA55
        jne     8f
        movzx   cx, byte ptr ds:[2]
        test    cx, cx
        jz      8f
        shl     cx, 9                   # bytes (up to 127.5 KB: CX wraps above 64 KB - rare)
        xor     si, si
        xor     bl, bl
1:      add     bl, [si]
        inc     si
        loop    1b
        test    bl, bl
        jnz     8f
        push    ds
        push    ax
        pushad
        push    es
        push    ds                      # far call DS:0003
        push    0x0003
        mov     bp, sp
        call    dword ptr [bp]
        add     sp, 4
        pop     es
        popad
        pop     ax
        pop     ds
        movzx   ax, byte ptr ds:[2]
        add     ax, 3
        shr     ax, 2                   # 2 KB units, rounded up
        pop     ds
        clc
        ret
8:      mov     ax, 1
        pop     ds
        stc
        ret

# C8000h-DFFFFh in 2 KB steps
scan_option_roms:
        mov     dx, 0xC800
1:      mov     ax, dx
        call    call_option_rom
        shl     ax, 7                   # 2 KB = 80h paragraphs
        add     dx, ax
        cmp     dx, 0xE000
        jb      1b
        ret

# ---------------------------------------------------------------- messages
banner:
        lea     si, msg_banner
        call    puts
        ret

summary:
        push    CFG_EBDA_SEG
        pop     es
        lea     si, msg_cpu
        call    puts
        call    cpu_name                # "486" / "Pentium": from CPUID (the CPU586 build reports family 5)
        call    puts
        lea     si, msg_comma
        call    puts
        lea     si, msg_fpu_yes
        cmp     byte ptr es:[E_FPU], 1
        je      1f
        lea     si, msg_fpu_no
1:      call    puts
        lea     si, msg_mem
        call    puts
        mov     eax, es:[E_EXTKB]
        add     eax, 640
        call    putdec
        lea     si, msg_kb
        call    puts
        test    byte ptr es:[E_HD_FLAGS], 1
        jz      2f
        lea     si, msg_hd
        call    puts
        movzx   eax, word ptr es:[E_HD_PCYL]
        call    putdec
        mov     al, '/'
        call    putc
        movzx   eax, word ptr es:[E_HD_PHEAD]
        call    putdec
        mov     al, '/'
        call    putc
        movzx   eax, word ptr es:[E_HD_PSPT]
        call    putdec
        mov     al, ' '
        call    putc
        mov     eax, es:[E_HD_TOTAL]
        shr     eax, 11                 # MB
        call    putdec
        lea     si, msg_mb
        call    puts
        test    byte ptr es:[E_HD_FLAGS], 2
        jz      3f
        lea     si, msg_lba
        call    puts
3:      movzx   bx, byte ptr es:[E_HD_SRC]              # where the size came from
        shl     bx, 1
        mov     si, cs:[msg_hdsrc + bx]
        call    puts
        lea     si, msg_nl
        call    puts
        call    cd_summary
        jmp     fd_summary
2:      lea     si, msg_nohd
        call    puts
        call    cd_summary
        jmp     fd_summary

# just before INT 19h
post_done:
        call    rtc_to_ticks            # the time of day (BDA ticks) from the RTC
        xor     ax, ax
        mov     ds, ax
        mov     word ptr ds:[0x472], 0
        ret

        .section .rodata
msg_banner:  .ascii "Vayner Systems BIOS v"
             VERSION_STR
             .asciz "\n"
msg_cpu:     .asciz "CPU "
msg_comma:   .asciz ", "
msg_c486:    .asciz "486"
msg_c586:    .asciz "Pentium"
msg_fpu_yes: .asciz "x87 present\n"
msg_fpu_no:  .asciz "no x87\n"
msg_mem:     .asciz "Memory "
msg_kb:      .asciz " KB\n"
msg_hd:      .asciz "Hard disk 0: "
msg_mb:      .asciz " MB"
msg_lba:     .asciz ", LBA"
msg_nl:      .asciz "\n"
msg_nohd:    .asciz "No hard disk\n"
msg_hdsrc:   .word  msg_hds0, msg_hds1, msg_hds2, msg_hds3
msg_hds0:    .asciz " (bitstream size)"
msg_hds1:    .asciz " (card)"
msg_hds2:    .asciz " (partitions)"
msg_hds3:    .asciz " (with CDROMS)"
        .text
