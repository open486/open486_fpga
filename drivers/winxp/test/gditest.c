// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// GDITEST.EXE: checks a Windows 2000 / XP display driver against GDI's own software drawing (spec 4.2).
// Each test draws the same operations on the screen (through the driver) and into a memory DIB of the screen's
// format (drawn by GDI's software engine), reads the screen back and compares every pixel.
//
//   GDITEST modes                 list the display modes (EnumDisplaySettings) and the current one
//   GDITEST palette               8 bpp: the system palette, the stock default palette, the static colours
//   GDITEST defpal                one line: DEFPAL and the stock default palette's 20 colours (for checkpat.py)
//   GDITEST setmode W H BPP       change the mode (and the registry); prints the result and the new mode
//   GDITEST run SEED SECONDS [N]  random operations for SECONDS (N per check, default 50); PASS / FAIL lines
//   GDITEST pattern SECONDS       a fixed picture for SECONDS, for a host-side check of what is on the
//                                 screen (test/checkpat.py against a QEMU screendump)
//   GDITEST stats                 the driver's acceleration counters (our driver's private escape)
//   GDITEST cursor                hardware cursor: mono and colour shapes at several positions, checked against
//                                 the cursor registers the driver programmed (its register shadow, by escape)
// With our driver, "run" also checks that the accelerated paths were taken and the blitter stayed on.
// Output: stdout. Exit code 0 = PASS, 1 = FAIL, 2 = usage / setup error.
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "arty.h"

static int W, H, BPP;
static HWND hwnd;
static unsigned long rs = 1;

static unsigned rnd(unsigned n)
{
    rs = rs * 1103515245UL + 12345UL;
    return n ? (unsigned)((rs >> 8) % n) : 0;
}

// the 20 static colours of Windows 95 / NT 4 (the first DIB fill uses entry 7, grey, the same everywhere)
static const COLORREF statics[20] = {
    RGB(0, 0, 0), RGB(0x80, 0, 0), RGB(0, 0x80, 0), RGB(0x80, 0x80, 0), RGB(0, 0, 0x80), RGB(0x80, 0, 0x80),
    RGB(0, 0x80, 0x80), RGB(0xC0, 0xC0, 0xC0), RGB(0xC0, 0xDC, 0xC0), RGB(0xA6, 0xCA, 0xF0), RGB(0xFF, 0xFB, 0xF0),
    RGB(0xA0, 0xA0, 0xA4), RGB(0x80, 0x80, 0x80), RGB(0xFF, 0, 0), RGB(0, 0xFF, 0), RGB(0xFF, 0xFF, 0),
    RGB(0, 0, 0xFF), RGB(0xFF, 0, 0xFF), RGB(0, 0xFF, 0xFF), RGB(0xFF, 0xFF, 0xFF),
};

// the 20 colours of the stock default palette, as this Windows has them (XP replaces the four changeable ones,
// 8, 9, 246, 247 in the system palette, with its theme colours); in 8 bpp only these are drawn
static COLORREF defpal[20];

static void load_defpal(void)
{
    PALETTEENTRY pe[20];
    int i, n = GetPaletteEntries((HPALETTE)GetStockObject(DEFAULT_PALETTE), 0, 20, pe);
    for (i = 0; i < 20; i++) defpal[i] = i < n ? RGB(pe[i].peRed, pe[i].peGreen, pe[i].peBlue) : statics[i];
}

static COLORREF rcolor(void)
{
    if (BPP == 8) return defpal[rnd(20)];
    return RGB(rnd(256), rnd(256), rnd(256));
}

static void pump(void)
{
    MSG m;
    while (PeekMessageA(&m, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&m); DispatchMessageA(&m); }
}

static LRESULT CALLBACK wndproc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_PAINT) { PAINTSTRUCT ps; BeginPaint(h, &ps); EndPaint(h, &ps); return 0; }
    if (msg == WM_ERASEBKGND) return 1;
    return DefWindowProcA(h, msg, wp, lp);
}

static int make_window(void)
{
    WNDCLASSA wc;
    memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "gditest";
    wc.hCursor = NULL;
    RegisterClassA(&wc);
    hwnd = CreateWindowExA(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, "gditest", "gditest", WS_POPUP | WS_VISIBLE,
                           0, 0, W, H, NULL, NULL, wc.hInstance, NULL);
    if (!hwnd) return 0;
    SetCursorPos(W - 1, H - 1);
    ShowCursor(FALSE);
    UpdateWindow(hwnd);
    pump();
    Sleep(300);
    pump();
    return 1;
}

static void screen_size(void)
{
    HDC dc = GetDC(NULL);
    W = GetDeviceCaps(dc, HORZRES);
    H = GetDeviceCaps(dc, VERTRES);
    BPP = GetDeviceCaps(dc, BITSPIXEL) * GetDeviceCaps(dc, PLANES);
    ReleaseDC(NULL, dc);
    load_defpal();
}

// a DIB section in the screen's format (16 bpp 5:6:5 or 8 bpp with the system palette), or 32 bpp
static HBITMAP make_dib(HDC ref, int bpp, void **bits)
{
    struct { BITMAPINFOHEADER h; DWORD c[256]; } bi;
    memset(&bi, 0, sizeof(bi));
    bi.h.biSize = sizeof(bi.h);
    bi.h.biWidth = W;
    bi.h.biHeight = -H;
    bi.h.biPlanes = 1;
    bi.h.biBitCount = (WORD)bpp;
    if (bpp == 16) {
        bi.h.biCompression = BI_BITFIELDS;
        bi.c[0] = 0xF800; bi.c[1] = 0x07E0; bi.c[2] = 0x001F;
    } else if (bpp == 8) {
        PALETTEENTRY pe[256];
        int i;
        GetSystemPaletteEntries(ref, 0, 256, pe);
        for (i = 0; i < 256; i++) bi.c[i] = (pe[i].peRed << 16) | (pe[i].peGreen << 8) | pe[i].peBlue;
        bi.h.biClrUsed = 256;
    }
    return CreateDIBSection(ref, (BITMAPINFO *)&bi, DIB_RGB_COLORS, bits, NULL, 0);
}

// ---------------------------------------------------------------- drawing operations (applied to both DCs)
static const char *fonts[] = { "Arial", "Courier New", "MS Sans Serif", "Times New Roman", "Tahoma", "System" };

static void random_rect(RECT *r)
{
    r->left = rnd(W + 40) - 20;
    r->top = rnd(H + 40) - 20;
    switch (rnd(4)) {
    case 0: r->right = r->left + 1 + rnd(3); r->bottom = r->top + 1 + rnd(200); break;   // thin
    case 1: r->right = r->left + 1 + rnd(200); r->bottom = r->top + 1 + rnd(3); break;
    case 2: r->right = r->left + 1 + rnd(W); r->bottom = r->top + 1 + rnd(H); break;     // large
    default: r->right = r->left + 1 + rnd(120); r->bottom = r->top + 1 + rnd(120); break;
    }
}

typedef struct {
    int op;
    RECT r;
    COLORREF c1, c2;
    int x, y, a, b, flags, dx, dy;
    char text[48];
    int font, size, weight, italic;
    int rgn;                        // a clip region for this operation
    RECT rr[4];
} OP;

static void make_op(OP *o)
{
    int i, n;
    memset(o, 0, sizeof(*o));
    o->op = rnd(9);
    random_rect(&o->r);
    o->a = rnd(5);
    o->c1 = rcolor();
    o->c2 = rcolor();
    o->x = rnd(W + 40) - 20;
    o->y = rnd(H + 40) - 20;
    o->b = rnd(6);
    o->flags = rnd(4);
    if (o->op == 3) { o->dx = (int)rnd(2 * W) - W; o->dy = (int)rnd(2 * H) - H; }
    else { o->dx = (int)rnd(81) - 40; o->dy = (int)rnd(81) - 40; }
    n = 1 + rnd(46);
    for (i = 0; i < n; i++) o->text[i] = (char)(' ' + 1 + rnd(94));
    o->text[n] = 0;
    o->font = rnd(sizeof(fonts) / sizeof(fonts[0]));
    o->size = 6 + rnd(40);
    o->weight = rnd(2) ? FW_BOLD : FW_NORMAL;
    o->italic = rnd(3) == 0;
    o->rgn = rnd(4) == 0;
    for (i = 0; i < 4; i++) random_rect(&o->rr[i]);
    // 8 bpp: only operations whose result does not depend on palette-index arithmetic. XOR / invert work on
    // indices, and a colour can sit at two indices of the system palette, which GDI may pick differently for the
    // screen and for the DIB; stretching a compatible bitmap translates through different palettes. Microsoft's
    // own Cirrus driver fails the unrestricted test at 8 bpp the same way (spec 4.2), so these are left out.
    if (BPP == 8) {
        if (o->op == 6 || o->op == 7) o->op = 0;
        if (o->op == 1 && o->a >= 3) o->a = 2;
        if ((o->op == 2 || o->op == 3) && o->a == 4) o->a = 0;
    }
}

static void do_op(HDC dc, const OP *o)
{
    HRGN rgn = NULL;
    if (o->rgn) {
        int i;
        rgn = CreateRectRgnIndirect(&o->rr[0]);
        for (i = 1; i < 4; i++) {
            HRGN t = CreateRectRgnIndirect(&o->rr[i]);
            CombineRgn(rgn, rgn, t, i == 2 ? RGN_XOR : RGN_OR);
            DeleteObject(t);
        }
        SelectClipRgn(dc, rgn);
    }
    switch (o->op) {
    case 0: {                                           // solid fill
        HBRUSH b = CreateSolidBrush(o->c1);
        FillRect(dc, &o->r, b);
        DeleteObject(b);
        break;
    }
    case 1: {                                           // PatBlt with the ROPs a driver may see
        static const DWORD rops[5] = { BLACKNESS, WHITENESS, PATCOPY, DSTINVERT, PATINVERT };
        HBRUSH b = o->flags & 1 ? CreateHatchBrush(o->b, o->c1) : CreateSolidBrush(o->c1);
        HGDIOBJ old = SelectObject(dc, b);
        PatBlt(dc, o->r.left, o->r.top, o->r.right - o->r.left, o->r.bottom - o->r.top, rops[o->a]);
        SelectObject(dc, old);
        DeleteObject(b);
        break;
    }
    case 2:                                             // screen-to-screen copy: small moves (overlapping)
    case 3:                                             // and anywhere
        BitBlt(dc, o->r.left + o->dx, o->r.top + o->dy, o->r.right - o->r.left, o->r.bottom - o->r.top, dc,
               o->r.left, o->r.top, o->a == 4 ? SRCINVERT : SRCCOPY);
        break;
    case 4: {                                           // text
        // half the strings without font smoothing (1 bpp glyphs: the blitter's text path); underline and
        // strike-out are the driver's "extra" rectangles
        HFONT f = CreateFontA(o->size, 0, 0, 0, o->weight, o->italic, o->flags & 2, o->b & 1, ANSI_CHARSET,
                              OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                              o->b & 2 ? NONANTIALIASED_QUALITY : DEFAULT_QUALITY, DEFAULT_PITCH, fonts[o->font]);
        HGDIOBJ old = SelectObject(dc, f);
        SetTextColor(dc, o->c1);
        SetBkColor(dc, o->c2);
        SetBkMode(dc, o->flags & 1 ? OPAQUE : TRANSPARENT);
        ExtTextOutA(dc, o->x, o->y, (o->a & 1 ? ETO_OPAQUE : 0) | (o->a & 2 ? ETO_CLIPPED : 0), &o->r, o->text,
                    (UINT)strlen(o->text), NULL);
        SelectObject(dc, old);
        DeleteObject(f);
        break;
    }
    case 5: {                                           // shapes with pens and brushes
        HPEN p = CreatePen(o->b % 5, o->a == 4 ? 3 : 1, o->c1);
        HBRUSH b = CreateSolidBrush(o->c2);
        HGDIOBJ op = SelectObject(dc, p), ob = SelectObject(dc, b);
        if (o->flags & 1) Ellipse(dc, o->r.left, o->r.top, o->r.right, o->r.bottom);
        else Rectangle(dc, o->r.left, o->r.top, o->r.right, o->r.bottom);
        MoveToEx(dc, o->x, o->y, NULL);
        LineTo(dc, o->r.right, o->r.bottom);
        SelectObject(dc, op); SelectObject(dc, ob);
        DeleteObject(p); DeleteObject(b);
        break;
    }
    case 6:                                             // invert
        InvertRect(dc, &o->r);
        break;
    case 7: {                                           // stretch a small pattern (memory -> screen)
        HDC m = CreateCompatibleDC(dc);
        HBITMAP bm = CreateCompatibleBitmap(dc, 16, 16);
        HGDIOBJ old = SelectObject(m, bm);
        int i;
        for (i = 0; i < 16; i++) {
            HBRUSH b = CreateSolidBrush(i & 1 ? o->c1 : o->c2);
            RECT q = { i, 0, i + 1, 16 };
            FillRect(m, &q, b);
            DeleteObject(b);
        }
        StretchBlt(dc, o->r.left, o->r.top, o->r.right - o->r.left, o->r.bottom - o->r.top, m, 0, 0, 16, 16,
                   SRCCOPY);
        SelectObject(m, old);
        DeleteObject(bm);
        DeleteDC(m);
        break;
    }
    default: {                                          // a frame of 1-pixel lines
        HBRUSH b = CreateSolidBrush(o->c1);
        FrameRect(dc, &o->r, b);
        DeleteObject(b);
        break;
    }
    }
    if (rgn) { SelectClipRgn(dc, NULL); DeleteObject(rgn); }
}

// ---------------------------------------------------------------- compare
static HDC m32a, m32b;
static DWORD *b32a, *b32b;

// screen and reference, both converted by GDI to 32 bpp, compared; returns the number of different pixels
static long compare(HDC scr, HDC ref, int *fx, int *fy)
{
    long n = 0, i;
    GdiFlush();
    BitBlt(m32a, 0, 0, W, H, scr, 0, 0, SRCCOPY);
    BitBlt(m32b, 0, 0, W, H, ref, 0, 0, SRCCOPY);
    GdiFlush();
    *fx = *fy = -1;
    for (i = 0; i < (long)W * H; i++)
        if ((b32a[i] & 0xFFFFFF) != (b32b[i] & 0xFFFFFF)) {
            if (!n) { *fx = (int)(i % W); *fy = (int)(i / W); }
            n++;
        }
    return n;
}

// ---------------------------------------------------------------- the driver's counters (private escape)
static int get_stats(ARTY_STATS *st)
{
    HDC dc = GetDC(NULL);
    ULONG q = ARTY_ESC_STATS;
    int ok = ExtEscape(dc, QUERYESCSUPPORT, sizeof(q), (LPCSTR)&q, 0, NULL) > 0 &&
             ExtEscape(dc, (int)ARTY_ESC_STATS, 0, NULL, sizeof(*st), (LPSTR)st) > 0;
    ReleaseDC(NULL, dc);
    return ok;
}

static void reset_stats(void)
{
    HDC dc = GetDC(NULL);
    ExtEscape(dc, (int)ARTY_ESC_RESET, 0, NULL, 0, NULL);
    ReleaseDC(NULL, dc);
}

static void print_stats(const ARTY_STATS *st)
{
    printf("gditest: accel %lX%s%s id %08lX; fills %lu (%lu rects) copies %lu (%lu rects) punts %lu/%lu; "
           "pointer hw %lu declined %lu moves %lu; text %lu (%lu rects) punts %lu\n", st->AccelMask, st->Soft ? " soft" : "",
           st->Dead ? " DEAD" : "", st->BlitterId, st->Fills, st->FillRects, st->Copies, st->CopyRects, st->PuntBitBlt,
           st->PuntCopyBits, st->PtrHw, st->PtrDeclined, st->PtrMoves, st->Texts, st->TextRects, st->PuntTextOut);
}

static int cmd_stats(void)
{
    ARTY_STATS st;
    if (!get_stats(&st)) { printf("gditest: no stats (not our driver)\n"); return 2; }
    print_stats(&st);
    return 0;
}

static int cmd_run(unsigned long seed, int secs, int per)
{
    ARTY_STATS st0, st;
    int have_stats;
    HDC scr, ref;
    HBITMAP rb, ba, bb;
    void *rbits;
    DWORD t0;
    long checks = 0, fails = 0, ops = 0, d;
    int fx, fy, i, k;
    HBRUSH grey;
    RECT all;
    OP o;

    rs = seed;
    have_stats = get_stats(&st0);
    if (have_stats) reset_stats();
    if (!make_window()) { printf("gditest: no window\n"); return 2; }
    scr = GetDC(hwnd);
    ref = CreateCompatibleDC(scr);
    rb = make_dib(scr, BPP, &rbits);
    m32a = CreateCompatibleDC(scr); m32b = CreateCompatibleDC(scr);
    ba = make_dib(scr, 32, (void **)&b32a); bb = make_dib(scr, 32, (void **)&b32b);
    if (!rb || !ba || !bb) { printf("gditest: no DIB\n"); return 2; }
    SelectObject(ref, rb); SelectObject(m32a, ba); SelectObject(m32b, bb);

    // the same start: grey everywhere
    SetRect(&all, 0, 0, W, H);
    grey = CreateSolidBrush(statics[7]);
    FillRect(scr, &all, grey); FillRect(ref, &all, grey);
    DeleteObject(grey);
    d = compare(scr, ref, &fx, &fy);
    printf("gditest: %dx%dx%d seed %lu start %s\n", W, H, BPP, seed, d ? "DIFFERENT" : "same");
    if (d) fails++;

    t0 = GetTickCount();
    for (k = 0; (int)(GetTickCount() - t0) < secs * 1000; k++) {
        unsigned long batch_seed = rs;
        for (i = 0; i < per; i++) {
            make_op(&o);
            do_op(scr, &o);
            do_op(ref, &o);
            ops++;
        }
        d = compare(scr, ref, &fx, &fy);
        checks++;
        if (d) {
            fails++;
            printf("FAIL batch %d (state %lu): %ld pixels differ, first at %d,%d; last op %d a %d b %d flags %d rgn %d\n",
                   k, batch_seed, d, fx, fy, o.op, o.a, o.b, o.flags, o.rgn);
            if (fails >= 5) break;
            BitBlt(ref, 0, 0, W, H, scr, 0, 0, SRCCOPY);       // go on from the screen's state
        }
        pump();
    }
    printf("gditest: %ld operations, %ld checks, %ld failed: %s\n", ops, checks, fails, fails ? "FAIL" : "PASS");
    // our driver: the accelerated paths must have been taken, and the blitter must still be on
    if (have_stats && get_stats(&st)) {
        int bad = 0;
        print_stats(&st);
        if (st.Dead) { printf("gditest: accel FAIL: the blitter was turned off\n"); bad = 1; }
        if ((st0.AccelMask & ACCEL_FILL) && !st.FillRects) { printf("gditest: accel FAIL: no fills\n"); bad = 1; }
        if ((st0.AccelMask & ACCEL_COPY) && !st.CopyRects) { printf("gditest: accel FAIL: no copies\n"); bad = 1; }
        if ((st0.AccelMask & ACCEL_TEXT) && !st.TextRects) { printf("gditest: accel FAIL: no text\n"); bad = 1; }
        if (!bad) printf("gditest: accel %s\n", st0.AccelMask & (ACCEL_FILL | ACCEL_COPY | ACCEL_TEXT) ? "PASS" : "off");
        if (bad) fails++;
    }
    ReleaseDC(hwnd, scr);
    DestroyWindow(hwnd);
    return fails ? 1 : 0;
}

// ---------------------------------------------------------------- the fixed picture for the host check
// 16 bpp: pixel (x, y) = R x*31/(W-1), G y*63/(H-1), B (x ^ y) & 31; a white border and a white diagonal.
// 8 bpp: the 20 colours of the default palette as vertical bars (GDITEST defpal prints them), the same border
// and diagonal in white.
// test/checkpat.py computes the same picture.
static int cmd_pattern(int secs)
{
    struct { BITMAPINFOHEADER h; DWORD c[256]; } bi;
    void *bits;
    int x, y, i;
    HDC scr;
    if (!make_window()) return 2;
    memset(&bi, 0, sizeof(bi));
    bi.h.biSize = sizeof(bi.h);
    bi.h.biWidth = W;
    bi.h.biHeight = -H;
    bi.h.biPlanes = 1;
    bi.h.biBitCount = (WORD)BPP;
    bits = malloc((size_t)W * H * 2);
    if (!bits) return 2;
    if (BPP == 16) {
        WORD *p = bits;
        bi.h.biCompression = BI_BITFIELDS;
        bi.c[0] = 0xF800; bi.c[1] = 0x07E0; bi.c[2] = 0x001F;
        for (y = 0; y < H; y++)
            for (x = 0; x < W; x++) {
                int edge = x == 0 || y == 0 || x == W - 1 || y == H - 1 || x * (H - 1) / (W - 1) == y;
                p[y * W + x] = edge ? 0xFFFF : (WORD)(((x * 31 / (W - 1)) << 11) | ((y * 63 / (H - 1)) << 5) |
                                                       ((x ^ y) & 31));
            }
    } else {
        BYTE *p = bits;
        bi.h.biClrUsed = 20;
        for (i = 0; i < 20; i++)
            bi.c[i] = (GetRValue(defpal[i]) << 16) | (GetGValue(defpal[i]) << 8) | GetBValue(defpal[i]);
        for (y = 0; y < H; y++)
            for (x = 0; x < W; x++) {
                int edge = x == 0 || y == 0 || x == W - 1 || y == H - 1 || x * (H - 1) / (W - 1) == y;
                p[y * W + x] = edge ? 19 : (BYTE)(x * 20 / W);
            }
    }
    scr = GetDC(hwnd);
    SetDIBitsToDevice(scr, 0, 0, W, H, 0, 0, 0, H, bits, (BITMAPINFO *)&bi, DIB_RGB_COLORS);
    GdiFlush();
    ReleaseDC(hwnd, scr);
    printf("gditest: pattern %dx%dx%d shown\n", W, H, BPP);
    fflush(stdout);
    for (i = 0; i < secs * 10; i++) { Sleep(100); pump(); }
    DestroyWindow(hwnd);
    free(bits);
    return 0;
}

static int cmd_modes(void)
{
    DEVMODEA dm;
    DWORD i;
    char seen[64][24];
    int n = 0, j;
    memset(&dm, 0, sizeof(dm));
    dm.dmSize = sizeof(dm);
    for (i = 0; EnumDisplaySettingsA(NULL, i, &dm); i++) {
        char s[24];
        sprintf(s, "%lux%lux%lu", dm.dmPelsWidth, dm.dmPelsHeight, dm.dmBitsPerPel);
        for (j = 0; j < n && strcmp(seen[j], s); j++) { }
        if (j == n && n < 64) { strcpy(seen[n++], s); printf("mode %s @ %lu Hz\n", s, dm.dmDisplayFrequency); }
    }
    printf("gditest: %d modes; current %dx%dx%d\n", n, W, H, BPP);
    return 0;
}

// the palettes GDI uses at 8 bpp: the system palette (hardware), the stock default palette, and where the
// static colours land on the screen
static int cmd_palette(void)
{
    PALETTEENTRY sys[256], def[20];
    HDC dc = GetDC(NULL);
    int i, n;
    GetSystemPaletteEntries(dc, 0, 256, sys);
    n = GetPaletteEntries((HPALETTE)GetStockObject(DEFAULT_PALETTE), 0, 20, def);
    printf("gditest: %dx%dx%d, RASTERCAPS %08X, SIZEPALETTE %d, NUMRESERVED %d, stock default palette %d entries\n",
           W, H, BPP, GetDeviceCaps(dc, RASTERCAPS), GetDeviceCaps(dc, SIZEPALETTE), GetDeviceCaps(dc, NUMRESERVED), n);
    for (i = 0; i < 256; i++)
        if (i < 12 || i > 243)
            printf("sys %3d %02X%02X%02X\n", i, sys[i].peRed, sys[i].peGreen, sys[i].peBlue);
    for (i = 0; i < n; i++) printf("def %2d %02X%02X%02X\n", i, def[i].peRed, def[i].peGreen, def[i].peBlue);
    for (i = 0; i < 20; i++) {
        COLORREF c = GetNearestColor(dc, statics[i]);
        printf("static %2d %06lX -> nearest %06lX index %u\n", i, (unsigned long)statics[i], (unsigned long)c,
               GetNearestPaletteIndex((HPALETTE)GetStockObject(DEFAULT_PALETTE), statics[i]));
    }
    ReleaseDC(NULL, dc);
    return 0;
}

static int cmd_setmode(int w, int h, int bpp)
{
    DEVMODEA dm;
    LONG r;
    int ok;
    memset(&dm, 0, sizeof(dm));
    dm.dmSize = sizeof(dm);
    dm.dmPelsWidth = w;
    dm.dmPelsHeight = h;
    dm.dmBitsPerPel = bpp;
    dm.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL;
    r = ChangeDisplaySettingsA(&dm, CDS_UPDATEREGISTRY);
    Sleep(1000);
    screen_size();
    ok = r == DISP_CHANGE_SUCCESSFUL && W == w && H == h && BPP == bpp;
    printf("gditest: setmode %dx%dx%d -> %ld, now %dx%dx%d: %s\n", w, h, bpp, r, W, H, BPP, ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}

// ---------------------------------------------------------------- the hardware cursor
static HCURSOR cur_now;

static LRESULT CALLBACK curproc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_SETCURSOR) { SetCursor(cur_now); return TRUE; }
    return wndproc(h, msg, wp, lp);
}

// what the driver must have programmed: AND rows, colour codes, colours. Mono: code = XOR bit, colours 0 / FFFFFFh.
// Colour: per pixel the colour (RGB) of the colour bitmap must be the colour of its code.
typedef struct { DWORD andm[32], xorm[32]; COLORREF col[32][32]; int colour, hx, hy; } SHAPE;

static int check_shape(const SHAPE *sh, const ARTY_STATS *st)
{
    int y, x, bad = 0;
    for (y = 0; y < 32; y++) {
        if (st->CurImg[y] != sh->andm[y]) bad++;
        for (x = 0; x < 32; x++) {
            int code = ((st->CurImg[32 + y] >> (31 - x)) & 1) | (((st->CurImg[64 + y] >> (31 - x)) & 1) << 1);
            COLORREF want = sh->colour ? sh->col[y][x] : (((sh->xorm[y] >> (31 - x)) & 1) ? 0xFFFFFFUL : 0UL);
            COLORREF got = st->CurCol[code];         // 0xRRGGBB
            COLORREF want_rgb = sh->colour ? ((COLORREF)GetRValue(want) << 16) | ((COLORREF)GetGValue(want) << 8) | GetBValue(want) : want;
            if (got != want_rgb) bad++;
        }
    }
    return bad;
}

static int check_pos(const SHAPE *sh, const char *what)
{
    ARTY_STATS st;
    POINT pt;
    int i, fails = 0;
    static const int pts[5][2] = { { 50, 50 }, { 2, 1 }, { -1, -1 }, { 0, 0 }, { 300, 200 } };
    for (i = 0; i < 5; i++) {
        int x = pts[i][0] < 0 ? W - 1 : pts[i][0], y = pts[i][1] < 0 ? H - 1 : pts[i][1];
        DWORD want;
        SetCursorPos(x, y);
        Sleep(150); pump(); Sleep(50);
        GetCursorPos(&pt);
        if (!get_stats(&st)) return 1;
        want = ((DWORD)(WORD)(pt.y - sh->hy) << 16) | (WORD)(pt.x - sh->hx);
        if (!st.CurEnable || st.CurPos != want) {
            printf("FAIL %s at %ld,%ld: enable %lu pos %08lX, want %08lX\n", what, pt.x, pt.y, st.CurEnable,
                   st.CurPos, want);
            fails++;
        }
    }
    return fails;
}

static int cmd_cursor(void)
{
    ARTY_STATS st;
    WNDCLASSA wc;
    BYTE andb[128], xorb[128];
    SHAPE sh;
    HCURSOR mono, colr;
    int y, x, bad, fails = 0;
    if (!get_stats(&st)) { printf("gditest: no stats (not our driver)\n"); return 2; }
    if (!(st.AccelMask & ACCEL_CURSOR)) { printf("gditest: cursor: hardware cursor off: skipped\n"); return 0; }
    reset_stats();
    memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc = curproc;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "gdicur";
    RegisterClassA(&wc);
    hwnd = CreateWindowExA(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, "gdicur", "gdicur", WS_POPUP | WS_VISIBLE,
                           0, 0, W, H, NULL, NULL, wc.hInstance, NULL);
    if (!hwnd) { printf("gditest: no window\n"); return 2; }
    SetForegroundWindow(hwnd);

    // mono: random AND / XOR planes (fixed seed), hot spot 5, 9
    memset(&sh, 0, sizeof(sh));
    rs = 4242;
    for (y = 0; y < 32; y++) {
        sh.andm[y] = (rnd(65536) << 16) | rnd(65536);
        sh.xorm[y] = (rnd(65536) << 16) | rnd(65536);
        for (x = 0; x < 4; x++) { andb[4 * y + x] = (BYTE)(sh.andm[y] >> (24 - 8 * x)); xorb[4 * y + x] = (BYTE)(sh.xorm[y] >> (24 - 8 * x)); }
    }
    sh.hx = 5; sh.hy = 9;
    mono = CreateCursor(wc.hInstance, sh.hx, sh.hy, 32, 32, andb, xorb);
    cur_now = mono;
    SetCursorPos(W / 2, H / 2);
    SetCursor(mono);
    Sleep(200); pump();
    if (!get_stats(&st)) return 2;
    bad = check_shape(&sh, &st);
    if (bad) { printf("FAIL mono shape: %d differences\n", bad); fails++; }
    fails += check_pos(&sh, "mono");

    // colour: four colours (black where transparent and in one quarter; red, green, blue), hot spot 7, 3
    {
        HDC sdc = GetDC(NULL), m = CreateCompatibleDC(sdc), mm = CreateCompatibleDC(sdc);
        HBITMAP cb = CreateCompatibleBitmap(sdc, 32, 32), mb = CreateBitmap(32, 32, 1, 1, NULL);
        ICONINFO ii;
        static const COLORREF q[4] = { RGB(0, 0, 0), RGB(255, 0, 0), RGB(0, 255, 0), RGB(0, 0, 255) };
        SelectObject(m, cb); SelectObject(mm, mb);
        memset(&sh, 0, sizeof(sh));
        sh.colour = 1; sh.hx = 7; sh.hy = 3;
        for (y = 0; y < 32; y++) {
            sh.andm[y] = 0;
            for (x = 0; x < 32; x++) {
                int t = (x + y) % 7 == 0;                   // transparent diagonal stripes
                COLORREF c = t ? RGB(0, 0, 0) : q[(y / 16) * 2 + x / 16];
                if (t) sh.andm[y] |= 0x80000000UL >> x;
                sh.col[y][x] = c;
                SetPixel(m, x, y, c);
                SetPixel(mm, x, y, t ? RGB(255, 255, 255) : RGB(0, 0, 0));
            }
        }
        GdiFlush();
        ii.fIcon = FALSE; ii.xHotspot = sh.hx; ii.yHotspot = sh.hy; ii.hbmMask = mb; ii.hbmColor = cb;
        DeleteDC(m); DeleteDC(mm); ReleaseDC(NULL, sdc);
        colr = (HCURSOR)CreateIconIndirect(&ii);
        cur_now = colr;
        SetCursorPos(W / 2 + 1, H / 2);
        SetCursor(colr);
        Sleep(200); pump();
        if (!get_stats(&st)) return 2;
        if (st.PtrHw < 2) { printf("FAIL colour cursor not taken by the hardware (hw %lu declined %lu)\n", st.PtrHw, st.PtrDeclined); fails++; }
        else {
            bad = check_shape(&sh, &st);
            if (bad) { printf("FAIL colour shape: %d differences\n", bad); fails++; }
            fails += check_pos(&sh, "colour");
        }
    }

    // hidden: the cursor off
    ShowCursor(FALSE);
    Sleep(150); pump();
    get_stats(&st);
    if (st.CurEnable) { printf("FAIL hidden cursor still enabled\n"); fails++; }
    ShowCursor(TRUE);
    cur_now = LoadCursor(NULL, IDC_ARROW);
    SetCursor(cur_now);
    get_stats(&st);
    print_stats(&st);
    DestroyWindow(hwnd);
    printf("gditest: cursor %dx%dx%d: %d failed: %s\n", W, H, BPP, fails, fails ? "FAIL" : "PASS");
    return fails ? 1 : 0;
}

int main(int argc, char **argv)
{
    screen_size();
    if (argc >= 2 && !strcmp(argv[1], "modes")) return cmd_modes();
    if (argc >= 2 && !strcmp(argv[1], "palette")) return cmd_palette();
    if (argc >= 2 && !strcmp(argv[1], "defpal")) {
        int i;
        printf("DEFPAL");
        for (i = 0; i < 20; i++) printf(" %02X%02X%02X", GetRValue(defpal[i]), GetGValue(defpal[i]), GetBValue(defpal[i]));
        printf("\n");
        return 0;
    }
    if (argc >= 5 && !strcmp(argv[1], "setmode")) return cmd_setmode(atoi(argv[2]), atoi(argv[3]), atoi(argv[4]));
    if (argc >= 4 && !strcmp(argv[1], "run"))
        return cmd_run(strtoul(argv[2], NULL, 0), atoi(argv[3]), argc >= 5 ? atoi(argv[4]) : 50);
    if (argc >= 3 && !strcmp(argv[1], "pattern")) return cmd_pattern(atoi(argv[2]));
    if (argc >= 2 && !strcmp(argv[1], "stats")) return cmd_stats();
    if (argc >= 2 && !strcmp(argv[1], "cursor")) return cmd_cursor();
    printf("usage: GDITEST modes | setmode W H BPP | run SEED SECONDS [N] | pattern SECONDS\n");
    return 2;
}
