// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ARTYDISP.DLL: Windows 2000 / XP display driver for the Arty 7 SVGA w HW Acceleration (ASVGA) hardware.
// Spec: drivers/winxp/SPEC.md, sections 2.3 and 2.4.
//
// Phase 1: no acceleration. The primary surface is an engine-managed bitmap over the linear framebuffer
// (EngCreateBitmap with the mapped framebuffer as its bits), so GDI draws everything itself. This file: driver
// entry, PDEV, surface, modes, palette, mode switches (DrvAssertMode).
#include "driver.h"

// fault injection for the fails-before checks (spec 4.4); never set in a release build
#ifndef BUG_PAL_SWAP
#define BUG_PAL_SWAP 0              // 8 bpp: red and blue swapped on the way to the DAC
#endif
#ifndef BUG_MASKS
#define BUG_MASKS 0                 // 16 bpp: GDI told 5:5:5 instead of 5:6:5
#endif

// ---------------------------------------------------------------- log and the small C library
#ifndef NOLOG
static void outb_e9(UCHAR c)
{
    __asm__ __volatile__("outb %0, $0xE9" : : "a"(c));
}
void LOG(const char *s)
{
    while (*s) outb_e9((UCHAR)*s++);
}
void LOGHEX(ULONG v)
{
    int i;
    for (i = 28; i >= 0; i -= 4) outb_e9((UCHAR)"0123456789ABCDEF"[(v >> i) & 15]);
    outb_e9(' ');
}
#endif

void *memset(void *d, int c, size_t n)
{
    UCHAR *p = d;
    while (n--) *p++ = (UCHAR)c;
    return d;
}

void *memcpy(void *d, const void *s, size_t n)
{
    UCHAR *p = d;
    const UCHAR *q = s;
    while (n--) *p++ = *q++;
    return d;
}

// ---------------------------------------------------------------- the default palette (8 bpp)
// The 20 Windows static colours at 0-9 and 246-255, a 6 x 6 x 6 colour cube and a grey ramp between.
static const PALETTEENTRY static_lo[10] = {
    { 0x00, 0x00, 0x00, 0 }, { 0x80, 0x00, 0x00, 0 }, { 0x00, 0x80, 0x00, 0 }, { 0x80, 0x80, 0x00, 0 },
    { 0x00, 0x00, 0x80, 0 }, { 0x80, 0x00, 0x80, 0 }, { 0x00, 0x80, 0x80, 0 }, { 0xC0, 0xC0, 0xC0, 0 },
    { 0xC0, 0xDC, 0xC0, 0 }, { 0xA6, 0xCA, 0xF0, 0 },
};
static const PALETTEENTRY static_hi[10] = {
    { 0xFF, 0xFB, 0xF0, 0 }, { 0xA0, 0xA0, 0xA4, 0 }, { 0x80, 0x80, 0x80, 0 }, { 0xFF, 0x00, 0x00, 0 },
    { 0x00, 0xFF, 0x00, 0 }, { 0xFF, 0xFF, 0x00, 0 }, { 0x00, 0x00, 0xFF, 0 }, { 0xFF, 0x00, 0xFF, 0 },
    { 0x00, 0xFF, 0xFF, 0 }, { 0xFF, 0xFF, 0xFF, 0 },
};

static void default_palette(PALETTEENTRY *pe)
{
    ULONG i, r, g, b;
    for (i = 0; i < 10; i++) { pe[i] = static_lo[i]; pe[246 + i] = static_hi[i]; }
    i = 10;
    for (r = 0; r < 6; r++)
        for (g = 0; g < 6; g++)
            for (b = 0; b < 6; b++) {
                pe[i].peRed = (BYTE)(r * 51); pe[i].peGreen = (BYTE)(g * 51); pe[i].peBlue = (BYTE)(b * 51);
                pe[i].peFlags = 0;
                i++;
            }
    for (; i < 246; i++) {                      // 20 greys
        BYTE v = (BYTE)(8 + (i - 226) * 12);
        pe[i].peRed = pe[i].peGreen = pe[i].peBlue = v;
        pe[i].peFlags = 0;
    }
}

// the palette entries [start, start + count) of p->pal to the hardware
BOOL set_palette(PDEV *p, ULONG start, ULONG count)
{
    ULONG n = sizeof(VIDEO_CLUT) + 256 * sizeof(ULONG), ret, i;
    VIDEO_CLUT *c;
    if (p->bpp != 8 || !p->pal) return TRUE;
    c = EngAllocMem(0, n, ALLOC_TAG);
    if (!c) return FALSE;
    c->NumEntries = (USHORT)count;
    c->FirstEntry = (USHORT)start;
    for (i = 0; i < count; i++) {
        c->LookupTable[i].RgbArray.Red = BUG_PAL_SWAP ? p->pal[start + i].peBlue : p->pal[start + i].peRed;
        c->LookupTable[i].RgbArray.Green = p->pal[start + i].peGreen;
        c->LookupTable[i].RgbArray.Blue = BUG_PAL_SWAP ? p->pal[start + i].peRed : p->pal[start + i].peBlue;
        c->LookupTable[i].RgbArray.Unused = 0;
    }
    i = EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_SET_COLOR_REGISTERS, c,
                           sizeof(VIDEO_CLUT) + count * sizeof(ULONG), NULL, 0, &ret);
    EngFreeMem(c);
    return i == 0;
}

// ---------------------------------------------------------------- modes
// The miniport's mode list. Returns the count; *ppModes is EngAllocMem'd (the caller frees it).
static ULONG get_modes(HANDLE hDriver, VIDEO_MODE_INFORMATION **ppModes, ULONG *pcbEach)
{
    VIDEO_NUM_MODES nm;
    ULONG ret;
    *ppModes = NULL;
    if (EngDeviceIoControl(hDriver, IOCTL_VIDEO_QUERY_NUM_AVAIL_MODES, NULL, 0, &nm, sizeof(nm), &ret) ||
        nm.NumModes == 0 || nm.ModeInformationLength < sizeof(VIDEO_MODE_INFORMATION))
        return 0;
    *ppModes = EngAllocMem(FL_ZERO_MEMORY, nm.NumModes * nm.ModeInformationLength, ALLOC_TAG);
    if (!*ppModes) return 0;
    if (EngDeviceIoControl(hDriver, IOCTL_VIDEO_QUERY_AVAIL_MODES, NULL, 0, *ppModes,
                           nm.NumModes * nm.ModeInformationLength, &ret)) {
        EngFreeMem(*ppModes);
        *ppModes = NULL;
        return 0;
    }
    *pcbEach = nm.ModeInformationLength;
    return nm.NumModes;
}

#define MODE_AT(m, i, cb) ((VIDEO_MODE_INFORMATION *)((PBYTE)(m) + (i) * (cb)))

// pick the mode the DEVMODE asks for; an empty DEVMODE gets the default 1024 x 768 x 16 (decision 2)
static BOOL pick_mode(PDEV *p, DEVMODEW *dm)
{
    VIDEO_MODE_INFORMATION *m, *hit = NULL;
    ULONG n, cb, i, w, h, b, f;
    n = get_modes(p->hDriver, &m, &cb);
    if (!n) { LOG("artydisp: no modes\n"); return FALSE; }
    w = dm ? dm->dmPelsWidth : 0; h = dm ? dm->dmPelsHeight : 0;
    b = dm ? dm->dmBitsPerPel : 0; f = dm ? dm->dmDisplayFrequency : 0;
    if (w == 0 && h == 0 && b == 0) { w = 1024; h = 768; b = 16; }
    for (i = 0; i < n && !hit; i++) {
        VIDEO_MODE_INFORMATION *v = MODE_AT(m, i, cb);
        if (v->VisScreenWidth == w && v->VisScreenHeight == h && v->BitsPerPlane * v->NumberOfPlanes == b &&
            (f <= 1 || f == v->Frequency))
            hit = v;
    }
    if (hit) {
        p->mode = hit->ModeIndex;
        p->cx = hit->VisScreenWidth;
        p->cy = hit->VisScreenHeight;
        p->bpp = hit->BitsPerPlane;
        p->stride = hit->ScreenStride;
    }
    EngFreeMem(m);
    if (!hit) { LOG("artydisp: mode not offered "); LOGHEX(w); LOGHEX(h); LOGHEX(b); LOG("\n"); }
    return hit != NULL;
}

static BOOL set_mode(PDEV *p)
{
    VIDEO_MODE vm;
    ULONG ret;
    vm.RequestedMode = p->mode;
    return EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_SET_CURRENT_MODE, &vm, sizeof(vm), NULL, 0, &ret) == 0;
}

// ---------------------------------------------------------------- GDIINFO / DEVINFO
static void fill_gdiinfo(PDEV *p, GDIINFO *gi)
{
    memset(gi, 0, sizeof(*gi));
    gi->ulVersion = GDI_DRIVER_VERSION;
    gi->ulTechnology = DT_RASDISPLAY;
    gi->ulHorzSize = 320;                       // mm (a 15-16" monitor); GDI derives nothing important from it
    gi->ulVertSize = 240;
    gi->ulHorzRes = p->cx;
    gi->ulVertRes = p->cy;
    gi->ulPanningHorzRes = p->cx;
    gi->ulPanningVertRes = p->cy;
    gi->cBitsPixel = p->bpp;
    gi->cPlanes = 1;
    gi->ulVRefresh = 60;
    gi->ulBltAlignment = 1;                     // windows may sit at any pixel
    gi->ulLogPixelsX = 96;
    gi->ulLogPixelsY = 96;
    gi->flTextCaps = TC_RA_ABLE;
    gi->flRaster = 0;
    if (p->bpp == 8) {
        gi->ulNumColors = 20;
        gi->ulNumPalReg = 256;
        gi->ulDACRed = gi->ulDACGreen = gi->ulDACBlue = 8;
        gi->ulHTOutputFormat = HT_FORMAT_8BPP;
    } else {
        gi->ulNumColors = (ULONG)-1;
        gi->ulNumPalReg = 0;
        gi->ulDACRed = 5; gi->ulDACGreen = 6; gi->ulDACBlue = 5;
        gi->ulHTOutputFormat = HT_FORMAT_16BPP;
    }
    gi->ulAspectX = 0x24;
    gi->ulAspectY = 0x24;
    gi->ulAspectXY = 0x33;
    gi->xStyleStep = 1;
    gi->yStyleStep = 1;
    gi->denStyleStep = 3;
    // colour information: the usual sRGB-like phosphors (CIE xy x 10000), gamma 2.0
    gi->ciDevice.Red.x = 6700;     gi->ciDevice.Red.y = 3300;     gi->ciDevice.Red.Y = 0;
    gi->ciDevice.Green.x = 2100;   gi->ciDevice.Green.y = 7100;   gi->ciDevice.Green.Y = 0;
    gi->ciDevice.Blue.x = 1400;    gi->ciDevice.Blue.y = 800;     gi->ciDevice.Blue.Y = 0;
    gi->ciDevice.AlignmentWhite.x = 3127; gi->ciDevice.AlignmentWhite.y = 3290; gi->ciDevice.AlignmentWhite.Y = 0;
    gi->ciDevice.RedGamma = 20000;
    gi->ciDevice.GreenGamma = 20000;
    gi->ciDevice.BlueGamma = 20000;
    gi->ulDevicePelsDPI = 0;
    gi->ulPrimaryOrder = PRIMARY_ORDER_CBA;
    gi->ulHTPatternSize = HT_PATSIZE_4x4_M;
    gi->flHTFlags = HT_FLAG_ADDITIVE_PRIMS;
}

static void fill_devinfo(PDEV *p, DEVINFO *di)
{
    static const LOGFONTW sys = { 16, 7, 0, 0, 700, 0, 0, 0, ANSI_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                                  DEFAULT_QUALITY, VARIABLE_PITCH | FF_DONTCARE, L"System" };
    static const LOGFONTW var = { 12, 9, 0, 0, 400, 0, 0, 0, ANSI_CHARSET, OUT_DEFAULT_PRECIS, CLIP_STROKE_PRECIS,
                                  PROOF_QUALITY, VARIABLE_PITCH | FF_DONTCARE, L"MS Sans Serif" };
    static const LOGFONTW fix = { 12, 9, 0, 0, 400, 0, 0, 0, ANSI_CHARSET, OUT_DEFAULT_PRECIS, CLIP_STROKE_PRECIS,
                                  PROOF_QUALITY, FIXED_PITCH | FF_DONTCARE, L"Courier" };
    memset(di, 0, sizeof(*di));
    di->flGraphicsCaps = GCAPS_MONO_DITHER | GCAPS_COLOR_DITHER;
    // the hardware cursor: a move is two register writes, safe at any time
    if ((p->info.BlitterId >> 16) == BLT_ID && (p->info.AccelMask & ACCEL_CURSOR))
        di->flGraphicsCaps |= GCAPS_ASYNCMOVE;
    // text: the driver draws the opaque rectangle of DrvTextOut itself (a fill, then the glyphs)
    if ((p->info.BlitterId >> 16) == BLT_ID && (p->info.AccelMask & ACCEL_TEXT))
        di->flGraphicsCaps |= GCAPS_OPAQUERECT;
    di->lfDefaultFont = sys;
    di->lfAnsiVarFont = var;
    di->lfAnsiFixFont = fix;
    di->cFonts = 0;
    if (p->bpp == 8) {
        di->flGraphicsCaps |= GCAPS_PALMANAGED;
        di->iDitherFormat = BMF_8BPP;
        di->cxDither = di->cyDither = 8;
    } else {
        di->iDitherFormat = BMF_16BPP;
    }
    di->hpalDefault = p->hpal;
}

// ---------------------------------------------------------------- DDI entry points
DHPDEV APIENTRY DrvEnablePDEV(DEVMODEW *dm, LPWSTR logaddr, ULONG cPat, HSURF *phsurfPatterns, ULONG cjCaps,
                                     ULONG *pdevcaps, ULONG cjDevInfo, DEVINFO *pdi, HDEV hdev, LPWSTR devname,
                                     HANDLE hDriver)
{
    PDEV *p;
    GDIINFO gi;
    DEVINFO di;
    ULONG ret;
    (void)logaddr; (void)cPat; (void)phsurfPatterns; (void)hdev; (void)devname;

    p = EngAllocMem(FL_ZERO_MEMORY, sizeof(PDEV), ALLOC_TAG);
    if (!p) return NULL;
    p->hDriver = hDriver;
    if (EngDeviceIoControl(hDriver, IOCTL_ARTY_GET_INFO, NULL, 0, &p->info, sizeof(p->info), &ret))
        memset(&p->info, 0, sizeof(p->info));
    if (!pick_mode(p, dm)) goto fail;

    if (p->bpp == 8) {
        p->pal = EngAllocMem(0, 256 * sizeof(PALETTEENTRY), ALLOC_TAG);
        if (!p->pal) goto fail;
        default_palette(p->pal);
        p->hpal = EngCreatePalette(PAL_INDEXED, 256, (ULONG *)p->pal, 0, 0, 0);
    } else {
        p->hpal = BUG_MASKS ? EngCreatePalette(PAL_BITFIELDS, 0, NULL, 0x7C00, 0x03E0, 0x001F)
                            : EngCreatePalette(PAL_BITFIELDS, 0, NULL, 0xF800, 0x07E0, 0x001F);
    }
    if (!p->hpal) goto fail;

    fill_gdiinfo(p, &gi);
    memcpy(pdevcaps, &gi, cjCaps < sizeof(gi) ? cjCaps : sizeof(gi));
    fill_devinfo(p, &di);
    memcpy(pdi, &di, cjDevInfo < sizeof(di) ? cjDevInfo : sizeof(di));
    LOG("artydisp: EnablePDEV "); LOGHEX(p->cx); LOGHEX(p->cy); LOGHEX(p->bpp);
    LOG("features "); LOGHEX(p->info.Features); LOG("blt "); LOGHEX(p->info.BlitterId); LOG("\n");
    return (DHPDEV)p;
fail:
    if (p->hpal) EngDeletePalette(p->hpal);
    if (p->pal) EngFreeMem(p->pal);
    EngFreeMem(p);
    return NULL;
}

VOID APIENTRY DrvCompletePDEV(DHPDEV dhpdev, HDEV hdev)
{
    ((PDEV *)dhpdev)->hdev = hdev;
}

VOID APIENTRY DrvDisablePDEV(DHPDEV dhpdev)
{
    PDEV *p = (PDEV *)dhpdev;
    if (p->hpal) EngDeletePalette(p->hpal);
    if (p->pal) EngFreeMem(p->pal);
    EngFreeMem(p);
}

HSURF APIENTRY DrvEnableSurface(DHPDEV dhpdev)
{
    PDEV *p = (PDEV *)dhpdev;
    VIDEO_MEMORY vm;
    VIDEO_MEMORY_INFORMATION mi;
    SIZEL sz;
    HBITMAP hbm;
    ULONG ret;

    if (!set_mode(p)) { LOG("artydisp: set mode failed\n"); return NULL; }
    vm.RequestedVirtualAddress = NULL;
    if (EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_MAP_VIDEO_MEMORY, &vm, sizeof(vm), &mi, sizeof(mi), &ret)) {
        LOG("artydisp: map failed\n");
        return NULL;
    }
    p->fb = mi.FrameBufferBase;
    p->fb_len = mi.FrameBufferLength;
    set_palette(p, 0, 256);

    sz.cx = p->cx;
    sz.cy = p->cy;
    hbm = EngCreateBitmap(sz, p->stride, p->bpp == 8 ? BMF_8BPP : BMF_16BPP, BMF_TOPDOWN, p->fb);
    if (!hbm) goto unmap;
    accel_enable(p);
    if (!EngAssociateSurface((HSURF)hbm, p->hdev, accel_hooks(p))) {   // no blitter: no hooks, GDI draws all
        EngDeleteSurface((HSURF)hbm);
        goto unmap;
    }
    p->hsurf = (HSURF)hbm;
    LOG("artydisp: EnableSurface fb "); LOGHEX((ULONG)p->fb); LOGHEX(p->fb_len); LOG("\n");
    return p->hsurf;
unmap:
    vm.RequestedVirtualAddress = p->fb;
    EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_UNMAP_VIDEO_MEMORY, &vm, sizeof(vm), NULL, 0, &ret);
    p->fb = NULL;
    accel_disable(p);
    LOG("artydisp: surface failed\n");
    return NULL;
}

VOID APIENTRY DrvDisableSurface(DHPDEV dhpdev)
{
    PDEV *p = (PDEV *)dhpdev;
    VIDEO_MEMORY vm;
    ULONG ret;
    accel_disable(p);
    if (p->hsurf) EngDeleteSurface(p->hsurf);
    p->hsurf = NULL;
    if (p->fb) {
        vm.RequestedVirtualAddress = p->fb;
        EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_UNMAP_VIDEO_MEMORY, &vm, sizeof(vm), NULL, 0, &ret);
        p->fb = NULL;
    }
}

BOOL APIENTRY DrvAssertMode(DHPDEV dhpdev, BOOL enable)
{
    PDEV *p = (PDEV *)dhpdev;
    ULONG ret;
    LOG(enable ? "artydisp: AssertMode on\n" : "artydisp: AssertMode off\n");
    if (!enable) {
        accel_assert(p, FALSE);
        return EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_RESET_DEVICE, NULL, 0, NULL, 0, &ret) == 0;
    }
    if (!set_mode(p)) return FALSE;
    accel_assert(p, TRUE);
    return set_palette(p, 0, 256);
}

ULONG APIENTRY DrvGetModes(HANDLE hDriver, ULONG cjSize, DEVMODEW *pdm)
{
    VIDEO_MODE_INFORMATION *m;
    ULONG n, cb, i, out = 0;
    n = get_modes(hDriver, &m, &cb);
    if (!n) return 0;
    if (!pdm) { EngFreeMem(m); return n * sizeof(DEVMODEW); }
    for (i = 0; i < n && cjSize >= (out + 1) * sizeof(DEVMODEW); i++) {
        VIDEO_MODE_INFORMATION *v = MODE_AT(m, i, cb);
        DEVMODEW *d = &pdm[out++];
        static const WCHAR name[] = L"artydisp";
        memset(d, 0, sizeof(*d));
        memcpy(d->dmDeviceName, name, sizeof(name));
        d->dmSpecVersion = DM_SPECVERSION;
        d->dmDriverVersion = DM_SPECVERSION;
        d->dmSize = sizeof(DEVMODEW);
        d->dmBitsPerPel = v->BitsPerPlane * v->NumberOfPlanes;
        d->dmPelsWidth = v->VisScreenWidth;
        d->dmPelsHeight = v->VisScreenHeight;
        d->dmDisplayFrequency = v->Frequency;
        d->dmFields = DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY | DM_DISPLAYFLAGS;
    }
    EngFreeMem(m);
    return out * sizeof(DEVMODEW);
}

BOOL APIENTRY DrvSetPalette(DHPDEV dhpdev, PALOBJ *ppalo, FLONG fl, ULONG start, ULONG count)
{
    PDEV *p = (PDEV *)dhpdev;
    (void)fl;
    if (p->bpp != 8 || !p->pal || start >= 256 || count > 256 - start) return FALSE;
    if (PALOBJ_cGetColors(ppalo, start, count, (ULONG *)&p->pal[start]) != count) return FALSE;
    return set_palette(p, start, count);
}

VOID APIENTRY DrvDisableDriver(VOID)
{
}

static DRVFN drvfn[] = {
    { INDEX_DrvEnablePDEV,      (PFN)DrvEnablePDEV },
    { INDEX_DrvCompletePDEV,    (PFN)DrvCompletePDEV },
    { INDEX_DrvDisablePDEV,     (PFN)DrvDisablePDEV },
    { INDEX_DrvEnableSurface,   (PFN)DrvEnableSurface },
    { INDEX_DrvDisableSurface,  (PFN)DrvDisableSurface },
    { INDEX_DrvAssertMode,      (PFN)DrvAssertMode },
    { INDEX_DrvGetModes,        (PFN)DrvGetModes },
    { INDEX_DrvSetPalette,      (PFN)DrvSetPalette },
    { INDEX_DrvDisableDriver,   (PFN)DrvDisableDriver },
    { INDEX_DrvBitBlt,          (PFN)DrvBitBlt },           // phase 2 (accel.c)
    { INDEX_DrvCopyBits,        (PFN)DrvCopyBits },
    { INDEX_DrvSetPointerShape, (PFN)DrvSetPointerShape },
    { INDEX_DrvMovePointer,     (PFN)DrvMovePointer },
    { INDEX_DrvEscape,          (PFN)DrvEscape },
    { INDEX_DrvTextOut,         (PFN)DrvTextOut },          // phase 3 (accel.c)
};

BOOL APIENTRY DrvEnableDriver(ULONG iEngineVersion, ULONG cj, DRVENABLEDATA *ded)
{
    LOG("artydisp: EnableDriver "); LOGHEX(iEngineVersion); LOG("\n");
    if (cj < sizeof(DRVENABLEDATA)) return FALSE;
    ded->iDriverVersion = DDI_DRIVER_VERSION_NT5;
    ded->c = sizeof(drvfn) / sizeof(drvfn[0]);
    ded->pdrvfn = drvfn;
    return TRUE;
}
