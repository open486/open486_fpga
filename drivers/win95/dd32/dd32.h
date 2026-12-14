/* dd32.h: the DirectDraw driver interface as ARTYDD32.DLL uses it (docs/DIRECTDRAW.md section 5).
 *
 * Our own declarations: only the structures and fields we use. Their layout follows the DirectDraw HAL
 * interface of Windows 95 / DirectX 5-6 (32-bit, 4-byte packing); every offset we rely on is checked below.
 * Fields we never touch are padding (pad*).
 */
#ifndef DD32_H
#define DD32_H

typedef unsigned char  u8;
typedef unsigned short u16;
typedef unsigned int   u32;
typedef int            i32;

#define CHECK(t, f, o) _Static_assert(__builtin_offsetof(t, f) == (o), #t "." #f)
#define SIZE(t, n)     _Static_assert(sizeof(t) == (n), "sizeof " #t)

/* ---- return values */
#define NOTHANDLED  0u
#define HANDLED     1u
#define DD_OK                         0u
#define DDERR_WASSTILLDRAWING         0x8876021Cu
#define DDERR_VERTICALBLANKINPROGRESS 0x88760219u
#define DDERR_INVALIDPIXELFORMAT      0x88760091u
#define DDERR_CURRENTLYNOTAVAIL       0x88760028u
#define DDERR_UNSUPPORTED             0x80004001u

/* ---- flags */
#define DDFLIP_NOVSYNC          0x00000008u
#define DDGFS_CANFLIP           1u
#define DDGFS_ISFLIPDONE        2u
#define DDGBS_CANBLT            1u
#define DDGBS_ISBLTDONE         2u
#define DDWAITVB_BLOCKBEGIN     1u
#define DDWAITVB_BLOCKBEGINEVENT 2u
#define DDWAITVB_BLOCKEND       4u
#define DDWAITVB_I_TESTVB       0x80000006u
#define DDBLT_COLORFILL         0x00000400u
#define DDBLT_ROP               0x00020000u
#define DDBLT_WAIT              0x01000000u
#define DDSCAPS_SYSTEMMEMORY    0x00000800u
#define DDLOCK_WAIT             0x00000001u
#define ROP_SRCCOPY             0x00CC0020u

/* callback-table "this entry is a flat 32-bit function" bits: one per entry, in table order */
#define CB32_DESTROYDRIVER        0x001u
#define CB32_CREATESURFACE        0x002u
#define CB32_WAITFORVERTICALBLANK 0x010u
#define CB32_CANCREATESURFACE     0x020u
#define CB32_GETSCANLINE          0x080u
#define CB32_SETEXCLUSIVEMODE     0x100u
#define CB32_FLIPTOGDISURFACE     0x200u
#define SURFCB32_DESTROYSURFACE   0x001u
#define SURFCB32_FLIP             0x002u
#define SURFCB32_LOCK             0x008u
#define SURFCB32_UNLOCK           0x010u
#define SURFCB32_BLT              0x020u
#define SURFCB32_SETCOLORKEY      0x040u
#define SURFCB32_GETBLTSTATUS     0x100u
#define SURFCB32_GETFLIPSTATUS    0x200u
#define PALCB32_SETENTRIES        0x002u

typedef u32 (__stdcall *cbfn)(void *);

typedef struct { i32 left, top, right, bottom; } rect_t;

/* ---- surfaces as DirectDraw hands them to the driver (only the fields read) */
typedef struct {
    u32 pad0[5];
    u32 fpVidMem;           /* 20: flat address of the first byte */
    i32 lPitch;             /* 24 */
    u16 wHeight;            /* 28 */
    u16 wWidth;             /* 30 */
} surf_gbl;
CHECK(surf_gbl, fpVidMem, 20); CHECK(surf_gbl, lPitch, 24); CHECK(surf_gbl, wHeight, 28); CHECK(surf_gbl, wWidth, 30);

typedef struct {
    u32 pad0;
    surf_gbl *lpGbl;        /* 4 */
    u32 pad1[5];
    u32 dwFlags;            /* 28 */
    u32 ddsCaps;            /* 32 */
} surf_lcl;
CHECK(surf_lcl, lpGbl, 4); CHECK(surf_lcl, ddsCaps, 32);

/* ---- callback arguments (each starts with lpDD; ddRVal is the result) */
typedef struct { void *lpDD; u32 ddRVal; void *fn; } destroydriver_t;
CHECK(destroydriver_t, ddRVal, 4); SIZE(destroydriver_t, 12);

typedef struct { void *lpDD; void *lpDDSurfaceDesc; u32 bIsDifferentPixelFormat; u32 ddRVal; void *fn; } cancreate_t;
CHECK(cancreate_t, bIsDifferentPixelFormat, 8); CHECK(cancreate_t, ddRVal, 12); SIZE(cancreate_t, 20);

typedef struct { void *lpDD; surf_lcl *lpSurfCurr; surf_lcl *lpSurfTarg; u32 dwFlags; u32 ddRVal; void *fn;
                 void *pad[2]; } flip_t;
CHECK(flip_t, lpSurfTarg, 8); CHECK(flip_t, dwFlags, 12); CHECK(flip_t, ddRVal, 16); SIZE(flip_t, 32);

typedef struct { void *lpDD; surf_lcl *lpDDSurface; u32 bHasRect; rect_t rArea; void *lpSurfData; u32 ddRVal;
                 void *fn; u32 dwFlags; } lock_t;
CHECK(lock_t, rArea, 12); CHECK(lock_t, lpSurfData, 28); CHECK(lock_t, ddRVal, 32); CHECK(lock_t, dwFlags, 40);
SIZE(lock_t, 44);

typedef struct { void *lpDD; surf_lcl *lpDDSurface; u32 ddRVal; void *fn; } unlock_t;
CHECK(unlock_t, ddRVal, 8); SIZE(unlock_t, 16);

/* Blt (DDHAL_BLTDATA): rectangles are { left, top, right, bottom }, right / bottom exclusive. DDBLTFX: only
 * dwFillColor (+80) is read. */
typedef struct {
    void *lpDD; surf_lcl *lpDDDestSurface; rect_t rDest; surf_lcl *lpDDSrcSurface; rect_t rSrc;
    u32 dwFlags, dwROPFlags;
    u32 fx_dwSize, fx_dwDDFX, fx_dwROP, fx_pad[17], fx_dwFillColor, fx_keys[4];
    u32 ddRVal; void *fn; u32 IsClipped; rect_t rOrigDest, rOrigSrc; u32 dwRectCnt; rect_t *prDestRects;
} blt_t;
CHECK(blt_t, rSrc, 28); CHECK(blt_t, dwFlags, 44); CHECK(blt_t, fx_dwROP, 60); CHECK(blt_t, fx_dwFillColor, 132);
CHECK(blt_t, ddRVal, 152); CHECK(blt_t, IsClipped, 160); CHECK(blt_t, rOrigDest, 164); CHECK(blt_t, rOrigSrc, 180);
CHECK(blt_t, dwRectCnt, 196); CHECK(blt_t, prDestRects, 200); SIZE(blt_t, 204);

typedef struct { void *lpDD; surf_lcl *lpDDSurface; u32 dwFlags; u32 ddRVal; void *fn; } status_t;   /* Get*Status */
CHECK(status_t, dwFlags, 8); CHECK(status_t, ddRVal, 12);

typedef struct { void *lpDD; u32 dwFlags; u32 bIsInVB; u32 hEvent; u32 ddRVal; void *fn; } waitvb_t;
CHECK(waitvb_t, bIsInVB, 8); CHECK(waitvb_t, ddRVal, 16);

typedef struct { void *lpDD; u32 dwScanLine; u32 ddRVal; void *fn; } scanline_t;
CHECK(scanline_t, ddRVal, 8);

typedef struct { void *lpDD; void *lpDDPalette; u32 dwBase; u32 dwNumEntries; u8 *lpEntries; u32 ddRVal;
                 void *fn; } setentries_t;
CHECK(setentries_t, dwBase, 8); CHECK(setentries_t, lpEntries, 16); CHECK(setentries_t, ddRVal, 20);
SIZE(setentries_t, 28);

typedef struct { void *lpDD; u32 dwToGDI; u32 dwReserved; u32 ddRVal; void *fn; } togdi_t;   /* also SetExclusiveMode */
CHECK(togdi_t, ddRVal, 12);

/* ---- the tables DirectDraw calls through */
typedef struct {
    u32 dwSize, dwFlags;
    cbfn DestroyDriver, CreateSurface, SetColorKey, SetMode, WaitForVerticalBlank, CanCreateSurface, CreatePalette,
         GetScanLine, SetExclusiveMode, FlipToGDISurface;
} ddcb_t;
SIZE(ddcb_t, 48); CHECK(ddcb_t, FlipToGDISurface, 44);

typedef struct {
    u32 dwSize, dwFlags;
    cbfn DestroySurface, Flip, SetClipList, Lock, Unlock, Blt, SetColorKey, AddAttachedSurface, GetBltStatus,
         GetFlipStatus, UpdateOverlay, SetOverlayPosition, reserved4, SetPalette;
} surfcb_t;
SIZE(surfcb_t, 64); CHECK(surfcb_t, GetFlipStatus, 44); CHECK(surfcb_t, SetPalette, 60);

typedef struct { u32 dwSize, dwFlags; cbfn DestroyPalette, SetEntries; } palcb_t;
SIZE(palcb_t, 16);

/* ---- the shared block: in ARTYSVGA's data segment (src/dd16.inc lays it out; the offsets must match).
 * ARTYSVGA fills the header; DriverInit fills the callback tables and sets dll_ok. */
#define BLK_MAGIC 0x31444441u           /* "ADD1" */
typedef struct {
    u32 magic;              /*  0 */
    u32 lin;                /*  4 this block's flat address */
    u32 fb_lin;             /*  8 the framebuffer's flat address */
    u32 fb_size;            /* 12 video memory mapped (bytes) */
    u32 regs_lin;           /* 16 the blitter's register page (0: no blitter) */
    u32 scr_w, scr_h, bpp, pitch;   /* 20 24 28 32: the current mode */
    u32 dll_ok;             /* 36 DriverInit has filled the tables */
    u32 attached;           /* 40 DirectDraw has the driver object (DDCREATEDRIVEROBJECT .. DestroyDriver) */
    u32 flip_pending;       /* 44 a flip waits for the next frame */
    u32 flip_tick;          /* 48 GetTickCount at that flip */
    u32 excl;               /* 52 exclusive mode */
    u32 log;                /* 56 log to port E9h */
    u32 calls;              /* 60 callbacks run (debug) */
    u8  hal[460];           /* 64 DDHALINFO (16-bit side) */
    u32 blt_lock;           /* 524 (D4) the blitter lock: 1 = someone is writing its registers (16-bit: XCHG) */
    ddcb_t   ddcb;          /* 528 */
    surfcb_t surfcb;        /* 576 */
    palcb_t  palcb;         /* 640 */
    u32 blt;                /* 656 (D4) the blitter for the HAL: bit 0 fills, bit 1 copies (0: acceleration off) */
    cbfn getdrvinfo;        /* 660 (D5) GetDriverInfo, for DDHALINFO (DriverInit) */
    u32 st[10];             /* 664 Blt counters (see ST_*; the log prints them at DestroyDriver) */
} blk_t;
enum { ST_FILL, ST_VCOPY, ST_SCOPY, ST_SCPU, ST_SPAGES, ST_NOTH, ST_CPU };
CHECK(blk_t, hal, 64); CHECK(blk_t, ddcb, 528); CHECK(blk_t, surfcb, 576); CHECK(blk_t, palcb, 640);
CHECK(blk_t, blt_lock, 524); CHECK(blk_t, blt, 656); CHECK(blk_t, getdrvinfo, 660); CHECK(blk_t, st, 664); SIZE(blk_t, 704);

/* GetDriverInfo (DDHAL_GETDRIVERINFODATA) */
typedef struct { u32 dwSize, dwFlags; u32 guid[4]; u32 dwExpectedSize; void *lpvData; u32 dwActualSize, ddRVal, dwContext; }
    getdrvinfo_t;
CHECK(getdrvinfo_t, dwExpectedSize, 24); CHECK(getdrvinfo_t, ddRVal, 36); SIZE(getdrvinfo_t, 44);

#endif
