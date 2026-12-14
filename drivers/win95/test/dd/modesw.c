/* MODESW.EXE: which display mode changes Windows 95 makes on the fly (docs/DIRECTDRAW.md section 4).
 *
 * Tries 640x480x16 -> x8 -> x16 -> 800x600x8 -> back, first with ChangeDisplaySettings, then with DirectDraw's
 * SetDisplayMode (exclusive, full screen), and logs every result to port E9h (QEMU -debugcon) and C:\MODESW.LOG.
 * D4: in each DirectDraw mode, fills and copies (from an offscreen video-memory surface, and overlapping ones within
 * the back buffer, both directions) checked pixel by pixel against the same operations done by the CPU.
 * No C library: kernel32 / user32 / ddraw only, so it runs on a bare Windows 95.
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

static HANDLE logf;

static void out(const char *s)
{
    DWORD n = 0;
    for (const char *p = s; *p; p++, n++)
        __asm__ volatile("outb %0, $0xE9" : : "a"(*p));
    if (logf != INVALID_HANDLE_VALUE)
        WriteFile(logf, s, n, &n, 0);
}

static char *hex(char *p, unsigned v)
{
    for (int i = 28; i >= 0; i -= 4)
        *p++ = "0123456789ABCDEF"[(v >> i) & 15];
    return p;
}

static char *dec(char *p, int v)
{
    char t[12]; int n = 0;
    if (v < 0) { *p++ = '-'; v = -v; }
    do t[n++] = '0' + v % 10; while (v /= 10);
    while (n) *p++ = t[--n];
    return p;
}

static void logv(const char *what, int w, int h, int bpp, unsigned r)
{
    char b[160], *p = b;
    for (const char *s = "MODESW: "; *s; ) *p++ = *s++;
    for (const char *s = what; *s; ) *p++ = *s++;
    *p++ = ' '; p = dec(p, w); *p++ = 'x'; p = dec(p, h); *p++ = 'x'; p = dec(p, bpp);
    *p++ = ' '; *p++ = '-'; *p++ = '>'; *p++ = ' '; p = hex(p, r);
    *p++ = '\r'; *p++ = '\n'; *p = 0;
    out(b);
}

static int cur(int *w, int *h)
{
    HDC dc = GetDC(0);
    int bpp = GetDeviceCaps(dc, BITSPIXEL);
    *w = GetDeviceCaps(dc, HORZRES); *h = GetDeviceCaps(dc, VERTRES);
    ReleaseDC(0, dc);
    return bpp;
}

/* with explicit flags: DirectDraw's own (0x80000000: a colour depth change allowed; | CDS_TEST: a dry run) */
static void cdsf(int w, int h, int bpp, DWORD fl)
{
    DEVMODEA dm;
    for (unsigned i = 0; i < sizeof dm; i++) ((char *)&dm)[i] = 0;
    dm.dmSize = sizeof dm;
    dm.dmPelsWidth = w; dm.dmPelsHeight = h; dm.dmBitsPerPel = bpp;
    dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
    LONG r = ChangeDisplaySettingsA(&dm, fl);
    logv(fl & CDS_TEST ? "CDS 80000002 (test)" : "CDS 80000000", w, h, bpp, (unsigned)r);
    int cw, ch, cb = cur(&cw, &ch);
    logv("  now", cw, ch, cb, 0);
    Sleep(1500);
}

static void cds(int w, int h, int bpp)
{
    DEVMODEA dm;
    for (unsigned i = 0; i < sizeof dm; i++) ((char *)&dm)[i] = 0;
    dm.dmSize = sizeof dm;
    dm.dmPelsWidth = w; dm.dmPelsHeight = h; dm.dmBitsPerPel = bpp;
    dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
    LONG r = ChangeDisplaySettingsA(&dm, 0);
    logv("ChangeDisplaySettings", w, h, bpp, (unsigned)r);
    int cw, ch, cb = cur(&cw, &ch);
    logv("  now", cw, ch, cb, 0);
    Sleep(1500);
}

/* ---- D4: blits, against a CPU model of the back buffer */
static unsigned char *model;                    /* w x h pixels, pitch w * bytes */
static int mb, mw, mh;                          /* bytes per pixel, size */
static void m_fill(int x0, int y0, int x1, int y1, unsigned c)
{
    for (int y = y0; y < y1; y++)
        for (int x = x0; x < x1; x++)
            if (mb == 1) model[y * mw + x] = (unsigned char)c; else ((unsigned short *)model)[y * mw + x] = (unsigned short)c;
}
static void m_copy(int dx, int dy, int sx, int sy, int cw, int ch)      /* within the model, memmove-safe */
{
    static unsigned char tmp[1024 * 2 * 128];
    for (int y = 0; y < ch; y++)
        for (int i = 0; i < cw * mb; i++) tmp[y * cw * mb + i] = model[((sy + y) * mw + sx) * mb + i];
    for (int y = 0; y < ch; y++)
        for (int i = 0; i < cw * mb; i++) model[((dy + y) * mw + dx) * mb + i] = tmp[y * cw * mb + i];
}
static unsigned pat(int x, int y) { return (unsigned)(x * 7 + y * 13 + 5); }
static HRESULT bltfill(LPDIRECTDRAWSURFACE s, int x0, int y0, int x1, int y1, unsigned c)
{
    DDBLTFX fx;
    for (unsigned i = 0; i < sizeof fx; i++) ((char *)&fx)[i] = 0;
    fx.dwSize = sizeof fx; fx.dwFillColor = c;
    RECT r = { x0, y0, x1, y1 };
    return IDirectDrawSurface_Blt(s, &r, 0, 0, DDBLT_COLORFILL | DDBLT_WAIT, &fx);
}
static HRESULT bltcopy(LPDIRECTDRAWSURFACE d, int dx, int dy, LPDIRECTDRAWSURFACE s, int sx, int sy, int cw, int ch)
{
    RECT rd = { dx, dy, dx + cw, dy + ch }, rs = { sx, sy, sx + cw, sy + ch };
    return IDirectDrawSurface_Blt(d, &rd, s, &rs, DDBLT_WAIT, 0);
}
static void blttest(LPDIRECTDRAW dd, LPDIRECTDRAWSURFACE bs, int w, int h, int bpp)
{
    unsigned mask = bpp == 8 ? 0xFF : 0xFFFF;
    mb = bpp / 8; mw = w; mh = h;
    model = VirtualAlloc(0, w * h * mb, MEM_COMMIT, PAGE_READWRITE);
    if (!model) return;
    DDCAPS hc, he;
    for (unsigned i = 0; i < sizeof hc; i++) ((char *)&hc)[i] = ((char *)&he)[i] = 0;
    hc.dwSize = he.dwSize = sizeof hc;
    IDirectDraw_GetCaps(dd, &hc, &he);
    logv("BLT caps (BLT 40h, COLORFILL 4000000h)", 0, 0, 0, hc.dwCaps);
    DDSURFACEDESC sd;
    for (unsigned i = 0; i < sizeof sd; i++) ((char *)&sd)[i] = 0;
    sd.dwSize = sizeof sd; sd.dwFlags = DDSD_CAPS | DDSD_WIDTH | DDSD_HEIGHT; sd.dwWidth = 128; sd.dwHeight = 64;
    sd.ddsCaps.dwCaps = DDSCAPS_OFFSCREENPLAIN | DDSCAPS_VIDEOMEMORY;
    LPDIRECTDRAWSURFACE os = 0;
    HRESULT r = IDirectDraw_CreateSurface(dd, &sd, &os, 0), bad = 0;
    logv("BLT offscreen 128x64 in video memory", 0, 0, 0, (unsigned)r);
    if (r) { VirtualFree(model, 0, MEM_RELEASE); return; }
    /* the offscreen surface: a pattern through Lock */
    for (unsigned i = 0; i < sizeof sd; i++) ((char *)&sd)[i] = 0;
    sd.dwSize = sizeof sd;
    if (!IDirectDrawSurface_Lock(os, 0, &sd, DDLOCK_WAIT, 0)) {
        for (int y = 0; y < 64; y++)
            for (int x = 0; x < 128; x++)
                if (mb == 1) ((unsigned char *)sd.lpSurface)[y * sd.lPitch + x] = (unsigned char)pat(x, y);
                else ((unsigned short *)((char *)sd.lpSurface + y * sd.lPitch))[x] = (unsigned short)pat(x, y);
        IDirectDrawSurface_Unlock(os, 0);
    }
    unsigned c0 = 0x1234 & mask, c1 = 0xA5C3 & mask;
    if ((r = bltfill(bs, 0, 0, w, h, c0))) bad++;
    m_fill(0, 0, w, h, c0);
    logv("BLT fill whole", w, h, 0, (unsigned)r);
    if ((r = bltcopy(bs, 20, 30, os, 0, 0, 128, 64))) bad++;
    for (int y = 0; y < 64; y++) for (int x = 0; x < 128; x++) m_fill(20 + x, 30 + y, 21 + x, 31 + y, pat(x, y) & mask);
    logv("BLT copy offscreen -> back", 128, 64, 0, (unsigned)r);
    if ((r = bltfill(bs, 200, 100, 261, 141, c1))) bad++;
    m_fill(200, 100, 261, 141, c1);
    logv("BLT fill 61x41", 61, 41, 0, (unsigned)r);
    if ((r = bltcopy(bs, 25, 33, bs, 20, 30, 128, 64))) bad++;           /* overlapping: down / right */
    m_copy(25, 33, 20, 30, 128, 64);
    logv("BLT copy overlapping +5,+3", 128, 64, 0, (unsigned)r);
    if ((r = bltcopy(bs, 21, 31, bs, 25, 33, 131, 67))) bad++;           /* overlapping: up / left, odd width */
    m_copy(21, 31, 25, 33, 131, 67);
    logv("BLT copy overlapping -4,-2", 131, 67, 0, (unsigned)r);
    /* compare (Lock waits for the blitter) */
    for (unsigned i = 0; i < sizeof sd; i++) ((char *)&sd)[i] = 0;
    sd.dwSize = sizeof sd;
    int diff = 0, fx = -1, fy = -1;
    r = IDirectDrawSurface_Lock(bs, 0, &sd, DDLOCK_WAIT, 0);
    if (!r) {
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
                unsigned v = mb == 1 ? ((unsigned char *)sd.lpSurface)[y * sd.lPitch + x]
                                     : ((unsigned short *)((char *)sd.lpSurface + y * sd.lPitch))[x];
                unsigned m = mb == 1 ? model[y * w + x] : ((unsigned short *)model)[y * w + x];
                if (v != m) { if (!diff) { fx = x; fy = y; } diff++; }
            }
        IDirectDrawSurface_Unlock(bs, 0);
    } else bad++;
    logv("BLT compare: pixels differing, first at", diff, fx, fy, (unsigned)r);
    out(bad || diff ? "MODESW: BLT FAIL\r\n" : "MODESW: BLT PASS\r\n");
    IDirectDrawSurface_Release(os);
    VirtualFree(model, 0, MEM_RELEASE);
}

static LRESULT CALLBACK wproc(HWND hw, UINT m, WPARAM wp, LPARAM lp)
{
    return DefWindowProcA(hw, m, wp, lp);
}

static void ddtest(HWND hw, int w, int h, int bpp)
{
    LPDIRECTDRAW dd = 0;
    HRESULT r = DirectDrawCreate(0, &dd, 0);
    logv("DirectDrawCreate", 0, 0, 0, (unsigned)r);
    if (r) return;
    r = IDirectDraw_SetCooperativeLevel(dd, hw, DDSCL_EXCLUSIVE | DDSCL_FULLSCREEN);
    logv("SetCooperativeLevel", 0, 0, 0, (unsigned)r);
    pump();
    r = IDirectDraw_SetDisplayMode(dd, w, h, bpp);
    logv("SetDisplayMode", w, h, bpp, (unsigned)r);
    int cw, ch, cb = cur(&cw, &ch);
    logv("  now", cw, ch, cb, 0);
    DDSURFACEDESC sd;
    for (unsigned i = 0; i < sizeof sd; i++) ((char *)&sd)[i] = 0;
    sd.dwSize = sizeof sd; sd.dwFlags = DDSD_CAPS | DDSD_BACKBUFFERCOUNT; sd.dwBackBufferCount = 1;
    sd.ddsCaps.dwCaps = DDSCAPS_PRIMARYSURFACE | DDSCAPS_FLIP | DDSCAPS_COMPLEX;
    LPDIRECTDRAWSURFACE ps = 0, bs = 0;
    r = IDirectDraw_CreateSurface(dd, &sd, &ps, 0);
    logv("CreateSurface primary+back", 0, 0, 0, (unsigned)r);
    if (!r) {
        DDSCAPS bc; bc.dwCaps = DDSCAPS_BACKBUFFER;
        r = IDirectDrawSurface_GetAttachedSurface(ps, &bc, &bs);
        logv("GetAttachedSurface back", 0, 0, 0, (unsigned)r);
        IDirectDrawSurface_GetCaps(ps, &bc);
        logv("primary caps (VIDEOMEMORY 4000h)", 0, 0, 0, bc.dwCaps);
        if (bpp == 8) {
            PALETTEENTRY pe[256];
            for (int i = 0; i < 256; i++) { pe[i].peRed = i; pe[i].peGreen = 255 - i; pe[i].peBlue = i / 2; pe[i].peFlags = 0; }
            LPDIRECTDRAWPALETTE pal = 0;
            r = IDirectDraw_CreatePalette(dd, DDPCAPS_8BIT | DDPCAPS_ALLOW256, pe, &pal, 0);
            logv("CreatePalette", 0, 0, 0, (unsigned)r);
            if (!r) { r = IDirectDrawSurface_SetPalette(ps, pal); logv("SetPalette", 0, 0, 0, (unsigned)r); }
        }
        for (int f = 0; f < 2 && bs; f++) {     /* each buffer: vertical bars through Lock */
            for (unsigned i = 0; i < sizeof sd; i++) ((char *)&sd)[i] = 0;
            sd.dwSize = sizeof sd;
            r = IDirectDrawSurface_Lock(bs, 0, &sd, DDLOCK_WAIT, 0);
            logv("Lock back (pitch)", sd.dwWidth, sd.dwHeight, sd.lPitch, (unsigned)r);
            if (!r) {
                unsigned char *p = sd.lpSurface;
                for (unsigned y = 0; y < sd.dwHeight; y++)
                    for (int x = 0; x < sd.lPitch; x++) p[y * sd.lPitch + x] = (unsigned char)((x / 16 + f * 7) * 17);
                IDirectDrawSurface_Unlock(bs, 0);
                logv("  surface address", 0, 0, 0, (unsigned)(unsigned long)sd.lpSurface);
            }
            r = IDirectDrawSurface_Flip(ps, 0, DDFLIP_WAIT);
            logv("Flip", 0, 0, 0, (unsigned)r);
        }
        DWORD t0 = GetTickCount();
        int bad = 0;
        for (int f = 0; f < 60; f++) {
            if (IDirectDrawSurface_Flip(ps, 0, DDFLIP_WAIT)) bad++;
            IDirectDraw_WaitForVerticalBlank(dd, DDWAITVB_BLOCKBEGIN, 0);
        }
        logv("60 flips: ms, failed", GetTickCount() - t0, bad, 0, 0);
        if (bs) blttest(dd, bs, w, h, bpp);
        if (bs) IDirectDrawSurface_Release(bs);
        IDirectDrawSurface_Release(ps);
    }
    Sleep(1500);
    r = IDirectDraw_RestoreDisplayMode(dd);
    logv("RestoreDisplayMode", 0, 0, 0, (unsigned)r);
    IDirectDraw_Release(dd);
    cb = cur(&cw, &ch);
    logv("  now", cw, ch, cb, 0);
    Sleep(1500);
}

void start(void)
{
    logf = CreateFileA("C:\\MODESW.LOG", GENERIC_WRITE, 0, 0, CREATE_ALWAYS, 0, 0);
    int w, h, b = cur(&w, &h);
    logv("start", w, h, b, 0);
    DEVMODEA dm; dm.dmSize = sizeof dm; dm.dmDriverExtra = 0;
    for (DWORD i = 0; EnumDisplaySettingsA(0, i, &dm); i++)
        logv("mode", dm.dmPelsWidth, dm.dmPelsHeight, dm.dmBitsPerPel, i);
    cds(640, 480, 8);
    cds(640, 480, 16);
    cds(800, 600, 8);
    cds(w, h, b);
    cdsf(640, 480, 8, 0x80000000 | CDS_TEST);
    cdsf(640, 480, 8, 0x80000000);
    cdsf(w, h, b, 0x80000000);
    WNDCLASSA wc;
    for (unsigned i = 0; i < sizeof wc; i++) ((char *)&wc)[i] = 0;
    wc.lpfnWndProc = wproc; wc.hInstance = GetModuleHandleA(0); wc.lpszClassName = "modesw";
    RegisterClassA(&wc);
    HWND hw = CreateWindowExA(WS_EX_TOPMOST, "modesw", "modesw", WS_POPUP | WS_VISIBLE, 0, 0, 64, 64, 0, 0,
                              wc.hInstance, 0);
    ddtest(hw, 640, 480, 8);
    ddtest(hw, 640, 480, 16);
    ddtest(hw, 800, 600, 8);
    DestroyWindow(hw);
    out("MODESW: done\r\n");
    CloseHandle(logf);
    ExitProcess(0);
}
