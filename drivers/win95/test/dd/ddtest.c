/* Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
 *
 * DDTEST.EXE: the DirectDraw driver's checks (docs/DIRECTDRAW.md section 8). Each check prints PASS / FAIL / SKIP
 * with its numbers to port E9h (QEMU -debugcon; the board ignores it) and to C:\DDTEST.LOG; a short message box gives the counts, failures, skips and speeds.
 *   1. 640x480x8 and x16, exclusive: primary + 2 back buffers in video memory; free video memory
 *   2. Lock: a pattern written into each buffer and read back
 *   3. 120 flips (DDFLIP_WAIT) against WaitForVerticalBlank: frames per second (60 expected; QEMU: SKIP - its
 *      vertical retrace bit is not real time) and every flip shown
 *   4. GetFlipStatus right after a flip (busy or done) and a frame later (done)
 *   5. GetScanLine: increasing within a frame (needs DDCAPS_READSCANLINE: the D3 hardware; else SKIP)
 *   6. fills and copies (offscreen -> back, overlapping both ways), compared with the CPU doing the same
 *   7. 8 bpp: the palette, read back through the DAC (3C7h / 3C9h; 8-bit with the D3 hardware's read-back)
 *   8. colour-depth changes under DirectDraw: the first after start, and with surfaces alive (lost, made again)
 * No C library: kernel32 / user32 / gdi32 / ddraw only.
 */
#include <windows.h>
#define DIRECTDRAW_VERSION 0x0300         /* DDCAPS = the DirectX 3 layout (316 bytes): every DirectX takes it */
#include <ddraw.h>

/* the window's messages: DirectDraw's exclusive mode hooks the window and a mode change talks to it, so pump them
 * as a game's message loop would */
static void pump(void)
{
    MSG m;
    while (PeekMessageA(&m, 0, 0, 0, PM_REMOVE)) { TranslateMessage(&m); DispatchMessageA(&m); }
}
static void regain(void);

static HANDLE logf;
static int n_pass, n_fail, n_skip;
static char summary[2048]; static int sum_n;

static void out(const char *s)
{
    DWORD n = 0;
    for (const char *p = s; *p; p++, n++) __asm__ volatile("outb %0, $0xE9" : : "a"(*p));
    if (logf != INVALID_HANDLE_VALUE) WriteFile(logf, s, n, &n, 0);
}
static char *hex(char *p, unsigned v) { for (int i = 28; i >= 0; i -= 4) *p++ = "0123456789ABCDEF"[(v >> i) & 15]; return p; }
static char *dec(char *p, int v)
{
    char t[12]; int n = 0;
    if (v < 0) { *p++ = '-'; v = -v; }
    do t[n++] = '0' + v % 10; while (v /= 10);
    while (n) *p++ = t[--n];
    return p;
}
static char *str(char *p, const char *s) { while (*s) *p++ = *s++; return p; }
/* "DDTEST: <what> <a> <b> <c> -> <hex r>" */
static void logv(const char *what, int a, int b, int c, unsigned r)
{
    char t[200], *p = t;
    p = str(p, "DDTEST: "); p = str(p, what);
    *p++ = ' '; p = dec(p, a); *p++ = ' '; p = dec(p, b); *p++ = ' '; p = dec(p, c);
    p = str(p, " -> "); p = hex(p, r); p = str(p, "\r\n"); *p = 0;
    out(t);
}
/* what DirectDraw's 16-bit side checks before it changes the colour depth itself */
static void ddcheck(const char *when)
{
    HBRUSH b1 = CreateSolidBrush(0x010101); DeleteObject(b1);
    HBRUSH b2 = CreateSolidBrush(0x020202); DeleteObject(b2);
    HDC dc = GetDC(0);
    int ver = GetDeviceCaps(dc, DRIVERVERSION), caps1 = GetDeviceCaps(dc, 94);
    int q = 0x5250;
    int e = Escape(dc, QUERYESCSUPPORT, sizeof q, (LPCSTR)&q, 0);
    ReleaseDC(0, dc);
    char t[160], *p = t;
    p = str(p, "DDTEST: dd16 checks "); p = str(p, when);
    p = str(p, ": brushes "); p = hex(p, (unsigned)(UINT_PTR)b1); *p++ = ' '; p = hex(p, (unsigned)(UINT_PTR)b2);
    p = str(p, " version "); p = hex(p, ver); p = str(p, " caps1 "); p = hex(p, caps1);
    p = str(p, " esc5250 "); p = dec(p, e); p = str(p, "\r\n"); *p = 0;
    out(t);
}
/* a line for the closing message box, which holds only failures, skips and speeds so that it fits a 640x480 screen */
static void note(const char *line)
{
    if (sum_n < (int)sizeof summary - 100) {
        char *q = str(summary + sum_n, line); *q++ = '\n'; *q = 0;
        sum_n = q - summary;
    }
}
/* a check's verdict: 1 pass, 0 fail, -1 skip */
static void verdict(const char *what, int ok, int a, int b)
{
    char t[200], *p = t;
    const char *v = ok > 0 ? "PASS " : ok == 0 ? "FAIL " : "SKIP ";
    p = str(p, "DDTEST: "); p = str(p, v); p = str(p, what);
    *p++ = ' '; p = dec(p, a); *p++ = ' '; p = dec(p, b); p = str(p, "\r\n"); *p = 0;
    out(t);
    if (ok > 0) n_pass++; else if (ok == 0) n_fail++; else n_skip++;
    if (ok <= 0) { char u[200], *q = str(u, v); q = str(q, what); *q = 0; note(u); }
}
static void zero(void *p, unsigned n) { for (unsigned i = 0; i < n; i++) ((char *)p)[i] = 0; }

static const GUID iid_dd2 = { 0xB3A6F3E0, 0x2B43, 0x11CF, { 0xA2, 0xDE, 0x00, 0xAA, 0x00, 0xB9, 0x33, 0x56 } };
static LPDIRECTDRAW dd;
static LPDIRECTDRAW2 dd2;                       /* held from DirectDrawCreate to the end */
static HWND hwnd;
static int regained;
/* As a game on WM_ACTIVATEAPP: if another window took the foreground (QEMU: Explorer still starting), DirectDraw has
 * left exclusive mode - take the foreground back and ask for exclusive mode again. Logged, not a failure. */
static void regain(void)
{
    if (!hwnd || GetForegroundWindow() == hwnd) return;
    SetForegroundWindow(hwnd);
    pump();
    HRESULT r = IDirectDraw_SetCooperativeLevel(dd, hwnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN);
    regained++;
    logv("our window had lost the foreground: taken back, SetCooperativeLevel", regained, GetForegroundWindow() == hwnd, 0,
         (unsigned)r);
}
static LPDIRECTDRAWSURFACE ps, bs;
static int W, H, BPP, B;                        /* mode, bytes per pixel */
static int qemu;                                /* no real vertical retrace: timing checks skipped */

static unsigned pat(int x, int y, int k) { return (unsigned)(x * 7 + y * 13 + k * 29 + 5); }
static int pattern(LPDIRECTDRAWSURFACE s, int k, int check)    /* write (check 0) or count mismatches */
{
    DDSURFACEDESC sd; zero(&sd, sizeof sd); sd.dwSize = sizeof sd;
    HRESULT lr = IDirectDrawSurface_Lock(s, 0, &sd, DDLOCK_WAIT, 0);
    if (lr) { logv("Lock failed: buffer k, check", k, check, 0, (unsigned)lr); return -1; }
    unsigned mask = B == 1 ? 0xFF : 0xFFFF;
    int bad = 0;
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            unsigned v = pat(x, y, k) & mask;
            if (B == 1) {
                unsigned char *q = (unsigned char *)sd.lpSurface + y * sd.lPitch + x;
                if (check) bad += *q != v; else *q = (unsigned char)v;
            } else {
                unsigned short *q = (unsigned short *)((char *)sd.lpSurface + y * sd.lPitch) + x;
                if (check) bad += *q != v; else *q = (unsigned short)v;
            }
        }
    IDirectDrawSurface_Unlock(s, 0);
    if (bad) logv("pattern: buffer k, check, pixels wrong", k, check, bad, 0);
    return bad;
}

static int make_surfaces(void)
{
    pump();                                     /* (activation after a mode change: exclusive mode comes back) */
    regain();
    DDSURFACEDESC sd; zero(&sd, sizeof sd);
    sd.dwSize = sizeof sd; sd.dwFlags = DDSD_CAPS | DDSD_BACKBUFFERCOUNT; sd.dwBackBufferCount = 2;
    sd.ddsCaps.dwCaps = DDSCAPS_PRIMARYSURFACE | DDSCAPS_FLIP | DDSCAPS_COMPLEX;
    HRESULT r = IDirectDraw_CreateSurface(dd, &sd, &ps, 0);
    logv("CreateSurface primary + 2 back", W, H, BPP, (unsigned)r);
    if (r) { ps = 0; return 0; }
    DDSCAPS bc; bc.dwCaps = DDSCAPS_BACKBUFFER;
    r = IDirectDrawSurface_GetAttachedSurface(ps, &bc, &bs);
    if (r) { bs = 0; return 0; }
    return 1;
}

static void check_buffers(void)
{
    DDSCAPS c; IDirectDrawSurface_GetCaps(ps, &c);
    verdict("primary in video memory", (c.dwCaps & DDSCAPS_VIDEOMEMORY) != 0, 0, (int)c.dwCaps);
    DDSCAPS vc; vc.dwCaps = DDSCAPS_VIDEOMEMORY;
    DWORD tot = 0, fr = 0;
    HRESULT r;
    if (dd2) {                                  /* (GetAvailableVidMem is IDirectDraw2's) */
        r = IDirectDraw2_GetAvailableVidMem(dd2, &vc, &tot, &fr);
        logv("video memory total, free KB", (int)(tot / 1024), (int)(fr / 1024), 0, (unsigned)r);
        verdict("video memory over 1 MB", !r && tot > 1024 * 1024, (int)(tot / 1024), (int)(fr / 1024));
    }
    /* Lock: a pattern into each of the 3 buffers (flipping each to the back), read back */
    int bad = 0;
    for (int k = 0; k < 3; k++) {
        bad += pattern(bs, k, 0) != 0;
        bad += pattern(bs, k, 1) != 0;
        IDirectDrawSurface_Flip(ps, 0, DDFLIP_WAIT);
    }
    verdict("Lock: patterns written and read back (3 buffers)", bad == 0, bad, 0);
}

static void check_flips(void)
{
    /* 120 flips, each waiting for the previous to be shown: 2 s at 60 Hz */
    IDirectDraw_WaitForVerticalBlank(dd, DDWAITVB_BLOCKBEGIN, 0);
    DWORD t0 = GetTickCount();
    int bad = 0;
    for (int f = 0; f < 120; f++) {
        if (IDirectDrawSurface_Flip(ps, 0, DDFLIP_WAIT)) bad++;
        while (IDirectDrawSurface_GetFlipStatus(ps, DDGFS_ISFLIPDONE) == DDERR_WASSTILLDRAWING) ;
    }
    DWORD ms = GetTickCount() - t0;
    int fps10 = ms ? (int)(1200000 / ms) : 0;          /* frames per 10 s */
    logv("120 flips: ms, failed, fps x10", (int)ms, bad, fps10, 0);
    verdict("120 flips without error", bad == 0, bad, 0);
    verdict("flips at the refresh rate (57-63 fps)", qemu ? -1 : fps10 >= 570 && fps10 <= 630, fps10, (int)ms);
    /* WaitForVerticalBlank alone: 60 blanks */
    t0 = GetTickCount();
    for (int f = 0; f < 60; f++) IDirectDraw_WaitForVerticalBlank(dd, DDWAITVB_BLOCKBEGIN, 0);
    ms = GetTickCount() - t0;
    verdict("WaitForVerticalBlank: 60 in 0.95-1.05 s", qemu ? -1 : ms >= 950 && ms <= 1050, (int)ms, 0);
    /* GetFlipStatus: after a flip busy or done; a frame later done */
    IDirectDraw_WaitForVerticalBlank(dd, DDWAITVB_BLOCKEND, 0);
    HRESULT r0 = IDirectDrawSurface_Flip(ps, 0, DDFLIP_WAIT);
    HRESULT r1 = IDirectDrawSurface_GetFlipStatus(ps, DDGFS_ISFLIPDONE);
    Sleep(40);
    HRESULT r2 = IDirectDrawSurface_GetFlipStatus(ps, DDGFS_ISFLIPDONE);
    logv("GetFlipStatus after a flip, 40 ms later", 0, 0, 0, (unsigned)r1);
    verdict("GetFlipStatus: busy or done after a flip, done 40 ms later",
            !r0 && (r1 == DD_OK || r1 == DDERR_WASSTILLDRAWING) && r2 == DD_OK, (int)(r1 != DD_OK), (int)(r2 != DD_OK));
}

static void check_scanline(void)
{
    DDCAPS hc, he; zero(&hc, sizeof hc); zero(&he, sizeof he); hc.dwSize = he.dwSize = sizeof hc;
    IDirectDraw_GetCaps(dd, &hc, &he);
    if (!(hc.dwCaps & DDCAPS_READSCANLINE)) { verdict("GetScanLine (no DDCAPS_READSCANLINE)", -1, 0, 0); return; }
    /* from the end of a blank, 2000 reads: each line >= the previous, more than 100 different lines */
    IDirectDraw_WaitForVerticalBlank(dd, DDWAITVB_BLOCKEND, 0);
    DWORD prev = 0, line; int back = 0, distinct = 0, vb = 0;
    for (int i = 0; i < 2000; i++) {
        HRESULT r = IDirectDraw_GetScanLine(dd, &line);
        if (r == DDERR_VERTICALBLANKINPROGRESS) { vb++; break; }
        if (r) { back++; break; }
        if (line < prev) back++;
        if (line != prev) distinct++;
        prev = line;
    }
    verdict("GetScanLine: increasing through a frame", back == 0 && distinct > 100, distinct, back);
}

/* blits: as MODESW's, on the back buffer against a CPU model */
static unsigned char *model;
static void m_fill(int x0, int y0, int x1, int y1, unsigned c)
{
    for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++)
        if (B == 1) model[y * W + x] = (unsigned char)c; else ((unsigned short *)model)[y * W + x] = (unsigned short)c;
}
static void m_copy(int dx, int dy, int sx, int sy, int cw, int ch)
{
    static unsigned char tmp[1024 * 2 * 128];
    for (int y = 0; y < ch; y++) for (int i = 0; i < cw * B; i++) tmp[y * cw * B + i] = model[((sy + y) * W + sx) * B + i];
    for (int y = 0; y < ch; y++) for (int i = 0; i < cw * B; i++) model[((dy + y) * W + dx) * B + i] = tmp[y * cw * B + i];
}
static HRESULT bfill(LPDIRECTDRAWSURFACE s, int x0, int y0, int x1, int y1, unsigned c)
{
    DDBLTFX fx; zero(&fx, sizeof fx); fx.dwSize = sizeof fx; fx.dwFillColor = c;
    RECT r = { x0, y0, x1, y1 };
    return IDirectDrawSurface_Blt(s, &r, 0, 0, DDBLT_COLORFILL | DDBLT_WAIT, &fx);
}
static HRESULT bcopy(LPDIRECTDRAWSURFACE d, int dx, int dy, LPDIRECTDRAWSURFACE s, int sx, int sy, int cw, int ch)
{
    RECT rd = { dx, dy, dx + cw, dy + ch }, rs = { sx, sy, sx + cw, sy + ch };
    return IDirectDrawSurface_Blt(d, &rd, s, &rs, DDBLT_WAIT, 0);
}
/* the back buffer against the model: pixels differing (-1: no lock), the first one's x, y logged */
static int cmp_model(const char *what)
{
    DDSURFACEDESC sd; zero(&sd, sizeof sd); sd.dwSize = sizeof sd;
    int diff = 0, fx = -1, fy = -1;
    if (!IDirectDrawSurface_Lock(bs, 0, &sd, DDLOCK_WAIT, 0)) {
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
            unsigned v = B == 1 ? ((unsigned char *)sd.lpSurface)[y * sd.lPitch + x]
                                : ((unsigned short *)((char *)sd.lpSurface + y * sd.lPitch))[x];
            unsigned m = B == 1 ? model[y * W + x] : ((unsigned short *)model)[y * W + x];
            if (v != m) { if (!diff) { fx = x; fy = y; } diff++; }
        }
        IDirectDrawSurface_Unlock(bs, 0);
    } else diff = -1;
    logv(what, diff, fx, fy, 0);
    return diff;
}
static void check_blits(void)
{
    unsigned mask = B == 1 ? 0xFF : 0xFFFF;
    model = VirtualAlloc(0, W * H * B, MEM_COMMIT, PAGE_READWRITE);
    if (!model) return;
    DDSURFACEDESC sd; zero(&sd, sizeof sd);
    sd.dwSize = sizeof sd; sd.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT; sd.dwWidth = 128; sd.dwHeight = 64;
    sd.ddsCaps.dwCaps = DDSCAPS_OFFSCREENPLAIN | DDSCAPS_VIDEOMEMORY;
    LPDIRECTDRAWSURFACE os = 0;
    HRESULT r = IDirectDraw_CreateSurface(dd, &sd, &os, 0);
    verdict("offscreen surface 128x64 in video memory", r == 0, 0, (int)r);
    if (r) { VirtualFree(model, 0, MEM_RELEASE); return; }
    zero(&sd, sizeof sd); sd.dwSize = sizeof sd;
    if (!IDirectDrawSurface_Lock(os, 0, &sd, DDLOCK_WAIT, 0)) {
        for (int y = 0; y < 64; y++) for (int x = 0; x < 128; x++)
            if (B == 1) ((unsigned char *)sd.lpSurface)[y * sd.lPitch + x] = (unsigned char)pat(x, y, 9);
            else ((unsigned short *)((char *)sd.lpSurface + y * sd.lPitch))[x] = (unsigned short)pat(x, y, 9);
        IDirectDrawSurface_Unlock(os, 0);
    }
    int bad = 0;
    unsigned c0 = 0x1234 & mask, c1 = 0xA5C3 & mask;
    bad += bfill(bs, 0, 0, W, H, c0) != 0;                 m_fill(0, 0, W, H, c0);
    bad += bcopy(bs, 20, 30, os, 0, 0, 128, 64) != 0;
    for (int y = 0; y < 64; y++) for (int x = 0; x < 128; x++) m_fill(20 + x, 30 + y, 21 + x, 31 + y, pat(x, y, 9) & mask);
    bad += bfill(bs, 200, 100, 261, 141, c1) != 0;         m_fill(200, 100, 261, 141, c1);
    bad += bfill(bs, W - 3, H - 2, W, H, c1) != 0;          m_fill(W - 3, H - 2, W, H, c1);
    bad += bcopy(bs, 25, 33, bs, 20, 30, 128, 64) != 0;     m_copy(25, 33, 20, 30, 128, 64);
    bad += bcopy(bs, 21, 31, bs, 25, 33, 131, 67) != 0;     m_copy(21, 31, 25, 33, 131, 67);
    bad += bcopy(bs, 300, 200, bs, 301, 200, 77, 5) != 0;   m_copy(300, 200, 301, 200, 77, 5);     /* 1 pixel left */
    verdict("blits returned DD_OK", bad == 0, bad, 0);
    int diff = cmp_model("blits: pixels differing, first x y");
    verdict("fills and copies equal the CPU's", diff == 0, diff, 0);
    /* system memory -> video memory (the HAL's paged blitter copies; small ones by the CPU in the HAL): a W x H
     * surface in system memory with its own pattern; pieces at odd places and source alignments, a small one, then
     * whole-screen copies (timed) */
    zero(&sd, sizeof sd);
    sd.dwSize = sizeof sd; sd.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT; sd.dwWidth = W; sd.dwHeight = H;
    sd.ddsCaps.dwCaps = DDSCAPS_OFFSCREENPLAIN | DDSCAPS_SYSTEMMEMORY;
    LPDIRECTDRAWSURFACE ss = 0;
    r = IDirectDraw_CreateSurface(dd, &sd, &ss, 0);
    verdict("surface in system memory (W x H)", r == 0, 0, (int)r);
    if (r) goto done;
    zero(&sd, sizeof sd); sd.dwSize = sizeof sd;
    if (!IDirectDrawSurface_Lock(ss, 0, &sd, DDLOCK_WAIT, 0)) {
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++)
            if (B == 1) ((unsigned char *)sd.lpSurface)[y * sd.lPitch + x] = (unsigned char)pat(x, y, 11);
            else ((unsigned short *)((char *)sd.lpSurface + y * sd.lPitch))[x] = (unsigned short)pat(x, y, 11);
        IDirectDrawSurface_Unlock(ss, 0);
    }
    static const int sc[5][6] = { { 7, 250, 3, 5, 280, 150 }, { 400, 20, 10, 10, 16, 8 }, { -1, -1, 99, 79, 201, 121 },
                                  { 330, 40, 0, 200, 64, 100 }, { 3, 2, 8, 300, 300, 40 } };
    int sbad = 0;
    for (int i = 0; i < 5; i++) {
        int dx = sc[i][0], dy = sc[i][1], sx = sc[i][2], sy = sc[i][3], cw = sc[i][4], ch = sc[i][5];
        if (dx < 0) { dx = W - cw - 1; dy = H - ch; }
        sbad += bcopy(bs, dx, dy, ss, sx, sy, cw, ch) != 0;
        for (int y = 0; y < ch; y++) for (int x = 0; x < cw; x++)
            m_fill(dx + x, dy + y, dx + x + 1, dy + y + 1, pat(sx + x, sy + y, 11) & mask);
    }
    verdict("system memory -> video memory blits returned DD_OK", sbad == 0, sbad, 0);
    diff = cmp_model("system memory blits: pixels differing, first x y");
    verdict("copies from system memory equal the CPU's", diff == 0, diff, 0);
    DWORD t0 = GetTickCount();
    for (int i = 0; i < 20; i++) bcopy(bs, 0, 0, ss, 0, 0, W, H);
    DWORD t1 = GetTickCount();
    logv("system memory -> video memory: 20 whole-screen copies, ms; MB/s", (int)(t1 - t0),
         t1 > t0 ? (int)((unsigned)(20 * W * H * B / 1024) * 1000u / (t1 - t0) / 1024u) : 0, 0, 0);
    {
        char u[80], *q = str(u, "Copy from system memory at "); q = dec(q, 8 * B); q = str(q, " bpp: ");
        q = t1 > t0 ? dec(q, (int)((unsigned)(20 * W * H * B / 1024) * 1000u / (t1 - t0) / 1024u)) : str(q, "?");
        q = str(q, " MB/s"); *q = 0; note(u);
    }
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) m_fill(x, y, x + 1, y + 1, pat(x, y, 11) & mask);
    diff = cmp_model("whole-screen system memory copy: pixels differing, first x y");
    verdict("whole-screen copy from system memory equals the CPU's", diff == 0, diff, 0);
    IDirectDrawSurface_Release(ss);
done:
    IDirectDrawSurface_Release(os);
    VirtualFree(model, 0, MEM_RELEASE);
}

static unsigned char inb(unsigned short p) { unsigned char v; __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(p)); return v; }
static void outb(unsigned short p, unsigned char v) { __asm__ volatile("outb %0, %1" : : "a"(v), "Nd"(p)); }
static void check_palette(void)
{
    PALETTEENTRY pe[256];
    for (int i = 0; i < 256; i++) { pe[i].peRed = i; pe[i].peGreen = 255 - i; pe[i].peBlue = (i * 5) & 255; pe[i].peFlags = 0; }
    LPDIRECTDRAWPALETTE pal = 0;
    HRESULT r = IDirectDraw_CreatePalette(dd, DDPCAPS_8BIT | DDPCAPS_ALLOW256, pe, &pal, 0);
    if (!r) r = IDirectDrawSurface_SetPalette(ps, pal);
    if (r) { verdict("palette set", 0, 0, (int)r); return; }
    /* the DAC, read back: 8-bit values (the D3 hardware's read-back) or 6-bit (VGA: compare the top 6 bits) */
    int bad8 = 0, bad6 = 0;
    outb(0x3C7, 0);
    for (int i = 0; i < 256; i++) {
        unsigned char rr = inb(0x3C9), gg = inb(0x3C9), bb = inb(0x3C9);
        bad8 += rr != pe[i].peRed || gg != pe[i].peGreen || bb != pe[i].peBlue;
        bad6 += (rr & 0x3F) != (pe[i].peRed >> 2) || (gg & 0x3F) != (pe[i].peGreen >> 2) || (bb & 0x3F) != (pe[i].peBlue >> 2);
    }
    logv("palette read back: entries off (8-bit, 6-bit)", bad8, bad6, 0, 0);
    verdict("palette in the DAC", bad8 == 0 || bad6 == 0, bad8, bad6);
    IDirectDrawPalette_Release(pal);
}

static void release_surfaces(void)
{
    if (bs) IDirectDrawSurface_Release(bs);
    if (ps) IDirectDrawSurface_Release(ps);
    bs = ps = 0;
}

static void mode(HWND hw, int w, int h, int bpp)
{
    W = w; H = h; BPP = bpp; B = bpp / 8;
    pump();
    regain();
    ddcheck(bpp == 8 ? "before 8" : "before 16");
    HRESULT r = IDirectDraw_SetDisplayMode(dd, w, h, bpp);
    logv("SetDisplayMode", w, h, bpp, (unsigned)r);
    /* Windows (USER) sometimes refuses a depth change before the driver sees it: what it says, and a retry */
    for (int t = 1; r && t <= 3; t++) {
        DEVMODEA dm; zero(&dm, sizeof dm); dm.dmSize = sizeof dm;
        dm.dmPelsWidth = w; dm.dmPelsHeight = h; dm.dmBitsPerPel = bpp;
        dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
        LONG c0 = ChangeDisplaySettingsA(&dm, CDS_TEST);
        LONG c1 = ChangeDisplaySettingsA(&dm, CDS_TEST | 0x80000000);
        logv("  refused: CDS test, CDS test 8000 0000, try", (int)c0, (int)c1, t, 0);
        Sleep(1000 * t);
        HRESULT rc = IDirectDraw_SetCooperativeLevel(dd, hwnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN);
        logv("  SetCooperativeLevel again", 0, 0, 0, (unsigned)rc);
        pump();
        r = IDirectDraw_SetDisplayMode(dd, w, h, bpp);
        logv("  SetDisplayMode again", w, h, bpp, (unsigned)r);
    }
    verdict(bpp == 8 ? "SetDisplayMode 640x480x8" : "SetDisplayMode 640x480x16", r == 0, w, bpp);
    if (r) return;
    if (!make_surfaces()) { verdict("surfaces", 0, 0, 0); return; }
    check_buffers();
    check_flips();
    check_scanline();
    check_blits();
    if (bpp == 8) check_palette();
    (void)hw;
}

/* a depth change to 'to' with this mode's surfaces alive (a palette attached if 'pal'): the change works, the old
 * surfaces are lost, new ones can be made */
static void variant(const char *name, int to, int pal)
{
    HRESULT rc = IDirectDraw_SetCooperativeLevel(dd, hwnd, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN);
    release_surfaces();
    int ok = make_surfaces();
    LPDIRECTDRAWPALETTE pl = 0;
    if (ok && pal) {
        PALETTEENTRY pe[256];
        for (int i = 0; i < 256; i++) { pe[i].peRed = i; pe[i].peGreen = i; pe[i].peBlue = i; pe[i].peFlags = 0; }
        if (!IDirectDraw_CreatePalette(dd, DDPCAPS_8BIT | DDPCAPS_ALLOW256, pe, &pl, 0)) IDirectDrawSurface_SetPalette(ps, pl);
    }
    pump();
    HRESULT r = IDirectDraw_SetDisplayMode(dd, 640, 480, to);
    HRESULT lost = ps ? IDirectDrawSurface_IsLost(ps) : 0;
    if (pl) IDirectDrawPalette_Release(pl);
    release_surfaces();
    W = 640; H = 480; BPP = to; B = to / 8;
    int again = make_surfaces();
    char t[160], *q = t;
    q = str(q, "DDTEST: variant "); q = str(q, name); q = str(q, ": coop "); q = hex(q, rc); q = str(q, " made ");
    q = dec(q, ok); q = str(q, " mode "); q = hex(q, r); q = str(q, " lost "); q = hex(q, lost);
    q = str(q, " made again "); q = dec(q, again); q = str(q, "\r\n"); *q = 0;
    out(t);
    char v[96]; q = str(v, "depth change with live surfaces, "); q = str(q, name); *q = 0;
    verdict(v, ok && !r && lost == DDERR_SURFACELOST && again, (int)r, (int)lost);
}

static LRESULT CALLBACK wproc(HWND hw, UINT m, WPARAM wp, LPARAM lp) { return DefWindowProcA(hw, m, wp, lp); }

void start(void)
{
    logf = CreateFileA("C:\\DDTEST.LOG", GENERIC_WRITE, 0, 0, CREATE_ALWAYS, 0, 0);
    out("DDTEST: start\r\n");
    Sleep(15000);                               /* let Windows' start-up (Explorer, the tray) settle: we start from StartUp */
    /* QEMU: its 3DAh retrace toggles on every read - a whole "frame" in microseconds */
    {
        DWORD t0 = GetTickCount(); int n = 0;
        for (int i = 0; i < 100000 && GetTickCount() - t0 < 200; i++) {
            while (!(inb(0x3DA) & 8)) if (GetTickCount() - t0 > 200) break;
            while (inb(0x3DA) & 8) if (GetTickCount() - t0 > 200) break;
            n++;
        }
        qemu = n > 40;                          /* more than 40 retraces in 200 ms: not a real display */
        logv("retraces in 200 ms (QEMU if > 40)", n, qemu, 0, 0);
    }
    WNDCLASSA wc; zero(&wc, sizeof wc);
    wc.lpfnWndProc = wproc; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "ddtest";
    RegisterClassA(&wc);
    HWND hw = CreateWindowExA(WS_EX_TOPMOST, "ddtest", "ddtest", WS_POPUP | WS_VISIBLE, 0, 0, 64, 64, 0, 0, wc.hInstance, 0);
    hwnd = hw;
    HRESULT r = DirectDrawCreate(0, &dd, 0);
    verdict("DirectDrawCreate", r == 0, 0, (int)r);
    if (!r) {
        DDCAPS hc, he; zero(&hc, sizeof hc); zero(&he, sizeof he); hc.dwSize = he.dwSize = sizeof hc;
        IDirectDraw_GetCaps(dd, &hc, &he);
        logv("HAL caps, caps2, vidmem KB", (int)(hc.dwVidMemTotal / 1024), 0, 0, hc.dwCaps);
        r = IDirectDraw_SetCooperativeLevel(dd, hw, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN);
        verdict("SetCooperativeLevel exclusive", r == 0, 0, (int)r);
        if (IDirectDraw_QueryInterface(dd, &iid_dd2, (void **)&dd2)) dd2 = 0;
        /* a depth change at once, before anything else: 8 and back to 16 */
        pump();
        ddcheck("before the first change");
        HRESULT p8 = IDirectDraw_SetDisplayMode(dd, 640, 480, 8);
        pump();
        HRESULT p16 = IDirectDraw_SetDisplayMode(dd, 640, 480, 16);
        logv("first depth change after start: 8, then 16", 0, 0, 0, (unsigned)p8);
        verdict("first depth change after start (16 -> 8 -> 16)", !p8 && !p16, (int)p8, (int)p16);
        mode(hw, 640, 480, 16);
        release_surfaces();
        mode(hw, 640, 480, 8);
        /* 8: a depth change with surfaces alive - they are lost; restore and draw */
        if (ps) {
            pattern(bs, 4, 0);
            pump();
            r = IDirectDraw_SetDisplayMode(dd, 640, 480, 16);
            HRESULT lost = IDirectDrawSurface_IsLost(ps);
            logv("depth change 8 -> 16 with surfaces: IsLost", 0, 0, 0, (unsigned)lost);
            release_surfaces();
            W = 640; H = 480; BPP = 16; B = 2;
            int ok = !r && lost == DDERR_SURFACELOST && make_surfaces() && pattern(bs, 5, 0) == 0 && pattern(bs, 5, 1) == 0;
            verdict("depth change: old surfaces lost, new ones work", ok, (int)r, (int)lost);
        }
        release_surfaces();
        W = 640; H = 480;
        variant("a: 16 surfaces, -> 8", 8, 0);
        variant("b: 8 surfaces + palette, -> 16", 16, 1);
        variant("a2: 16 surfaces, -> 8", 8, 0);
        variant("c: 8 surfaces, no palette, -> 16", 16, 0);
        release_surfaces();
        IDirectDraw_RestoreDisplayMode(dd);
        if (dd2) IDirectDraw2_Release(dd2);
        IDirectDraw_Release(dd);
    }
    DestroyWindow(hw);
    char t[80], *p = t;
    p = str(p, "DDTEST: done, "); p = dec(p, n_pass); p = str(p, " pass, "); p = dec(p, n_fail); p = str(p, " fail, ");
    p = dec(p, n_skip); p = str(p, " skip\r\n"); *p = 0;
    out(t);
    CloseHandle(logf);
    {
        static char box[sizeof summary + 120];
        char *q = dec(box, n_pass); q = str(q, " pass, "); q = dec(q, n_fail); q = str(q, " fail, ");
        q = dec(q, n_skip); q = str(q, " skip\n\n"); q = str(q, summary);
        q = str(q, "\nEvery check with its numbers: C:\\DDTEST.LOG"); *q = 0;
        MessageBoxA(0, box, n_fail ? "DDTEST: FAIL" : "DDTEST: PASS", MB_OK | (n_fail ? MB_ICONERROR : MB_ICONINFORMATION));
    }
    ExitProcess(n_fail != 0);
}
