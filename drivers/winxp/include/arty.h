// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Arty 7 SVGA w HW Acceleration: definitions shared by the Windows 2000 / XP miniport (ARTYSVGA.SYS), the display
// driver (ARTYDISP.DLL) and the tools. Hardware: hw/rtl/port/asvga.v, blt2d.v, svga_scanout.v; spec:
// drivers/winxp/SPEC.md.
#ifndef ARTY_H
#define ARTY_H

// ---- ASVGA mode registers (Bochs DISPI compatible): word index to 1CEh, word data at 1CFh
#define ASVGA_INDEX         0x01CE
#define ASVGA_DATA          0x01CF
#define ASVGA_ID            0
#define ASVGA_XRES          1
#define ASVGA_YRES          2
#define ASVGA_BPP           3
#define ASVGA_ENABLE        4
#define ASVGA_BANK          5
#define ASVGA_VIRT_WIDTH    6
#define ASVGA_VIRT_HEIGHT   7
#define ASVGA_X_OFFSET      8
#define ASVGA_Y_OFFSET      9
#define ASVGA_VMEM_64K      10
#define ASVGA_FEATURES      0x28        // 0007h on our hardware, 0 in QEMU (unused indices read 0)

#define ASVGA_ID_MIN        0xB0C0
#define ASVGA_ID_MAX        0xB0C5

#define ASVGA_EN_ON         0x0001
#define ASVGA_EN_GETCAPS    0x0002
#define ASVGA_EN_DAC8       0x0020
#define ASVGA_EN_LFB        0x0040
#define ASVGA_EN_NOCLEAR    0x0080

// ---- memory
#define ARTY_FB_PHYS        0xE0000000UL  // linear framebuffer (the board and QEMU's isa-vga)
#define ARTY_REGS_PHYS      0xE0FFF000UL  // blitter / cursor register page (board only)
#define ARTY_REGS_LEN       0x1000

// ---- blitter registers: byte offsets in the register page (blt2d.v)
#define BR_CMD              0x000       // write: CMD; never read here (store-to-load forwarding, spec 1.4)
#define BR_DST              0x004
#define BR_SRC              0x008
#define BR_PITCH            0x00C
#define BR_SIZE             0x010
#define BR_COLOR            0x014
#define BR_BG               0x018
#define BR_STATUS_ALIAS     0x7E0       // read: ID / STATUS (an alias of register 0 that is never written)
#define BR_CUR_EN           0x040
#define BR_CUR_POS          0x044
#define BR_CUR_COL          0x050       // 4 x 24-bit RGB
#define BR_CUR_IMG          0x100       // 32 AND rows, 32 code bit-0 rows, 32 code bit-1 rows
#define BR_BITBUF           0x800       // 2 KB mono bit buffer (write only)

#define BLT_ID              0x2D42

// ---- the modes the scanout shows (svga_scanout.v): 640x480, 800x600, 1024x768 at 8 / 16 bpp, 60 Hz
#define ARTY_NUM_MODES      6

// ---- AccelMask (registry, the miniport's device key): which acceleration paths may be used
#define ACCEL_FILL          0x01
#define ACCEL_COPY          0x02
#define ACCEL_CURSOR        0x04
#define ACCEL_TEXT          0x08
#define ACCEL_ALL           0x0F

// ---- private IOCTL: hardware information for the display driver
// CTL_CODE(FILE_DEVICE_VIDEO, 0x800, METHOD_BUFFERED, FILE_ANY_ACCESS); function codes >= 0x800 are for vendors
#define IOCTL_ARTY_GET_INFO ((0x00000023UL << 16) | (0x800UL << 2))
typedef struct _ARTY_INFO {
    unsigned long Version;          // 1
    unsigned long Features;         // ASVGA index 28h (0 = not our hardware: QEMU)
    unsigned long BlitterId;        // the ID / STATUS read at the alias (0 if no register page)
    unsigned long AccelMask;        // from the registry, already cut to what the hardware has
    unsigned long VideoMemory;      // bytes
} ARTY_INFO;

// ---- private escape (ExtEscape -> DrvEscape): what the acceleration did, for GDITEST and the board checks
#define ARTY_ESC_STATS      0x41525401UL    // out: ARTY_STATS
#define ARTY_ESC_RESET      0x41525402UL    // zero the counters
typedef struct _ARTY_STATS {
    unsigned long Version;          // 3
    unsigned long AccelMask;        // in use now (0 after the blitter was turned off)
    unsigned long BlitterId;        // last ID / STATUS read
    unsigned long Dead;             // 1: the blitter was turned off (bad ID or poll limit)
    unsigned long Soft;             // 1: BLT_SOFT build (the CPU model of the blitter)
    unsigned long Fills, FillRects, Copies, CopyRects;     // accelerated calls / blitter commands
    unsigned long PuntBitBlt, PuntCopyBits;                // calls drawn by GDI (Eng*)
    unsigned long PtrHw, PtrDeclined, PtrMoves;
    unsigned long Texts, TextRects, PuntTextOut;           // phase 3: strings expanded / commands / punts
    // the cursor as programmed (register shadow): enable, position { y, x }, colours, image
    unsigned long CurEnable, CurPos, CurCol[4], CurImg[96];
} ARTY_STATS;

#endif
