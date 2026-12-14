# Core 3: VGA planar memory ordering (Wolf3D's mode Y and LatchDrawPic). Not a lockstep test (QEMU's VGA read
# model differs): run it on core 2 and core 3 and compare the rtrace / the final hashes (tools/core3/vga_cmp.sh).
# Mode Y (chain-4 off, planar), then:
#   1. a source pattern in off-screen memory (A000:8000), one byte per plane with a map-mask OUT between stores;
#   2. latch copies, write mode 1, map mask 0Fh: REP MOVSB up (8000 -> 0000), REP MOVSB down (STD, 80FF -> 0CFF),
#      a MOV AL,[SI] / MOV [DI],AL loop (8000 -> 0400), a word-copy loop (MOV AX,[SI] / MOV [DI],AX: 8000 -> 0800);
#   3. stores followed by reads of the same address: write mode 0 with one plane enabled and another plane read
#      (read map select), write mode 1 (latches) then read, set/reset, bit mask;
#   4. every plane read back (read mode 0) and hashed: the hashes end in EAX, EBX, ECX, EDX, ESI, EDI, EBP.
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
        # mode Y: sequencer memory mode = 06h (odd/even off, chain-4 off), map mask 0Fh
        mov     dx, 0x3C4
        mov     ax, 0x0604
        out     dx, ax
        mov     ax, 0x0F02
        out     dx, ax
        # graphics controller: misc 05h (graphics, A0000 64K), mode 00h, set/reset off, function 0, bit mask FFh
        mov     dx, 0x3CE
        mov     ax, 0x0506
        out     dx, ax
        mov     ax, 0x0005
        out     dx, ax
        mov     ax, 0x0001
        out     dx, ax
        mov     ax, 0x0003
        out     dx, ax
        mov     ax, 0xFF08
        out     dx, ax
        mov     ax, 0xA000
        mov     ds, ax
        mov     es, ax
        # background: 0000-1FFF = EEh in every plane
        xor     di, di
        mov     cx, 0x2000
        mov     al, 0xEE
        rep stosb
        # 1. source pattern 8000-80FF: plane p byte i = rol(i + p * 47h, p) ^ (p * 1Bh), a map-mask OUT before each
        xor     bx, bx
p1:     xor     cx, cx
p1p:    mov     dx, 0x3C4
        mov     ah, 1
        shl     ah, cl
        mov     al, 2
        out     dx, ax
        mov     al, cl
        mov     ah, 0x47
        mul     ah
        add     al, bl
        rol     al, cl
        mov     ah, cl
        imul    ax, ax, 0x1B00
        xor     al, ah
        mov     byte ptr [bx + 0x8000], al
        inc     cx
        cmp     cx, 4
        jb      p1p
        inc     bx
        cmp     bx, 0x100
        jb      p1
        # ... and plain stores with a map-mask change between them (no OUT wait in between the two stores of a pair)
        mov     dx, 0x3C4
        mov     ax, 0x0302
        out     dx, ax
        mov     byte ptr [0x1300], 0x11
        mov     byte ptr [0x1301], 0x22
        mov     ax, 0x0C02
        out     dx, ax
        mov     byte ptr [0x1300], 0x33
        mov     byte ptr [0x1302], 0x44
        mov     ax, 0x0F02
        out     dx, ax
        # 2. latch copies: write mode 1, map mask 0Fh
        mov     dx, 0x3CE
        mov     ax, 0x0105
        out     dx, ax
        mov     si, 0x8000
        xor     di, di
        mov     cx, 0x100
        rep movsb
        std
        mov     si, 0x80FF
        mov     di, 0x0CFF
        mov     cx, 0x100
        rep movsb
        cld
        mov     si, 0x8000
        mov     di, 0x0400
        mov     cx, 0x100
lc1:    mov     al, [si]
        mov     [di], al
        inc     si
        inc     di
        loop    lc1
        # a copy with the source read just behind the previous write (dst = src - 1): 8001 -> 8000 (overlapping)
        mov     si, 0x8041
        mov     di, 0x0600
        mov     cx, 0x40
lc2:    mov     al, [si]
        mov     [di], al
        mov     al, [si + 0x10]
        mov     [di + 0x40], al
        inc     si
        inc     di
        loop    lc2
        # word copies (two latch loads, two writes each)
        mov     si, 0x8000
        mov     di, 0x0800
        mov     cx, 0x80
lc3:    mov     ax, [si]
        mov     [di], ax
        add     si, 2
        add     di, 2
        loop    lc3
        # 3. store then read of the same address (left out with --defsym SKIP3=1)
        .ifndef SKIP3
        # 3a. write mode 0, plane (p+1)&3 written, plane p read
        mov     ax, 0x0005
        out     dx, ax
        xor     bx, bx
s3a:    mov     dx, 0x3CE
        mov     ah, bl
        mov     al, 4
        out     dx, ax                              # read map select = p
        mov     dx, 0x3C4
        lea     cx, [bx + 1]
        and     cx, 3
        mov     ah, 1
        shl     ah, cl
        mov     al, 2
        out     dx, ax                              # map mask = plane p + 1
        mov     al, bl
        add     al, 0xA5
        mov     [bx + 0x1000], al
        mov     al, [bx + 0x1000]                   # plane p: still EEh
        mov     ss:[bx + 0x6000], al
        mov     ah, al
        mov     [bx + 0x1010], ax
        mov     ax, [bx + 0x1010]
        mov     ss:[bx + 0x6010], ax
        mov     ss:[bx + 0x6011], ah
        inc     bx
        cmp     bx, 4
        jb      s3a
        mov     ax, 0x0F02
        out     dx, ax
        # 3b. write mode 1: load latches from 8010, store them at 1100, read 1100 (plane 3 selected)
        mov     dx, 0x3CE
        mov     ax, 0x0304
        out     dx, ax
        mov     ax, 0x0105
        out     dx, ax
        mov     al, [0x8010]
        mov     [0x1100], al
        mov     al, [0x1100]
        mov     ss:[0x6020], al
        mov     al, [0x8020]
        mov     [0x1101], al
        mov     [0x1102], al
        mov     al, [0x1102]
        mov     ss:[0x6021], al
        # 3c. set/reset: enable 0Fh, value 05h, write mode 0: the CPU data (00h) is not what lands
        mov     ax, 0x0005
        out     dx, ax
        mov     ax, 0x0F01
        out     dx, ax
        mov     ax, 0x0500
        out     dx, ax
        mov     byte ptr [0x1200], 0x00
        mov     al, [0x1200]
        mov     ss:[0x6022], al
        mov     ax, 0x0001
        out     dx, ax
        # 3d. bit mask 0Fh: the high nibble comes from the latches (loaded from 8030)
        mov     ax, 0x0F08
        out     dx, ax
        mov     al, [0x8030]
        mov     byte ptr [0x1201], 0x5A
        mov     al, [0x1201]
        mov     ss:[0x6023], al
        mov     ax, 0xFF08
        out     dx, ax
        .endif
        # 4. read back every plane: 0000-13FF and 8000-80FF, one hash per plane at 0:6100
        xor     bx, bx
rb:     mov     dx, 0x3CE
        mov     ah, bl
        mov     al, 4
        out     dx, ax
        xor     edx, edx
        xor     si, si
        mov     cx, 0x1400
rb1:    rol     edx, 5
        movzx   eax, byte ptr [si]
        add     edx, eax
        inc     si
        loop    rb1
        mov     si, 0x8000
        mov     cx, 0x100
rb2:    rol     edx, 5
        movzx   eax, byte ptr [si]
        add     edx, eax
        inc     si
        loop    rb2
        shl     bx, 2
        mov     ss:[bx + 0x6100], edx
        shr     bx, 2
        inc     bx
        cmp     bx, 4
        jb      rb
        # hash of the store-then-read results
        xor     ebp, ebp
        mov     si, 0x6000
        mov     cx, 0x30
rb3:    rol     ebp, 7
        movzx   eax, byte ptr ss:[si]
        add     ebp, eax
        inc     si
        loop    rb3
        mov     eax, ss:[0x6100]
        mov     ebx, ss:[0x6104]
        mov     ecx, ss:[0x6108]
        mov     edx, ss:[0x610C]
        mov     esi, ss:[0x6000]
        mov     edi, ss:[0x6020]
        mov     dx, SIM_PORT
        push    ax
        xor     al, al
        out     dx, al
        pop     ax
        mov     edx, ss:[0x610C]
done:   hlt
        jmp     done
        .org    0xFFF0
        ljmp    0xF000, _start
        .org    0x10000
