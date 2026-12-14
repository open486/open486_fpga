# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# The fixed-address part of the ROM (F000:E000-FFFF): the IBM PC/AT entry points and tables
# that old software calls or reads directly, the reset vector, date and model byte.
# Offsets below are relative to F000:E000. Byte FFFFh is the checksum (tools/mkrom.py).

        .section .fixed, "ax"
fixed_start:
        .org    0x005B
        jmp     post_start              # E05B: POST
        .org    0x02C3
        jmp     dummy_iret              # E2C3: NMI
        .org    0x03FE
        jmp     int13                   # E3FE: INT 13h (fixed disk)
        .org    0x06F2
        jmp     int19                   # E6F2: INT 19h
        .org    0x06F5
config_table:                           # E6F5: INT 15h C0h
        .word   8
        .byte   0xFC                    # model: AT
        .byte   0x01                    # submodel
        .byte   0x00                    # BIOS revision
        .byte   0x74                    # second PIC, RTC, INT 15h 4Fh called by INT 09h, EBDA
        .byte   0x40                    # INT 16h AH=09h supported
        .byte   0, 0, 0
        .org    0x0739
        jmp     int14                   # E739: INT 14h
        .org    0x082E
        jmp     int16                   # E82E: INT 16h
        .org    0x0987
        jmp     int09                   # E987: INT 09h
        .org    0x0C59
        jmp     int40                   # EC59: INT 13h floppy (INT 40h)
        .org    0x0F57
        jmp     dummy_irq_master        # EF57: INT 0Eh
        .org    0x0FC7
floppy_params:                          # EFC7: INT 1Eh diskette parameters (1.44 MB)
        .byte   0xAF, 0x02, 0x25, 0x02, 0x12, 0x1B, 0xFF, 0x6C, 0xF6, 0x0F, 0x08
        .org    0x0FD2
        jmp     int17                   # EFD2: INT 17h
        .org    0x1065
        jmp     dummy_iret              # F065: INT 10h (until a VGA BIOS takes it)
        .org    0x10A4
video_params:                           # F0A4: INT 1Dh 6845 parameters (CGA / MDA)
        .byte   0x38, 0x28, 0x2D, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0
        .byte   0x71, 0x50, 0x5A, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0
        .byte   0x38, 0x28, 0x2D, 0x0A, 0x7F, 0x06, 0x64, 0x70, 0x02, 0x01, 0x06, 0x07, 0, 0, 0, 0
        .byte   0x61, 0x50, 0x52, 0x0F, 0x19, 0x06, 0x19, 0x19, 0x02, 0x0D, 0x0B, 0x0C, 0, 0, 0, 0
        .word   0x0800, 0x1000, 0x4000, 0x4000
        .byte   0x28, 0x28, 0x50, 0x50, 0x28, 0x28, 0x50, 0x50
        .byte   0x2C, 0x28, 0x2D, 0x29, 0x2A, 0x2E, 0x1E, 0x29
        .org    0x1841
        jmp     int12                   # F841: INT 12h
        .org    0x184D
        jmp     int11                   # F84D: INT 11h
        .org    0x1859
        jmp     int15                   # F859: INT 15h
        .org    0x1A6E
font8x8_lo:                             # FA6E: 8x8 font, characters 00h-7Fh
        .incbin "font8x8.bin", 0, 1024
        .org    0x1E6E
        jmp     int1a                   # FE6E: INT 1Ah
        .org    0x1EA5
        jmp     int08                   # FEA5: INT 08h
        .org    0x1F53
        iret                            # FF53: dummy interrupt handler
        jmp     int05                   # FF54: INT 05h
        .org    0x1FF0
        ljmp    0xF000, 0xE05B          # FFF0: reset vector
        .ascii  "11/19/26"              # FFF5: BIOS date
        .byte   0
        .byte   0xFC                    # FFFE: model byte (AT)
        .byte   0                       # FFFF: checksum

        .text

# ---------------------------------------------------------------- vectors set at POST
        .section .rodata
        .p2align 1
vector_table:                           # { vector, offset } (segment F000h); FFFFh ends it
        .word   0x02, dummy_iret
        .word   0x05, int05
        .word   0x08, int08
        .word   0x09, int09
        .word   0x0A, dummy_irq_master
        .word   0x0B, dummy_irq_master
        .word   0x0C, dummy_irq_master
        .word   0x0D, dummy_irq_master
        .word   0x0E, dummy_irq_master
        .word   0x0F, dummy_irq_master
        .word   0x11, int11
        .word   0x12, int12
        .word   0x13, int13
        .word   0x14, int14
        .word   0x15, int15
        .word   0x16, int16
        .word   0x17, int17
        .word   0x18, int18
        .word   0x19, int19
        .word   0x1A, int1a
        .word   0x1D, 0xF0A4
        .word   0x1E, 0xEFC7
        .word   0x40, int40
        .word   0x70, int70
        .word   0x71, int71
        .word   0x72, dummy_irq_slave
        .word   0x73, dummy_irq_slave
        .word   0x74, int74
        .word   0x75, int75
        .word   0x76, int76
        .word   0x77, dummy_irq_slave
        .word   0xFFFF
        .text
