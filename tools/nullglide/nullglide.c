/* nullglide: a glide2x.dll without a Voodoo behind it (docs/NULLGLIDE.md). It accepts everything a game draws and draws
** nothing, so a timedemo shows the frame rate the CPU allows: the ceiling for any Voodoo card or FPGA copy.
**
**   NULLGLIDE=0  triangles are only counted (the absolute ceiling)
**   otherwise    each triangle also gets Glide's own CPU work for a Voodoo 1: sorting, area, culling, the gradients and
**                the register writes (into plain memory), and textures are copied. This is the realistic ceiling.
**
** Results: NULLGLID.TXT in the current directory. No C runtime, 486 instructions only, Windows 95 and later.
*/
#include <windows.h>

typedef unsigned int u32;
#define API __declspec(dllexport) __stdcall
#define TEXMEM 0x200000                         /* what a 4 MB Voodoo 1 has: 2 MB frame buffer, 2 MB texture */

static int full = 1;
static BYTE texmem[TEXMEM], lfb[0x400000];
static volatile float regs[64];                 /* the card's registers */

/* the state that decides which gradients a triangle needs */
static struct { int cc_rgb, cc_tex, ac_a, ac_tex, depth, fog, cull; } st = { 1, 0, 0, 0, 0, 0, 0 };
static int plist[12];                           /* vertex offsets (floats), -1 ends */

/* GrVertex, as floats: x y z r g b ooz a oow sow tow oow ... */
enum { X, Y, Z_, R, G, B, OOZ, A, OOW, SOW, TOW };

static void rebuild(void)
{
    int n = 0, tex = st.cc_tex || st.ac_tex;
    if (st.cc_rgb) { plist[n++] = R; plist[n++] = G; plist[n++] = B; }
    if (st.depth == 1 || st.depth == 3) plist[n++] = OOZ;       /* Z buffer */
    if (st.ac_a) plist[n++] = A;
    if (tex) { plist[n++] = SOW; plist[n++] = TOW; }
    if (tex || st.fog || st.depth == 2 || st.depth == 4) plist[n++] = OOW;
    plist[n] = -1;
}

/* ---- counters, one set per run of frames (a gap of 2 s, e.g. loading a level, starts the next) */
static struct { u32 frames, tris, culled, writes, texkb, texb, lfblocks, clears; double area; DWORD t0, t1; } c;
static int run;

static void out(HANDLE f, const char *s) { DWORD n; WriteFile(f, s, lstrlenA(s), &n, 0); }

static void report(void)
{
    char s[400]; HANDLE f; DWORD ms = c.t1 - c.t0; u32 fr = c.frames, px, us, lus, pus;
    if (fr >= 50 && ms) {
        f = CreateFileA("NULLGLID.TXT", GENERIC_WRITE, FILE_SHARE_READ, 0, OPEN_ALWAYS, 0, 0);
        if (f != INVALID_HANDLE_VALUE) {
            SetFilePointer(f, 0, 0, FILE_END);
            px = (u32)(c.area * 0.5 / fr);
            us = (u32)(ms * 1000.0 / fr);
            lus = (u32)((c.writes * 0.08 + (c.texkb * 1024.0 + c.texb) / 4 * 0.08) / fr);   /* 8 bytes a write at 100 MB/s */
            pus = px / 45;                                                                  /* 45 Mpixel/s */
            wsprintfA(s, "run %d, %s: %u frames in %u.%03u s = %u.%u fps\r\n", ++run, full ? "with triangle setup" : "counting only",
                      fr, ms / 1000, ms % 1000, (u32)(fr * 1000.0 / ms), (u32)(fr * 10000.0 / ms) % 10);
            out(f, s);
            wsprintfA(s, "  per frame: %u triangles (+ %u culled), %u register writes, %u texture bytes, %u pixels%s\r\n",
                      c.tris / fr, c.culled / fr, c.writes / fr, (u32)((c.texkb * 1024.0 + c.texb) / fr), px, full ? "" : " (not measured)");
            out(f, s);
            if (full) {
                wsprintfA(s, "  per frame: CPU %u us; estimates: link %u us (50 MHz, no bursts), Voodoo 1 fill %u us\r\n", us, lus, pus);
                out(f, s);
            }
            CloseHandle(f);
        }
    }
    ZeroMemory(&c, sizeof c);
}

/* the compiler may call these */
void *memset(void *d, int v, size_t n) { BYTE *p = d; while (n--) *p++ = (BYTE)v; return d; }
void *memcpy(void *d, const void *s, size_t n)
{
    void *r = d; size_t k = n >> 2;
    __asm__ __volatile__("cld; rep movsl; movl %3,%%ecx; rep movsb" : "+D"(d), "+S"(s), "+c"(k) : "r"(n & 3) : "memory");
    return r;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD why, LPVOID p)
{
    char s[8];
    if (why == DLL_PROCESS_ATTACH) {
        if (GetEnvironmentVariableA("NULLGLIDE", s, sizeof s) && s[0] == '0') full = 0;
        rebuild();
    } else if (why == DLL_PROCESS_DETACH) report();
    return TRUE;
}

/* ---- drawing */
static __inline__ int ybits(float f) { union { float f; int i; } u; u.f = f; return u.i < 0 ? u.i ^ 0x7fffffff : u.i; }

static void tri(const float *a, const float *b, const float *d)
{
    const float *fa = a, *fb = b, *fc = d;
    int ay, by, cy, cull = st.cull, i, n;
    const int *p;
    float dxAB, dxBC, dyAB, dyBC, ooa;
    union { float f; int i; } area;

    if (!full) { c.tris++; return; }
    ay = ybits(a[Y]); by = ybits(b[Y]); cy = ybits(d[Y]);       /* as Glide's _trisetup: sort by y */
    if (ay < by) {
        if (by > cy) {
            if (ay < cy) { fb = d; fc = b; cull ^= 1; }
            else { fa = d; fb = a; fc = b; }
        }
    } else if (by < cy) {
        if (ay < cy) { fa = b; fb = a; cull ^= 1; }
        else { fa = b; fb = d; fc = a; }
    } else { fa = d; fc = a; cull ^= 1; }

    dxAB = fa[X] - fb[X]; dxBC = fb[X] - fc[X];
    dyAB = fa[Y] - fb[Y]; dyBC = fb[Y] - fc[Y];
    area.f = dxAB * dyBC - dxBC * dyAB;
    if (!(area.i & 0x7fffffff)) return;
    if (st.cull && (area.i ^ (cull << 31)) >= 0) { c.culled++; return; }
    ooa = 1.0f / area.f;
    regs[0] = fa[X]; regs[1] = fa[Y]; regs[2] = fb[X]; regs[3] = fb[Y]; regs[4] = fc[X]; regs[5] = fc[Y];
    dxBC *= ooa; dyAB *= ooa; dxAB *= ooa; dyBC *= ooa;
    for (n = 6, p = plist; (i = *p) >= 0; p++, n += 3) {
        float pb = fb[i], pa = fa[i], ab = pa - pb, bc = pb - fc[i];
        regs[n] = pa;
        regs[n + 1] = ab * dyBC - bc * dyAB;
        regs[n + 2] = bc * dxAB - ab * dxBC;
    }
    regs[n] = area.f;
    c.writes += n + 1; c.tris++;
    c.area += area.f < 0 ? -area.f : area.f;
}

#define V(p, i) ((const float *)((const char *)(p) + (i) * 60))         /* sizeof(GrVertex) with 2 TMUs */
void API grDrawTriangle(const float *a, const float *b, const float *d) { tri(a, b, d); }
void API grAADrawTriangle(const float *a, const float *b, const float *d, int x, int y, int z) { tri(a, b, d); }
void API guDrawTriangleWithClip(const float *a, const float *b, const float *d) { tri(a, b, d); }
void API guAADrawTriangleWithClip(const float *a, const float *b, const float *d) { tri(a, b, d); }
void API guMPDrawTriangle(const float *a, const float *b, const float *d) { tri(a, b, d); }
static void fan(int n, const float *v) { int i; for (i = 1; i < n - 1; i++) tri(v, V(v, i), V(v, i + 1)); }
static void fani(int n, const int *l, const float *v) { int i; for (i = 1; i < n - 1; i++) tri(V(v, l[0]), V(v, l[i]), V(v, l[i + 1])); }
void API grDrawPolygonVertexList(int n, const float *v) { fan(n, v); }
void API grDrawPlanarPolygonVertexList(int n, const float *v) { fan(n, v); }
void API grAADrawPolygonVertexList(int n, const float *v) { fan(n, v); }
void API guDrawPolygonVertexListWithClip(int n, const float *v) { fan(n, v); }
void API grDrawPolygon(int n, const int *l, const float *v) { fani(n, l, v); }
void API grDrawPlanarPolygon(int n, const int *l, const float *v) { fani(n, l, v); }
void API grAADrawPolygon(int n, const int *l, const float *v) { fani(n, l, v); }

void API grBufferSwap(int interval)
{
    DWORD t = GetTickCount();
    if (c.frames && t - c.t1 > 2000) report();                  /* what was drawn while loading goes with the old run */
    if (!c.frames) { ZeroMemory(&c, sizeof c); c.t0 = t; }
    c.frames++; c.t1 = t;
}
void API grBufferClear(u32 color, int alpha, u32 depth) { c.clears++; c.writes += 4; }

/* ---- the state that matters */
static int local_used(int func, int factor) { return func == 1 || func == 4 || (func >= 6 && func <= 9) || factor == 1 || factor == 9; }
static int tex_used(int func, int factor, int other)
{
    return func >= 3 && (other == 1 || factor == 4 || factor == 5 || factor == 0xc || factor == 0xd);
}
void API grColorCombine(int func, int factor, int local, int other, int inv)
{
    st.cc_rgb = (func >= 3 && other == 0) || (local == 0 && local_used(func, factor));
    st.cc_tex = tex_used(func, factor, other);
    c.writes++; rebuild();
}
void API grAlphaCombine(int func, int factor, int local, int other, int inv)
{
    st.ac_a = (func >= 3 && other == 0) || (local == 0 && (local_used(func, factor) || factor == 3 || factor == 0xb));
    st.ac_tex = tex_used(func, factor, other);
    c.writes++; rebuild();
}
void API grDepthBufferMode(int m) { st.depth = m; c.writes++; rebuild(); }
void API grFogMode(int m) { st.fog = m; c.writes++; rebuild(); }
void API grCullMode(int m) { st.cull = m; }
void API grGlideGetState(void *p) { memcpy(p, &st, sizeof st); }
void API grGlideSetState(const void *p) { memcpy(&st, p, sizeof st); c.writes += 20; rebuild(); }

/* ---- textures */
static u32 lodsize(int lod, int aspect, int fmt)                /* GR_LOD_256 = 0; GR_ASPECT_8x1 = 0, 1x1 = 3 */
{
    u32 w = 256 >> lod, h = w, k = aspect < 3 ? 3 - aspect : aspect - 3;
    h >>= k; if (!h) h = 1;
    return w * h << (fmt >= 8);
}
static u32 mipsize(int small, int large, int aspect, int fmt, int mask)
{
    u32 n = 0; int l;
    for (l = large; l <= small && l <= 8; l++) if (mask & (l & 1 ? 2 : 1)) n += lodsize(l, aspect, fmt);
    return (n + 7) & ~7;
}
static void load(u32 at, const void *d, u32 n)
{
    c.texb += n; c.texkb += c.texb >> 10; c.texb &= 1023;
    if (full && d && n <= TEXMEM) { at &= TEXMEM - 1; if (at + n > TEXMEM) at = TEXMEM - n; memcpy(texmem + at, d, n); }
}
typedef struct { int small, large, aspect, fmt; void *data; } TexInfo;
u32 API grTexCalcMemRequired(int small, int large, int aspect, int fmt) { return mipsize(small, large, aspect, fmt, 3); }
u32 API grTexTextureMemRequired(u32 mask, const TexInfo *t) { return mipsize(t->small, t->large, t->aspect, t->fmt, mask); }
u32 API grTexMinAddress(int tmu) { return 0; }
u32 API grTexMaxAddress(int tmu) { return TEXMEM - 8; }
void API grTexDownloadMipMap(int tmu, u32 at, u32 mask, const TexInfo *t) { load(at, t->data, mipsize(t->small, t->large, t->aspect, t->fmt, mask) ); }
void API grTexDownloadMipMapLevel(int tmu, u32 at, int lod, int large, int aspect, int fmt, u32 mask, const void *d)
{
    if (mask & (lod & 1 ? 2 : 1)) load(at, d, lodsize(lod, aspect, fmt));
}
void API grTexDownloadMipMapLevelPartial(int tmu, u32 at, int lod, int large, int aspect, int fmt, u32 mask, const void *d, int t0, int t1)
{
    u32 w = 256 >> lod;
    if (aspect > 3) w >>= aspect - 3;
    if (!w) w = 1;
    if ((mask & (lod & 1 ? 2 : 1)) && t1 >= t0) load(at, d, (w << (fmt >= 8)) * (t1 - t0 + 1));
}
void API grTexDownloadTable(int tmu, int type, const void *d) { c.writes += type == 2 ? 256 : 12; }
void API grTexDownloadTablePartial(int tmu, int type, const void *d, int a, int b) { c.writes += b - a + 1; }

/* ---- the frame buffer: plain memory */
typedef struct { int size; void *ptr; u32 stride; int mode, origin; } LfbInfo;
int API grLfbLock(int type, int buf, int mode, int origin, int pipe, LfbInfo *i)
{
    c.lfblocks++;
    i->ptr = lfb; i->stride = (mode == 4 || mode == 5 || (mode >= 0xc && mode <= 0xe)) ? 4096 : 2048;
    i->mode = mode == 0xff ? 0 : mode; i->origin = origin == 0xff ? 0 : origin;
    return 1;
}
int API grLfbUnlock(int type, int buf) { return 1; }
int API grLfbReadRegion(int buf, u32 x, u32 y, u32 w, u32 h, u32 stride, void *d)
{
    for (; h--; d = (BYTE *)d + stride) memset(d, 0, w * 2);
    return 1;
}
int API grLfbWriteRegion(int buf, u32 x, u32 y, int fmt, u32 w, u32 h, int stride, void *s) { return 1; }

/* ---- the card: one Voodoo 1 with 2 + 2 MB */
static int width = 640, height = 480;
typedef struct { int n; struct { int type, fbram, fbirev, ntmu, sli, tmu[4]; } sst[4]; } HwConfig;
int API grSstQueryBoards(HwConfig *h) { h->n = 1; return 1; }
int API grSstQueryHardware(HwConfig *h)
{
    h->n = 1; h->sst[0].type = 0; h->sst[0].fbram = 2; h->sst[0].fbirev = 2; h->sst[0].ntmu = 1; h->sst[0].sli = 0;
    h->sst[0].tmu[0] = 1; h->sst[0].tmu[1] = 2;
    return 1;
}
int API grSstWinOpen(u32 hwnd, int res, int refresh, int fmt, int origin, int ncol, int naux)
{
    static const short w[] = { 320, 320, 400, 512, 640, 640, 640, 640, 800, 960, 856, 512, 1024 },
                       h[] = { 200, 240, 256, 384, 200, 350, 400, 480, 600, 720, 480, 256, 768 };
    if (res >= 0 && res < 13) { width = w[res]; height = h[res]; }
    return 1;
}
void API grSstWinClose(void) { report(); }
void API grGlideInit(void) { }
void API grGlideShutdown(void) { report(); }
void API grGlideGetVersion(char *s) { lstrcpyA(s, "Glide Version 2.43 (nullglide)"); }
float API grSstScreenWidth(void) { return (float)width; }
float API grSstScreenHeight(void) { return (float)height; }
u32 API grSstStatus(void) { return 0x0ffff07f; }                /* idle, FIFOs empty, in the retrace */
int API grSstVRetraceOn(void) { return 1; }
int API grSstControl(u32 code) { return 1; }
void API grSstPerfStats(u32 *p) { memset(p, 0, 20); }
void API grHints(int type, u32 mask) { }
float API guFogTableIndexToW(int i) { return (float)(1 << (3 + (i >> 2))) / (8 - (i & 3)); }
void API guFogGenerateExp(BYTE *t, float d) { memset(t, 0, 64); }
void API guFogGenerateExp2(BYTE *t, float d) { memset(t, 0, 64); }
void API guFogGenerateLinear(BYTE *t, float n, float f) { memset(t, 0, 64); }

#include "stubs.h"                              /* mkstubs.py: every other export of a real glide2x.dll, doing nothing */
