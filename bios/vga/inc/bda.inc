# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# BIOS data area (segment 40h) fields, ports and constants of the VGA BIOS.

        # BDA offsets (DS = 0040h inside the BIOS)
        .set B_EQUIP,     0x10          # equipment word: bits 4-5 initial video mode
        .set B_MODE,      0x49          # current mode
        .set B_COLS,      0x4A          # columns (word)
        .set B_PAGELEN,   0x4C          # page length in bytes (word)
        .set B_PAGESTART, 0x4E          # start of the active page (word)
        .set B_CURPOS,    0x50          # cursor positions, 8 pages x { column, row }
        .set B_CURTYPE,   0x60          # cursor shape: low = end line, high = start line
        .set B_PAGE,      0x62          # active page
        .set B_CRTC,      0x63          # CRTC index port (3D4h / 3B4h)
        .set B_MODESET,   0x65          # CGA mode-control register value (3D8h)
        .set B_CGAPAL,    0x66          # CGA palette register value (3D9h)
        .set B_ROWS,      0x84          # rows - 1
        .set B_POINTS,    0x85          # character height (word)
        .set B_INFO,      0x87          # bit 7: memory not cleared at the last mode set, bit 0: cursor emulation off
        .set B_SWITCHES,  0x88          # feature / switch settings
        .set B_FLAGS,     0x89          # VGA flags: bit 7/4 scan lines, bit 3 no default palette, bit 1 grey sum, bit 0 VGA active
        .set B_DCC,       0x8A          # display combination code index
        .set B_SAVEPTR,   0xA8          # far pointer to the save-pointer table
        .set B_VBEFLAG,   0xB9          # VBE: bit 0 = the mode below was set by 4F02h (as the LGPL vgabios and SeaVGABIOS)
        .set B_VBEMODE,   0xBA          # VBE: that mode (word: BX of 4F02h, bits 0-8 + 14 LFB + 15 no clear)

        # ports
        .set P_ATTR,      0x3C0
        .set P_ATTR_R,    0x3C1
        .set P_MISC_W,    0x3C2
        .set P_SEQ,       0x3C4
        .set P_PELMASK,   0x3C6
        .set P_DAC_RI,    0x3C7
        .set P_DAC_WI,    0x3C8
        .set P_DAC,       0x3C9
        .set P_MISC_R,    0x3CC
        .set P_GC,        0x3CE
        .set P_ASVGA_I,   0x1CE
        .set P_ASVGA_D,   0x1CF

        # INT 10h frame (after push es, push ds, pusha; BP = SP)
        .set F_DI, 0
        .set F_SI, 2
        .set F_BP, 4
        .set F_BX, 8
        .set F_BL, 8
        .set F_BH, 9
        .set F_DX, 10
        .set F_DL, 10
        .set F_DH, 11
        .set F_CX, 12
        .set F_CL, 12
        .set F_CH, 13
        .set F_AX, 14
        .set F_AL, 14
        .set F_AH, 15
        .set F_DS, 16
        .set F_ES, 18

        # memory models (modeinfo byte 1)
        .set MM_TEXT,  0                # colour text, B8000h
        .set MM_MTEXT, 1                # monochrome text, B0000h
        .set MM_CGA4,  2                # CGA 4-colour, B8000h interleaved
        .set MM_CGA2,  3                # CGA 2-colour, B8000h interleaved
        .set MM_PLANAR, 4               # 16-colour planar, A0000h
        .set MM_MONOG, 5                # monochrome graphics (0Fh): planes 0 and 2
        .set MM_LINEAR, 6               # 256-colour chain-4 (13h)
