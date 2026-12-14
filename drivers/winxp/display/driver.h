// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ARTYDISP.DLL: shared definitions of the display driver (spec: drivers/winxp/SPEC.md, section 2.3).
#ifndef DRIVER_H
#define DRIVER_H

#include <stddef.h>
#include <stdarg.h>
#include <windef.h>
#include <wingdi.h>
#include <winddi.h>
#include <devioctl.h>
#include <ntddvdeo.h>
#include "arty.h"

#define ALLOC_TAG   0x79747241      // "Arty" in pool dumps

typedef struct _PDEV {
    HANDLE      hDriver;            // the miniport
    HDEV        hdev;               // GDI's handle (DrvCompletePDEV)
    HSURF       hsurf;              // the primary surface
    HPALETTE    hpal;
    ULONG       mode;               // the miniport's mode index
    ULONG       cx, cy, bpp, stride;
    PBYTE       fb;                 // mapped framebuffer (DrvEnableSurface)
    ULONG       fb_len;
    PALETTEENTRY *pal;              // 8 bpp: the current palette (256 entries)
    ARTY_INFO   info;               // from the miniport
    // phase 2: the blitter and the cursor (accel.c)
    volatile BYTE *regs;            // the register page E0FFF000h (mapped by the miniport), or the BLT_SOFT model
    ULONG       accel;              // ACCEL_* in use now; 0 after the blitter was turned off
    ULONG       bltcmd_bpp;         // CMD bit 2 for this mode
    ARTY_STATS  st;                 // counters and the cursor register shadow (ARTY_ESC_STATS)
    ULONG       cur_on;             // the hardware cursor is ours (shape accepted)
    LONG        hotx, hoty;         // its hot spot
#ifdef BLT_SOFT
    ULONG       soft_reg[8];        // the model's blitter registers (000h-01Ch)
    ULONG       soft_last_off;      // the model's store-to-load forwarding: the last register written ...
    ULONG       soft_last_val;      // ... and its value (a read at that offset returns it, as core 3 may)
    BYTE        soft_bits[2048];    // the model's mono bit buffer
#endif
    PBYTE       mono;               // phase 3: the string's glyphs merged into one 1 bpp bitmap
    ULONG       mono_len;
} PDEV;

// log on port E9h (QEMU -debugcon); left out with -DNOLOG
#ifdef NOLOG
#define LOG(s)          do { } while (0)
#define LOGHEX(v)       do { } while (0)
#else
void LOG(const char *s);
void LOGHEX(ULONG v);
#endif

// our own small C library (no CRT in kernel mode)
void *memset(void *d, int c, size_t n);
void *memcpy(void *d, const void *s, size_t n);

// enable.c
BOOL  set_palette(PDEV *p, ULONG start, ULONG count);

// accel.c
void  accel_enable(PDEV *p);        // DrvEnableSurface: map the register page, check the blitter
void  accel_disable(PDEV *p);       // DrvDisableSurface
void  accel_assert(PDEV *p, BOOL enable);  // DrvAssertMode: cursor off / its registers back
FLONG accel_hooks(PDEV *p);         // the HOOK_* flags for EngAssociateSurface

#endif
