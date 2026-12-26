/* nullglide's own check (make test, under Wine): known triangles, textures and state through the exported names, then the log */
#include <windows.h>
#include <stdio.h>
#include <string.h>
static HMODULE m; static int bad;
static FARPROC P(const char *n) { FARPROC p = GetProcAddress(m, n); if (!p) { printf("WRONG: no %s\n", n); exit(1); } return p; }
#define F(ret, name, sz, args) ret (__stdcall *name) args = (void *)P("_" #name "@" #sz)
#define CHECK(what, got, want) do { long g = (got), w = (want); if (g != w) { printf("WRONG %s: %ld, expected %ld\n", what, g, w); bad = 1; } } while (0)
int main(int argc, char **argv)
{
    int i, full = !(getenv("NULLGLIDE") && getenv("NULLGLIDE")[0] == '0'); char s[4096] = "", want[200]; FILE *f;
    float a[15] = { 0 }, b[15] = { 0 }, c[15] = { 0 }; static unsigned char tex[131072]; int hw[64], st[96], info[5] = { 8, 0, 3, 0xa, 0 };
    remove("NULLGLID.TXT");
    m = LoadLibraryA("glide2x.dll"); if (!m) { printf("WRONG: glide2x.dll does not load\n"); return 1; }
    {
    F(int, grSstQueryHardware, 4, (int *)); F(int, grSstWinOpen, 28, (int, int, int, int, int, int, int));
    F(void, grColorCombine, 20, (int, int, int, int, int)); F(void, grAlphaCombine, 20, (int, int, int, int, int));
    F(void, grDepthBufferMode, 4, (int)); F(void, grCullMode, 4, (int)); F(void, grDrawTriangle, 12, (float *, float *, float *));
    F(void, grBufferSwap, 4, (int)); F(int, grTexCalcMemRequired, 16, (int, int, int, int)); F(void, grGlideShutdown, 0, (void));
    F(int, grTexTextureMemRequired, 8, (int, int *)); F(void, grTexDownloadMipMap, 16, (int, int, int, int *));
    F(void, grTexDownloadMipMapLevelPartial, 40, (int, int, int, int, int, int, int, void *, int, int));
    F(void, grGlideGetState, 4, (int *)); F(void, grGlideSetState, 4, (int *)); F(float, grSstScreenWidth, 0, (void));
    F(int, grLfbLock, 24, (int, int, int, int, int, int *)); int lfb[5] = { 20 };
    CHECK("query", grSstQueryHardware(hw), 1); CHECK("boards", hw[0], 1); CHECK("texture MB", hw[7], 2);
    CHECK("open", grSstWinOpen(0, 7, 0, 0, 0, 2, 1), 1); CHECK("width", (long)grSstScreenWidth(), 640);
    CHECK("256x256x16, all levels", grTexCalcMemRequired(8, 0, 3, 0xa), 174768);        /* 87381 texels x 2, to 8 */
    CHECK("64x8x8, one level", grTexCalcMemRequired(2, 2, 0, 5), 512);
    CHECK("even levels", grTexTextureMemRequired(1, info), (65536 + 4096 + 256 + 16 + 1) * 2 / 8 * 8 + 8);
    CHECK("lock", grLfbLock(1, 1, 0, 0, 0, lfb), 1); CHECK("stride", lfb[2], 2048); memset((void *)lfb[1], 1, 2048 * 480);
    grColorCombine(3, 8, 1, 1, 0); grAlphaCombine(1, 0, 1, 2, 0); grDepthBufferMode(1);     /* a texture alone, Z buffer */
    grGlideGetState(st); grColorCombine(4, 8, 0, 0, 0); grGlideSetState(st);
    b[0] = 10; c[1] = 10;                                       /* 50 pixels, one orientation; swapped: the other */
    grBufferSwap(0); grGlideShutdown();                         /* 1 frame: no report */
    CHECK("short runs are not logged", GetFileAttributesA("NULLGLID.TXT") == INVALID_FILE_ATTRIBUTES, 1);
    grTexDownloadMipMap(0, 0x1f0000, 3, info);
    grBufferSwap(0);                                            /* clears what came before the first frame */
    for (i = 0; i < 99; i++) {
        grCullMode(0); grDrawTriangle(a, b, c); grDrawTriangle(b, a, c);
        grCullMode(1); grDrawTriangle(a, b, c); grDrawTriangle(a, c, b); grDrawTriangle(b, c, a);
        grCullMode(2); grDrawTriangle(a, b, c); grDrawTriangle(a, c, b); grDrawTriangle(c, b, a);
        grCullMode(0); grDrawTriangle(a, a, a);                 /* no area */
        grTexDownloadMipMapLevelPartial(0, 0, 1, 1, 3, 0xa, 3, tex, 4, 7);                  /* 128 x 4 x 2 bytes */
        Sleep(5); grBufferSwap(0);
    }
    grGlideShutdown();
    }
    f = fopen("NULLGLID.TXT", "rb"); if (!f) { printf("WRONG: no log\n"); return 1; }
    s[fread(s, 1, sizeof s - 1, f)] = 0; fclose(f); fputs(s, stdout);
    /* full: 2 without culling, then each cull mode drops the 1 of its 3 that faces the other way: 6 drawn (19 writes,
    ** 50 pixels each), 2 culled, in 99 of the 100 frames. Cull mode 1 drops negative areas and must keep a, b, c. */
    if (full) sprintf(want, ": 5 triangles (+ 1 culled), 112 register writes, 1013 texture bytes, 297 pixels");
    else sprintf(want, ": 8 triangles (+ 0 culled), 0 register writes, 1013 texture bytes, 0 pixels");
    if (!strstr(s, want)) { printf("WRONG, expected%s\n", want); bad = 1; }
    if (!strstr(s, ": 100 frames")) { printf("WRONG frame count\n"); bad = 1; }
    puts(bad ? "FAILED" : "OK"); return bad;
}
