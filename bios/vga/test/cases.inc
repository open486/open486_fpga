# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# vgadump case table: CASE name, AX, BX, CX, DX, extra, flags, draw
# AX = 0xFFFF: no call. Flags / draw kinds: see vgadump.S. Records are 16 bytes.

        .macro CASE name, ax=0xFFFF, bx=0, cx=0, dx=0, extra=0, flags=0, draw=0
        .pushsection .rodata.names
.Lcn\@: .asciz "\name"
        .popsection
        .word .Lcn\@, \ax, \bx, \cx, \dx, \extra
        .byte \flags, \draw
        .word 0
        .endm

        .set DC,  F_DUMP | F_CAP
        .set DCC, F_DUMP | F_CAP | F_CRC

        .p2align 1
cases:
        CASE "post",          flags=F_DUMP
        CASE "get-mode",      0x0F00, flags=F_DUMP
        CASE "dcc",           0x1A00, flags=F_DUMP
        CASE "ega-info",      0x1200, 0x0010, flags=F_DUMP
        # text modes
        CASE "mode03",        0x0003, flags=DCC, draw=D_TEXT
        CASE "mode03-font",   0x0003, flags=DC,  draw=D_TEXTF
        CASE "mode83-noclr",  0x0083, flags=F_DUMP | F_CRC
        CASE "mode01",        0x0001, flags=DCC, draw=D_TEXT
        CASE "mode01-font",   0x0001, flags=DC,  draw=D_TEXTF
        CASE "mode00",        0x0000, flags=F_DUMP
        CASE "mode02",        0x0002, flags=F_DUMP
        CASE "mode03-80x50",  0x0003
        CASE "mode03-80x50",  0x1112, flags=DCC, draw=D_TEXTF
        CASE "mode03-1114",   0x0003
        CASE "mode03-1114",   0x1114, flags=F_DUMP
        CASE "mode03-350",    0x1201, 0x0030
        CASE "mode03-350",    0x0003, flags=DC,  draw=D_TEXTF
        CASE "mode03-80x43",  0x1112, flags=DC,  draw=D_TEXTF
        CASE "mode01-200",    0x1200, 0x0030
        CASE "mode01-200",    0x0001, flags=DC,  draw=D_TEXTF
        CASE "lines200",      0x1200, 0x0030
        CASE "mode00-200",    0x0000, flags=F_DUMP
        CASE "mode02-200",    0x0002, flags=F_DUMP
        CASE "mode03-200",    0x0003, flags=F_DUMP
        CASE "lines350",      0x1201, 0x0030
        CASE "mode00-350",    0x0000, flags=F_DUMP
        CASE "mode01-350",    0x0001, flags=F_DUMP
        CASE "mode02-350",    0x0002, flags=F_DUMP
        CASE "mode07-350",    0x0007, flags=F_DUMP
        CASE "lines400",      0x1202, 0x0030
        CASE "mode03-page1",  0x0003
        CASE "mode03-page1",  0x0501, flags=DC,  draw=D_PAGE
        CASE "mode03-cursor", 0x0003
        CASE "mode03-cursor", 0x0100, 0, 0x0007, flags=F_DUMP
        CASE "mode03-blink",  0x1003, 0x0000, flags=F_DUMP
        CASE "mode07",        0x0007, flags=DCC, draw=D_TEXT
        # graphics modes
        CASE "mode04-raw",    0x0004, flags=F_DUMP
        CASE "mode04",        0x0004, flags=DCC, draw=D_GFX
        CASE "mode04-pal",    0x0B00, 0x0001
        CASE "mode04-pal",    0x0B00, 0x0100, flags=DC
        CASE "mode05",        0x0005, flags=F_DUMP
        CASE "mode06-raw",    0x0006, flags=F_DUMP
        CASE "mode06",        0x0006, flags=DCC, draw=D_GFX
        CASE "mode0d-raw",    0x000D, flags=F_DUMP
        CASE "mode0d",        0x000D, flags=DCC, draw=D_GFX
        CASE "mode0e-raw",    0x000E, flags=F_DUMP
        CASE "mode0e",        0x000E, flags=DCC, draw=D_GFX
        CASE "mode0f-raw",    0x000F, flags=F_DUMP
        CASE "mode0f",        0x000F, flags=DCC, draw=D_GFX
        CASE "mode10-raw",    0x0010, flags=F_DUMP
        CASE "mode10",        0x0010, flags=DCC, draw=D_GFX
        CASE "mode11-raw",    0x0011, flags=F_DUMP
        CASE "mode11",        0x0011, flags=DCC, draw=D_GFX
        CASE "mode12-raw",    0x0012, flags=F_DUMP
        CASE "mode12",        0x0012, flags=DCC, draw=D_GFX
        CASE "mode13-raw",    0x0013, flags=F_DUMP
        CASE "mode13",        0x0013, flags=DCC, draw=D_GFX
        CASE "mode13-1124",   0x1124, 0x0002, flags=F_DUMP
        # palette functions (mode 12h)
        CASE "pal-1000",      0x0012
        CASE "pal-1000",      0x1000, 0x3F01, flags=F_DUMP
        CASE "pal-1001",      0x1001, 0x0500, flags=F_DUMP
        CASE "pal-1002",      0x1002, 0, 0, 0, pal_regs, flags=F_DUMP | F_ESDX
        CASE "pal-1007",      0x1007, 0x0003, flags=F_DUMP
        CASE "pal-1008",      0x1008, flags=F_DUMP
        CASE "pal-1010",      0x1010, 0x0002, 0x2A15, 0x0F00, flags=F_DUMP
        CASE "pal-1012",      0x1012, 0x0010, 0x0006, 0, dac_blk, flags=F_DUMP | F_ESDX
        CASE "pal-1015",      0x1015, 0x0010, flags=F_DUMP
        CASE "pal-1017",      0x1017, 0x0010, 0x0006, 0, buf, flags=F_DUMP | F_ESDX
        CASE "pal-1018",      0x1018, 0x00F0, flags=F_DUMP
        CASE "pal-1019",      0x1019, flags=F_DUMP
        CASE "pal-1013",      0x1013, 0x0100, flags=F_DUMP
        CASE "pal-101a",      0x101A, flags=F_DUMP
        CASE "pal-101b",      0x101B, 0x0010, 0x0010, flags=F_DUMP
        # information
        CASE "state-1b",      0x0003
        CASE "state-1b",      0x1B00, 0x0000, flags=F_DUMP | F_ESDI
        CASE "font-1130-0",   0x1130, 0x0000, flags=F_DUMP | F_FPTR
        CASE "font-1130-1",   0x1130, 0x0100, flags=F_DUMP | F_FPTR
        CASE "font-1130-2",   0x1130, 0x0200, flags=F_DUMP | F_FPTR
        CASE "font-1130-3",   0x1130, 0x0300, flags=F_DUMP | F_FPTR
        CASE "font-1130-4",   0x1130, 0x0400, flags=F_DUMP | F_FPTR
        CASE "font-1130-6",   0x1130, 0x0600, flags=F_DUMP | F_FPTR
        CASE "save-1c-size",  0x1C00, 0, 0x0007, flags=F_DUMP
        CASE "save-1c-rt",    0x0012
        CASE "save-1c-rt",    0x1010, 0x0005, 0x1122, 0x3300
        CASE "save-1c-rt",    0x1000, 0x2A03, flags=F_DUMP, draw=D_SAVE
        CASE "dcc-set",       0x1A01, 0x0008
        CASE "dcc-set",       0x1A00, flags=F_DUMP
        CASE "grey-on",       0x1200, 0x0033
        CASE "grey-on",       0x0013, flags=F_DUMP
        CASE "grey-off",      0x1201, 0x0033
        CASE "nopal-on",      0x1201, 0x0031
        CASE "nopal-on",      0x0003, flags=F_DUMP
        CASE "nopal-off",     0x1200, 0x0031
        CASE "screen-off",    0x1201, 0x0036, flags=F_DUMP
        CASE "screen-on",     0x1200, 0x0036, flags=F_DUMP
        CASE "font-1103",     0x1103, 0x0005, flags=F_DUMP
        CASE "font-1103-0",   0x1103, 0x0000
        CASE "font-1100",     0x1100, 0x1000, 0x0010, 0x0041, font16+0x300, flags=F_DUMP | F_ESBP | F_CRC
        CASE "font-1111",     0x1111, 0x0000, flags=F_DUMP
        CASE "font-1114",     0x1114, 0x0000, flags=F_DUMP
        CASE "font-1122",     0x0012
        CASE "font-1122",     0x1122, 0x0002, flags=F_DUMP
        CASE "font-1123",     0x1123, 0x0001, flags=F_DUMP
        CASE "wstr-attr",     0x0003
        CASE "wstr-attr",     0x1303, 0x0000, 6, 0x0305, str_attr, flags=F_DUMP | F_ESBP | F_CRC
        CASE "wstr-nomove",   0x1300, 0x001E, 6, 0x0A0A, txt_str, flags=F_DUMP | F_ESBP
        CASE "rdchar-04",   0x0004, flags=0, draw=D_GFX
        CASE "rdchar-04",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-04",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-06",   0x0006, flags=0, draw=D_GFX
        CASE "rdchar-06",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-06",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-0D",   0x000D, flags=0, draw=D_GFX
        CASE "rdchar-0D",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-0D",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-0E",   0x000E, flags=0, draw=D_GFX
        CASE "rdchar-0E",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-0E",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-0F",   0x000F, flags=0, draw=D_GFX
        CASE "rdchar-0F",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-0F",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-10",   0x0010, flags=0, draw=D_GFX
        CASE "rdchar-10",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-10",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-12",   0x0012, flags=0, draw=D_GFX
        CASE "rdchar-12",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-12",   0x0800, 0x0000, flags=F_DUMP
        CASE "rdchar-13",   0x0013, flags=0, draw=D_GFX
        CASE "rdchar-13",   0x0200, 0x0000, 0, 0x0301
        CASE "rdchar-13",   0x0800, 0x0000, flags=F_DUMP
        CASE "final-mode03",  0x0003, flags=F_DUMP | F_LAST
