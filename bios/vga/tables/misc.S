# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Mode information, DAC table list, save-pointer / DCC / functionality tables.

# per mode 00h-13h, 8 bytes:
#   +0 parameter-table index (FFh: no such mode)   +1 memory model (MM_xx)
#   +2 video segment, high byte                    +3 DAC table (index into dac_tables)
#   +4 40:65h value  +5 40:66h value               +6 graphics font height (INT 43h)
#   +7 IBM colour code for 1Bh (0: mono, 1: 16 / 2-colour, 2: 4-colour, 3: 256)
        .p2align 1
modeinfo:
        .byte   0x17, MM_TEXT,   0xB8, 0, 0, 0, 16, 1      # 00h 40x25 text
        .byte   0x17, MM_TEXT,   0xB8, 0, 0, 0, 16, 1      # 01h 40x25 text
        .byte   0x18, MM_TEXT,   0xB8, 0, 0, 0, 16, 1      # 02h 80x25 text
        .byte   0x18, MM_TEXT,   0xB8, 0, 0, 0, 16, 1      # 03h 80x25 text
        .byte   0x04, MM_CGA4,   0xB8, 1, 0, 0,  8, 2      # 04h 320x200x4
        .byte   0x05, MM_CGA4,   0xB8, 1, 0, 0,  8, 2      # 05h 320x200x4 (grey)
        .byte   0x06, MM_CGA2,   0xB8, 1, 0, 0,  8, 1      # 06h 640x200x2
        .byte   0x19, MM_MTEXT,  0xB0, 2, 0, 0, 16, 0      # 07h 80x25 mono text
        .byte   0xFF, 0, 0, 0, 0, 0, 0, 0                  # 08h
        .byte   0xFF, 0, 0, 0, 0, 0, 0, 0                  # 09h
        .byte   0xFF, 0, 0, 0, 0, 0, 0, 0                  # 0Ah
        .byte   0xFF, 0, 0, 0, 0, 0, 0, 0                  # 0Bh
        .byte   0xFF, 0, 0, 0, 0, 0, 0, 0                  # 0Ch
        .byte   0x0D, MM_PLANAR, 0xA0, 1, 0, 0,  8, 1      # 0Dh 320x200x16
        .byte   0x0E, MM_PLANAR, 0xA0, 1, 0, 0,  8, 1      # 0Eh 640x200x16
        .byte   0x11, MM_MONOG,  0xA0, 2, 0, 0, 14, 0      # 0Fh 640x350 mono
        .byte   0x12, MM_PLANAR, 0xA0, 0, 0, 0, 14, 1      # 10h 640x350x16
        .byte   0x1A, MM_PLANAR, 0xA0, 0, 0, 0, 16, 1      # 11h 640x480x2
        .byte   0x1B, MM_PLANAR, 0xA0, 0, 0, 0, 16, 1      # 12h 640x480x16
        .byte   0x1C, MM_LINEAR, 0xA0, 3, 0, 0,  8, 3      # 13h 320x200x256

# DAC tables: { address, entries }
dac_tables:
        .word   dac_ega, 64
        .word   dac_cga, 64
        .word   dac_mono, 64
        .word   dac_vga, 248

# character generator block offsets in plane 2
font_blocks:
        .word   0x0000, 0x4000, 0x8000, 0xC000, 0x2000, 0x6000, 0xA000, 0xE000

# 40:A8h -> save-pointer table
        .p2align 1
save_ptr:
        .word   param_table, 0xC000     # video parameter table
        .word   0, 0                    # dynamic save area: none
        .word   0, 0                    # alphanumeric font override: none
        .word   0, 0                    # graphics font override: none
        .word   save_ptr2, 0xC000       # secondary save-pointer table
        .word   0, 0, 0, 0
save_ptr2:
        .word   save_ptr2_end - save_ptr2
        .word   dcc_table, 0xC000       # display combination code table
        .word   0, 0                    # secondary alphanumeric font: none
        .word   0, 0                    # user palette profile: none
        .word   0, 0, 0, 0, 0, 0
save_ptr2_end:

# display combination codes; 40:8Ah = 08h selects "VGA, colour analog display"
dcc_table:
        .byte   0x10, 0x01, 0x08, 0x00
        .byte   0x00, 0x00, 0x00, 0x01, 0x00, 0x02, 0x02, 0x01
        .byte   0x00, 0x04, 0x04, 0x01, 0x00, 0x05, 0x02, 0x05
        .byte   0x08, 0x00, 0x00, 0x07, 0x02, 0x07, 0x06, 0x07
        .byte   0x00, 0x06, 0x01, 0x06, 0x05, 0x06, 0x00, 0x08

# 1Bh: static functionality table
static_func:
        .byte   0xFF, 0xE0, 0x0F        # modes 00h-07h, 0Dh-0Fh, 10h-13h
        .byte   0, 0, 0, 0
        .byte   0x04                    # scan lines in text modes: 400
        .byte   0x08                    # character blocks
        .byte   0x02                    # active blocks
        .byte   0xFF                    # misc functions (palette, fonts, grey sum, cursor emulation, ...)
        .byte   0x0E                    # save/restore state, blink toggle, DCC
        .byte   0, 0
        .byte   0x00                    # save pointer function flags
        .byte   0

# 9-dot alternate glyph tables: none (an empty list)
alt_none:
        .byte   0
