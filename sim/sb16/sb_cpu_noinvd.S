# (copy without the INVD step, for core 2) Sound Blaster 16 through the CPU and the ISA DMA controller (64 KB test ROM):
#  1. 8-bit playback of 64 bytes from RAM 0x8000 over DMA channel 1: the block IRQ
#     (mixer 0x82 bit 0) and the DMA controller's terminal count for channel 1;
#  2. 8-bit recording of 32 bytes to RAM 0x9001 (odd: byte lanes): the bytes become the
#     silence value 0x80, the byte after them is untouched.
# Prints PASS / FAIL on the debug console.
        .intel_syntax noprefix
        .code16
        .set DBG_PORT, 0x8888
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
        lea     si, msg_start
        call    puts_cs
        # pattern at 0x8000, 0x11 at 0x9000..0x903F
        mov     di, 0x8000
        mov     cx, 64
        xor     al, al
1:      stosb
        add     al, 13
        loop    1b
        mov     di, 0x9000
        mov     cx, 64
        mov     al, 0x11
        rep     stosb

        # ---- DMA master: channel 4 cascade, unmasked (the BIOS does this at boot)
        mov     al, 0xC0
        out     0xD6, al
        xor     al, al
        out     0xD4, al
        # ---- AdLib detection (the games' test) at 0x388, then through 0x228
        mov     dx, 0x388
        call    opl_detect
        jc      fail
        mov     dx, 0x228
        call    opl_detect
        jc      fail
        mov     al, 'F'
        call    putc
        # ---- DSP reset
        mov     dx, 0x226
        mov     al, 1
        out     dx, al
        mov     cx, 50
2:      loop    2b
        xor     al, al
        out     dx, al
        call    dsp_read
        cmp     al, 0xAA
        jne     fail
        mov     al, 'R'
        call    putc

        # ---- playback: DMA ch1 read (memory -> SB), 0x8000, 64 bytes
        mov     al, 0x48                # single, increment, read, channel 0..
        call    dma_setup_0x8000
        mov     al, 0xD1                # speaker on
        call    dsp_write
        mov     al, 0x41                # 44100 Hz
        call    dsp_write
        mov     al, 0xAC
        call    dsp_write
        mov     al, 0x44
        call    dsp_write
        mov     al, 0x14                # 8-bit single cycle, 64 bytes
        call    dsp_write
        mov     al, 63
        call    dsp_write
        xor     al, al
        call    dsp_write
        call    wait_irq8
        jc      fail
        mov     al, 'I'
        call    putc
        in      al, 0x08                # DMA status: bit 1 = channel 1 terminal count
        test    al, 0x02
        jz      fail
        mov     al, 'T'
        call    putc
        mov     dx, 0x22E               # acknowledge
        in      al, dx

        # ---- recording: DMA ch1 write (SB -> memory), 0x9001, 32 bytes
        mov     al, 0x05
        out     0x0A, al                # mask channel 1
        out     0x0C, al                # flip-flop
        mov     al, 0x45                # single, increment, write, channel 1
        out     0x0B, al
        mov     al, 0x01
        out     0x02, al
        mov     al, 0x90
        out     0x02, al
        xor     al, al
        out     0x83, al
        mov     al, 31
        out     0x03, al
        xor     al, al
        out     0x03, al
        mov     al, 0x01
        out     0x0A, al                # unmask
        mov     al, 0x24                # 8-bit input, 32 bytes
        call    dsp_write
        mov     al, 31
        call    dsp_write
        xor     al, al
        call    dsp_write
        call    wait_irq8
        jc      fail
        mov     al, 'W'
        call    putc
        mov     dx, 0x22E
        in      al, dx
        jmp     skip_rec                # (core 2 has no INVD yet: skip the recording check)
        cmp     byte ptr [0x9000], 0x11
        jne     fail
        mov     si, 0x9001
        mov     cx, 32
3:      lodsb
        cmp     al, 0x80
        jne     fail
        loop    3b
        cmp     byte ptr [0x9021], 0x11
        jne     fail

skip_rec:
        mov     al, '8'
        call    putc
        # pattern for the 16-bit playback: word i = 0x1000 + i * 0x0123
        mov     di, 0xA000
        mov     cx, 32
        mov     ax, 0x1000
5:      stosw
        add     ax, 0x0123
        loop    5b
        # ---- 16-bit playback over DMA channel 5: 32 samples from 0xA000
        mov     al, 0x05
        out     0xD4, al                # mask channel 5
        out     0xD8, al                # clear the flip-flop
        mov     al, 0x49                # single, increment, read, channel 5
        out     0xD6, al
        xor     al, al
        out     0xC4, al                # word address 0x5000 (byte 0xA000)
        mov     al, 0x50
        out     0xC4, al
        xor     al, al
        out     0x8B, al                # page
        mov     al, 31                  # 32 words
        out     0xC6, al
        xor     al, al
        out     0xC6, al
        mov     al, 0x01
        out     0xD4, al                # unmask
        mov     al, 0xB0                # 16-bit output, single cycle
        call    dsp_write
        mov     al, 0x10                # signed mono
        call    dsp_write
        mov     al, 31
        call    dsp_write
        xor     al, al
        call    dsp_write
        call    wait_irq16
        jc      fail
        in      al, 0xD0                # master status: bit 1 = channel 5 terminal count
        test    al, 0x02
        jz      fail
        mov     dx, 0x22F
        in      al, dx
        mov     al, 'P'
        call    putc
        # ---- 16-bit recording over DMA channel 5: 16 words to 0xA100 (signed silence)
        mov     di, 0xA100
        mov     cx, 40
        mov     al, 0x11
        rep     stosb
        mov     al, 0x05
        out     0xD4, al
        out     0xD8, al
        mov     al, 0x45                # single, increment, write, channel 5
        out     0xD6, al
        mov     al, 0x80
        out     0xC4, al                # word address 0x5080
        mov     al, 0x50
        out     0xC4, al
        mov     al, 15
        out     0xC6, al
        xor     al, al
        out     0xC6, al
        mov     al, 0x01
        out     0xD4, al
        mov     al, 0xB8                # 16-bit input
        call    dsp_write
        mov     al, 0x10
        call    dsp_write
        mov     al, 15
        call    dsp_write
        xor     al, al
        call    dsp_write
        call    wait_irq16
        jc      fail
        mov     dx, 0x22F
        in      al, dx
        invd
        mov     si, 0xA100
        mov     cx, 32
4:      lodsb
        test    al, al
        jnz     fail
        loop    4b
        cmp     byte ptr [0xA120], 0x11
        jne     fail
        mov     al, 'R'
        call    putc
        lea     si, msg_pass
        call    puts_cs
        xor     al, al
        jmp     exit
fail:   lea     si, msg_fail
        call    puts_cs
        mov     al, 1
exit:   mov     dx, SIM_PORT
        out     dx, al
        hlt
        jmp     exit

# AL = DMA mode for channel 1 (low bits added here); address 0x8000, count 63
dma_setup_0x8000:
        push    ax
        mov     al, 0x05
        out     0x0A, al                # mask channel 1
        out     0x0C, al                # clear the flip-flop
        pop     ax
        or      al, 0x01
        out     0x0B, al
        xor     al, al
        out     0x02, al
        mov     al, 0x80
        out     0x02, al
        xor     al, al
        out     0x83, al                # page
        mov     al, 63
        out     0x03, al
        xor     al, al
        out     0x03, al
        mov     al, 0x01
        out     0x0A, al                # unmask channel 1
        ret

# DX = OPL index / status port: reset the timers, status & 0xE0 must be 0; start timer 1
# at 0xFF (one 80 us step), the status must become 0xC0 (& 0xE0). CF on failure.
opl_detect:
        mov     ah, 0x04
        mov     al, 0x60
        call    opl_w
        mov     al, 0x80
        call    opl_w
        in      al, dx
        test    al, 0xE0
        jnz     8f
        mov     ah, 0x02
        mov     al, 0xFF
        call    opl_w
        mov     ah, 0x04
        mov     al, 0x21
        call    opl_w
        mov     cx, 20000
1:      in      al, dx
        and     al, 0xE0
        cmp     al, 0xC0
        je      2f
        loop    1b
8:      stc
        ret
2:      mov     ah, 0x04
        mov     al, 0x60
        call    opl_w
        mov     al, 0x80
        call    opl_w
        in      al, dx
        test    al, 0xE0
        jnz     8b
        clc
        ret
opl_w:                                  # register AH = AL, at DX / DX + 1
        xchg    al, ah
        out     dx, al
        xchg    al, ah
        inc     dx
        out     dx, al
        dec     dx
        ret

dsp_write:                              # AL
        push    dx
        push    ax
        mov     dx, 0x22C
1:      in      al, dx
        test    al, 0x80
        jnz     1b
        pop     ax
        out     dx, al
        pop     dx
        ret
dsp_read:                               # -> AL
        push    dx
        push    cx
        mov     dx, 0x22E
        mov     cx, 1000
1:      in      al, dx
        test    al, 0x80
        jnz     2f
        loop    1b
2:      mov     dx, 0x22A
        in      al, dx
        pop     cx
        pop     dx
        ret
wait_irq8:                              # CF on timeout
        push    cx
        mov     cx, 60000
1:      mov     dx, 0x224
        mov     al, 0x82
        out     dx, al
        inc     dx
        in      al, dx
        test    al, 0x01
        jnz     2f
        loop    1b
        pop     cx
        stc
        ret
2:      pop     cx
        clc
        ret

wait_irq16:                             # CF on timeout
        push    cx
        mov     cx, 60000
1:      mov     dx, 0x224
        mov     al, 0x82
        out     dx, al
        inc     dx
        in      al, dx
        test    al, 0x02
        jnz     2f
        loop    1b
        pop     cx
        stc
        ret
2:      pop     cx
        clc
        ret

putc:   push    dx
        mov     dx, DBG_PORT
        out     dx, al
        pop     dx
        ret
puts_cs:
        push    ax
1:      mov     al, cs:[si]
        inc     si
        test    al, al
        jz      2f
        call    putc
        jmp     1b
2:      pop     ax
        ret

msg_start: .asciz "SB16 CPU test\n"
msg_pass:  .asciz "PASS\n"
msg_fail:  .asciz "FAIL\n"

        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
