// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ddrawint.h: the DirectDraw driver-interface types that mingw-w64's winddi.h includes. mingw-w64 does not ship
// this header (and its ddraw.h comes from Wine, LGPL: not used here). Our own, written from Microsoft's public DDI
// documentation. Phases 1-3 need the names only; the DirectDraw phase (P4, spec 5.3) adds the full structures.
#ifndef ARTY_DDRAWINT_H
#define ARTY_DDRAWINT_H
typedef struct _DD_SURFACE_LOCAL DD_SURFACE_LOCAL, *PDD_SURFACE_LOCAL;
typedef struct _DD_DIRECTDRAW_GLOBAL DD_DIRECTDRAW_GLOBAL, *PDD_DIRECTDRAW_GLOBAL;
typedef struct _DD_CALLBACKS DD_CALLBACKS, *PDD_CALLBACKS;
typedef struct _DD_SURFACECALLBACKS DD_SURFACECALLBACKS, *PDD_SURFACECALLBACKS;
typedef struct _DD_PALETTECALLBACKS DD_PALETTECALLBACKS, *PDD_PALETTECALLBACKS;
typedef struct _DD_HALINFO DD_HALINFO, *PDD_HALINFO;
typedef struct _VIDEOMEMORY VIDEOMEMORY, *LPVIDEOMEMORY;
#endif
