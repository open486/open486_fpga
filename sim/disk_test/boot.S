# Disk boot test: the MBR of the simulated SD card image (tools/mkdisktest.py).
#
# The BIOS loads this to 0x7C00 and jumps here with DL = boot drive (0x80).
# It checks the whole IDE-on-SD path through the BIOS:
#   1. prints "SD boot" (screen via INT 10h and the console port 0x8888)
#   2. INT 13h AH=02: reads sector 2 (CHS 0/0/2 = LBA 1) and checks its pattern
#   3. INT 13h AH=03: writes a pattern to CHS 0/0/3 (LBA 2), reads it back, compares
#   4. INT 13h AH=42: extended (LBA) read of LBA 1, compares with step 2
# and exits through port 0x888C (0 = pass, else the number of the failing step).

    .code16
    .intel_syntax noprefix
    .text
    .globl _start
_start:
    cli
    xor  ax, ax
    mov  ds, ax
    mov  es, ax
    mov  ss, ax
    mov  sp, 0x7C00
    sti
    mov  [drive], dl

    lea  si, msg_boot
    call print

# ---- 1: CHS read of LBA 1 into 0x8000, expect bytes i ^ 0x5A
    mov  bl, 1
    mov  ax, 0x0201              # read, 1 sector
    mov  cx, 0x0002              # cylinder 0, sector 2
    xor  dh, dh
    mov  dl, [drive]
    mov  bx, 0x8000
    int  0x13
    mov  bl, 2
    jc   fail
    mov  si, 0x8000
    xor  cx, cx
1:  mov  al, cl
    xor  al, 0x5A
    cmp  [si], al
    jne  fail
    inc  si
    inc  cx
    cmp  cx, 512
    jne  1b
    lea  si, msg_read
    call print

# ---- 2: write a pattern to LBA 2, read it back into 0xA000
    mov  di, 0x9000
    xor  cx, cx
2:  mov  al, cl
    add  al, 0x33
    mov  [di], al
    inc  di
    inc  cx
    cmp  cx, 512
    jne  2b
    mov  ax, 0x0301              # write, 1 sector
    mov  cx, 0x0003
    xor  dh, dh
    mov  dl, [drive]
    mov  bx, 0x9000
    int  0x13
    mov  bl, 3
    jc   fail
    mov  ax, 0x0201
    mov  cx, 0x0003
    xor  dh, dh
    mov  dl, [drive]
    mov  bx, 0xA000
    int  0x13
    mov  bl, 4
    jc   fail
    mov  si, 0x9000
    mov  di, 0xA000
    mov  cx, 512
    cld
    repe cmpsb
    mov  bl, 5
    jne  fail
    lea  si, msg_write
    call print

# ---- 3: extended read of LBA 1 into 0xB000
    mov  ah, 0x42
    mov  dl, [drive]
    lea  si, dap
    int  0x13
    mov  bl, 6
    jc   fail
    mov  si, 0x8000
    mov  di, 0xB000
    mov  cx, 512
    repe cmpsb
    mov  bl, 7
    jne  fail
    lea  si, msg_lba
    call print

    lea  si, msg_pass
    call print
    xor  al, al
    jmp  finish

fail:
    lea  si, msg_fail
    call print
    mov  al, bl
finish:
    mov  dx, 0x888C
    out  dx, al
3:  hlt
    jmp  3b

# print the zero-terminated string at DS:SI on the screen and the console port
print:
    push ax
    push bx
    push dx
4:  lodsb
    or   al, al
    jz   5f
    mov  dx, 0x8888
    out  dx, al
    mov  ah, 0x0E
    mov  bx, 0x0007
    int  0x10
    jmp  4b
5:  pop  dx
    pop  bx
    pop  ax
    ret

drive:     .byte 0
    .p2align 2
dap:       .byte 0x10, 0          # disk address packet
           .word 1                # sectors
           .word 0xB000, 0x0000   # buffer offset, segment
           .quad 1                # LBA
msg_boot:  .asciz "SD boot\r\n"
msg_read:  .asciz "CHS read ok\r\n"
msg_write: .asciz "write+readback ok\r\n"
msg_lba:   .asciz "LBA read ok\r\n"
msg_pass:  .asciz "DISK TEST PASS\r\n"
msg_fail:  .asciz "DISK TEST FAIL\r\n"

    .org 446                      # partition table: one active FAT16 partition from LBA 1
    .byte 0x80, 0, 2, 0, 0x06, 0, 0, 0
    .long 1, 4031
    .org 510
    .byte 0x55, 0xAA
