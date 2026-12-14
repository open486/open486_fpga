// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ARTYDISP.DLL phases 2 and 3 (spec 2.5, 2.6): blitter fills and screen-to-screen copies, the hardware cursor,
// text through the blitter's mono expansion, and the private escape that reports what the acceleration did.
//
// - Synchronous: every command is waited for (STATUS busy = 0) before the call returns, so GDI's own drawing never
//   races the blitter.
// - STATUS is read at the alias E0FFF7E0h, never at E0FFF000h where CMD was just written: core 3 may forward a
//   store to a following load in E0xxxxxxh (spec 1.4, #51 / #41).
// - A wrong ID or a poll that never ends turns the blitter off for the rest of the session; that call and all later
//   ones are drawn by GDI (Eng*).
// - BLT_SOFT build: a CPU model of the blitter behind the same register writes, so these code paths run in QEMU.
//   The model also forwards a store to a load at the same offset, as core 3 may.
#include "driver.h"

// fault injection for the fails-before checks (spec 4.4); never set in a release build
#ifndef BUG_FILL_W
#define BUG_FILL_W 0                // fills one pixel short
#endif
#ifndef BUG_CLIP_FIRST
#define BUG_CLIP_FIRST 0            // only the first clip rectangle
#endif
#ifndef BUG_COPY_ORDER
#define BUG_COPY_ORDER 0            // clip rectangles always top-down, left to right
#endif
#ifndef BUG_COPY_FWD
#define BUG_COPY_FWD 0              // BLT_SOFT model: copies always forwards (the blitter's overlap rule broken)
#endif
#ifndef BUG_NO_WAIT
#define BUG_NO_WAIT 0               // return without waiting for the blitter (board only)
#endif
#ifndef BUG_STATUS_SAME_ADDR
#define BUG_STATUS_SAME_ADDR 0      // poll STATUS at E0FFF000h, the address CMD was just written to
#endif
#ifndef BUG_CUR_HOT
#define BUG_CUR_HOT 0               // cursor position without the hot spot
#endif
#ifndef BUG_GLYPH_SHIFT
#define BUG_GLYPH_SHIFT 0           // text: glyphs one bit to the right in the merged bitmap
#endif
#ifndef BUG_NO_OPAQUE
#define BUG_NO_OPAQUE 0             // text: the opaque rectangle not drawn (the #52 failure)
#endif

#define POLL_LIMIT  4000000

// ---------------------------------------------------------------- the BLT_SOFT model
#ifdef BLT_SOFT
static void soft_run(PDEV *p, ULONG cmd)
{
    ULONG *r = p->soft_reg;
    ULONG bpp = (cmd & 4) ? 2 : 1;
    ULONG dst = r[1], src = r[2], dp = r[3] & 0xFFFF, sp = r[3] >> 16;
    ULONG w = r[4] & 0xFFFF, h = r[4] >> 16, wb = w * bpp, i, y;
    PBYTE fb = p->fb;
    if (!w || !h) return;
    if (dst + (h - 1) * dp + wb > p->fb_len) { LOG("artydisp: soft: dst out of range\n"); return; }
    switch (cmd & 3) {
    case 1:                                                 // solid fill
        for (y = 0; y < h; y++) {
            PBYTE d = fb + dst + y * dp;
            if (bpp == 1) memset(d, (int)(r[5] & 0xFF), wb);
            else for (i = 0; i < w; i++) ((USHORT *)d)[i] = (USHORT)r[5];
        }
        break;
    case 2:                                                 // copy, overlap-safe like blt2d (DST > SRC: backwards)
        if (src + (h - 1) * sp + wb > p->fb_len) { LOG("artydisp: soft: src out of range\n"); return; }
        if (dst > src && !BUG_COPY_FWD) {
            for (y = h; y-- > 0;) {
                PBYTE d = fb + dst + y * dp, s = fb + src + y * sp;
                for (i = wb; i-- > 0;) d[i] = s[i];
            }
        } else {
            for (y = 0; y < h; y++) {
                PBYTE d = fb + dst + y * dp, s = fb + src + y * sp;
                for (i = 0; i < wb; i++) d[i] = s[i];
            }
        }
        break;
    case 3:                                                 // mono expansion from the bit buffer
        for (y = 0; y < h; y++) {
            PBYTE d = fb + dst + y * dp;
            for (i = 0; i < w; i++) {
                ULONG a = (src + y * sp * 8 + i) & 0x3FFF;
                if ((p->soft_bits[a >> 3] >> (7 - (a & 7))) & 1) {
                    if (bpp == 1) d[i] = (BYTE)r[5]; else ((USHORT *)d)[i] = (USHORT)r[5];
                } else if (cmd & 8) {
                    if (bpp == 1) d[i] = (BYTE)r[6]; else ((USHORT *)d)[i] = (USHORT)r[6];
                }
            }
        }
        break;
    default:
        LOG("artydisp: soft: command not modelled\n");
        break;
    }
}
#endif

// ---------------------------------------------------------------- register access
static void shadow(PDEV *p, ULONG off, ULONG v)
{
    if (off == BR_CUR_EN) p->st.CurEnable = v;
    else if (off == BR_CUR_POS) p->st.CurPos = v;
    else if (off >= BR_CUR_COL && off < BR_CUR_COL + 16) p->st.CurCol[(off - BR_CUR_COL) >> 2] = v;
    else if (off >= BR_CUR_IMG && off < BR_CUR_IMG + 96 * 4) p->st.CurImg[(off - BR_CUR_IMG) >> 2] = v;
}

static void rw(PDEV *p, ULONG off, ULONG v)
{
    shadow(p, off, v);
#ifdef BLT_SOFT
    if (off < 0x20) p->soft_reg[off >> 2] = v;
    if (off >= BR_BITBUF) {                                 // bit buffer: byte n = dword n / 4, bits 8 * (n % 4)
        PBYTE b = &p->soft_bits[off - BR_BITBUF];
        b[0] = (BYTE)v; b[1] = (BYTE)(v >> 8); b[2] = (BYTE)(v >> 16); b[3] = (BYTE)(v >> 24);
    }
    p->soft_last_off = off;
    p->soft_last_val = v;
    if (off == BR_CMD) soft_run(p, v);
#else
    *(volatile ULONG *)(p->regs + off) = v;
#endif
}

static ULONG rr(PDEV *p, ULONG off)
{
#ifdef BLT_SOFT
    if (off == p->soft_last_off) return p->soft_last_val;      // store-to-load forwarding (core 3 may)
    if (((off >> 2) & 7) == 0) return ((ULONG)BLT_ID << 16) | 0x0600;   // ID, version 6, idle
    return p->soft_reg[(off >> 2) & 7];
#else
    return *(volatile ULONG *)(p->regs + off);
#endif
}

static void blt_off(PDEV *p, const char *why, ULONG v)
{
    LOG("artydisp: blitter off: "); LOG(why); LOGHEX(v); LOG("\n");
    p->accel &= ~(ACCEL_FILL | ACCEL_COPY | ACCEL_TEXT);
    p->st.AccelMask = p->accel;
    p->st.Dead = 1;
}

// wait until the blitter is idle; FALSE (and the blitter turned off) on a wrong ID or a poll that never ends
static BOOL blt_wait(PDEV *p)
{
    ULONG n, v = 0;
    if (BUG_NO_WAIT) return TRUE;
    for (n = 0; n < POLL_LIMIT; n++) {
        v = rr(p, BUG_STATUS_SAME_ADDR ? BR_CMD : BR_STATUS_ALIAS);
        if ((v >> 16) != BLT_ID) { p->st.BlitterId = v; blt_off(p, "bad ID ", v); return FALSE; }
        if (!(v & 1)) { p->st.BlitterId = v; return TRUE; }
    }
    p->st.BlitterId = v;
    blt_off(p, "still busy ", v);
    return FALSE;
}

static BOOL blt_fill(PDEV *p, const RECTL *r, ULONG color)
{
    ULONG bpp = p->bpp / 8, w = r->right - r->left, h = r->bottom - r->top;
    if (BUG_FILL_W) w--;
    if (!w || !h) return TRUE;
    rw(p, BR_DST, r->top * p->stride + r->left * bpp);
    rw(p, BR_PITCH, p->stride | (p->stride << 16));
    rw(p, BR_SIZE, w | (h << 16));
    rw(p, BR_COLOR, color);
    rw(p, BR_CMD, 1 | p->bltcmd_bpp);
    p->st.FillRects++;
    return blt_wait(p);
}

static BOOL blt_copy(PDEV *p, const RECTL *r, LONG sx, LONG sy)
{
    ULONG bpp = p->bpp / 8, w = r->right - r->left, h = r->bottom - r->top;
    if (!w || !h) return TRUE;
    rw(p, BR_DST, r->top * p->stride + r->left * bpp);
    rw(p, BR_SRC, sy * p->stride + sx * bpp);
    rw(p, BR_PITCH, p->stride | (p->stride << 16));
    rw(p, BR_SIZE, w | (h << 16));
    rw(p, BR_CMD, 2 | p->bltcmd_bpp);
    p->st.CopyRects++;
    return blt_wait(p);
}

// ---------------------------------------------------------------- rectangles
static BOOL intersect(RECTL *d, const RECTL *a, const RECTL *b)
{
    d->left = a->left > b->left ? a->left : b->left;
    d->top = a->top > b->top ? a->top : b->top;
    d->right = a->right < b->right ? a->right : b->right;
    d->bottom = a->bottom < b->bottom ? a->bottom : b->bottom;
    return d->left < d->right && d->top < d->bottom;
}

static PDEV *screen_pdev(SURFOBJ *pso)
{
    PDEV *p;
    if (!pso || !pso->dhpdev) return NULL;
    p = (PDEV *)pso->dhpdev;
    return pso->hsurf == p->hsurf ? p : NULL;
}

typedef struct {
    ULONG c;
    RECTL arcl[16];
} ENUMRECTS16;

// the target rectangle cut to the screen and, for DC_RECT, to the clip bounds
static BOOL bounds(PDEV *p, CLIPOBJ *pco, const RECTL *trg, RECTL *out)
{
    RECTL scr = { 0, 0, (LONG)p->cx, (LONG)p->cy };
    if (!intersect(out, trg, &scr)) return FALSE;
    if (pco && pco->iDComplexity != DC_TRIVIAL && !intersect(out, out, &pco->rclBounds)) return FALSE;
    return TRUE;
}

// solid fill of trg through pco; FALSE: the blitter went off (the caller draws the call with Eng*)
static BOOL do_fill(PDEV *p, CLIPOBJ *pco, RECTL *trg, ULONG color)
{
    RECTL b, r;
    ENUMRECTS16 e;
    BOOL more;
    ULONG i;
    if (!bounds(p, pco, trg, &b)) return TRUE;
    if (!pco || pco->iDComplexity != DC_COMPLEX) return blt_fill(p, &b, color);
    CLIPOBJ_cEnumStart(pco, FALSE, CT_RECTANGLES, CD_ANY, 0);
    do {
        more = CLIPOBJ_bEnum(pco, sizeof(e), (ULONG *)&e);
        for (i = 0; i < e.c; i++) {
            if (!intersect(&r, &e.arcl[i], &b)) continue;
            if (!blt_fill(p, &r, color)) return FALSE;
            if (BUG_CLIP_FIRST) return TRUE;
        }
    } while (more);
    return TRUE;
}

// screen-to-screen copy: 1 done, 0 not possible (nothing drawn: Eng* does it), -1 the blitter went off on the way
static int do_copy(PDEV *p, CLIPOBJ *pco, RECTL *trg, POINTL *src)
{
    RECTL b, r;
    ENUMRECTS16 e;
    BOOL more;
    ULONG i, dir;
    LONG dx = src->x - trg->left, dy = src->y - trg->top;
    if (!bounds(p, pco, trg, &b)) return 1;
    // the source of the whole (cut) rectangle must be on the screen too
    if (b.left + dx < 0 || b.top + dy < 0 || b.right + dx > (LONG)p->cx || b.bottom + dy > (LONG)p->cy) return 0;
    if (!pco || pco->iDComplexity != DC_COMPLEX)
        return blt_copy(p, &b, b.left + dx, b.top + dy) ? 1 : -1;
    // several rectangles: an order in which no rectangle's source was already overwritten by an earlier one
    if (trg->top <= src->y) dir = trg->left <= src->x ? CD_RIGHTDOWN : CD_LEFTDOWN;
    else dir = trg->left <= src->x ? CD_RIGHTUP : CD_LEFTUP;
    if (BUG_COPY_ORDER) dir = CD_RIGHTDOWN;
    CLIPOBJ_cEnumStart(pco, FALSE, CT_RECTANGLES, dir, 0);
    do {
        more = CLIPOBJ_bEnum(pco, sizeof(e), (ULONG *)&e);
        for (i = 0; i < e.c; i++) {
            if (!intersect(&r, &e.arcl[i], &b)) continue;
            if (!blt_copy(p, &r, r.left + dx, r.top + dy)) return -1;
            if (BUG_CLIP_FIRST) return 1;
        }
    } while (more);
    return 1;
}

static BOOL xlate_trivial(XLATEOBJ *pxlo)
{
    return !pxlo || (pxlo->flXlate & XO_TRIVIAL);
}

// ---------------------------------------------------------------- DrvBitBlt / DrvCopyBits
BOOL APIENTRY DrvBitBlt(SURFOBJ *psoTrg, SURFOBJ *psoSrc, SURFOBJ *psoMask, CLIPOBJ *pco, XLATEOBJ *pxlo,
                        RECTL *prclTrg, POINTL *pptlSrc, POINTL *pptlMask, BRUSHOBJ *pbo, POINTL *pptlBrush,
                        ROP4 rop4)
{
    PDEV *p = screen_pdev(psoTrg);
    if (p && !psoMask) {
        ULONG color = 0;
        BOOL fill = FALSE;
        if ((p->accel & ACCEL_FILL) && !psoSrc) {
            if (rop4 == 0xF0F0 && pbo && pbo->iSolidColor != 0xFFFFFFFF) { fill = TRUE; color = pbo->iSolidColor; }
            else if (rop4 == 0x0000) { fill = TRUE; color = 0; }
            else if (rop4 == 0xFFFF) { fill = TRUE; color = p->bpp == 8 ? 0xFF : 0xFFFF; }
        }
        if (fill) {
            p->st.Fills++;
            if (do_fill(p, pco, prclTrg, color)) return TRUE;
        } else if ((p->accel & ACCEL_COPY) && rop4 == 0xCCCC && screen_pdev(psoSrc) == p && xlate_trivial(pxlo)) {
            int r = do_copy(p, pco, prclTrg, pptlSrc);
            if (r > 0) { p->st.Copies++; return TRUE; }
        }
        p->st.PuntBitBlt++;
    }
    return EngBitBlt(psoTrg, psoSrc, psoMask, pco, pxlo, prclTrg, pptlSrc, pptlMask, pbo, pptlBrush, rop4);
}

BOOL APIENTRY DrvCopyBits(SURFOBJ *psoDst, SURFOBJ *psoSrc, CLIPOBJ *pco, XLATEOBJ *pxlo, RECTL *prclDst,
                          POINTL *pptlSrc)
{
    PDEV *p = screen_pdev(psoDst);
    if (p) {
        if ((p->accel & ACCEL_COPY) && screen_pdev(psoSrc) == p && xlate_trivial(pxlo)) {
            int r = do_copy(p, pco, prclDst, pptlSrc);
            if (r > 0) { p->st.Copies++; return TRUE; }
        }
        p->st.PuntCopyBits++;
    }
    return EngCopyBits(psoDst, psoSrc, pco, pxlo, prclDst, pptlSrc);
}

// ---------------------------------------------------------------- text (phase 3)
// one mono expansion: the rectangle r from the bit buffer (bit address `bit` of its top-left pixel, source pitch
// `sp` bytes), the 1 bits in fg, the 0 bits left alone (transparent)
static BOOL blt_expand(PDEV *p, const RECTL *r, ULONG bit, ULONG sp, ULONG fg)
{
    ULONG bpp = p->bpp / 8, w = r->right - r->left, h = r->bottom - r->top;
    if (!w || !h) return TRUE;
    rw(p, BR_DST, r->top * p->stride + r->left * bpp);
    rw(p, BR_SRC, bit);
    rw(p, BR_PITCH, p->stride | (sp << 16));
    rw(p, BR_SIZE, w | (h << 16));
    rw(p, BR_COLOR, fg);
    rw(p, BR_CMD, 3 | p->bltcmd_bpp);
    p->st.TextRects++;
    return blt_wait(p);
}

// the screen position of glyph n's top-left pixel (fixed-pitch strings give only the first position)
static void glyph_at(STROBJ *ps, GLYPHPOS *g, ULONG n, POINTL *first, LONG *x, LONG *y)
{
    GLYPHBITS *gb = g->pgdf->pgb;
    if (ps->ulCharInc) {
        if (n == 0) *first = g->ptl;
        *x = first->x + ((ps->flAccel & SO_REVERSED) ? -(LONG)n : (LONG)n) * (LONG)ps->ulCharInc;
        *y = first->y;
    } else {
        *x = g->ptl.x;
        *y = g->ptl.y;
    }
    *x += gb->ptlOrigin.x;
    *y += gb->ptlOrigin.y;
}

// the merged bitmap's band [b0, b0 + n) into the bit buffer, then expanded through the clip
static BOOL text_band(PDEV *p, CLIPOBJ *pco, const RECTL *box, ULONG pitch, LONG b0, LONG n, ULONG fg)
{
    RECTL band, b, r;
    ENUMRECTS16 e;
    BOOL more;
    ULONG i, k;
    PBYTE src = p->mono + b0 * pitch;
    band.left = box->left; band.right = box->right;
    band.top = box->top + b0; band.bottom = band.top + n;
    if (!bounds(p, pco, &band, &b)) return TRUE;
    for (k = 0; k < n * pitch; k += 4)
        rw(p, BR_BITBUF + k, src[k] | (src[k + 1] << 8) | (src[k + 2] << 16) | ((ULONG)src[k + 3] << 24));
    if (!pco || pco->iDComplexity != DC_COMPLEX)
        return blt_expand(p, &b, (b.top - band.top) * pitch * 8 + (b.left - band.left), pitch, fg);
    CLIPOBJ_cEnumStart(pco, FALSE, CT_RECTANGLES, CD_ANY, 0);
    do {
        more = CLIPOBJ_bEnum(pco, sizeof(e), (ULONG *)&e);
        for (i = 0; i < e.c; i++) {
            if (!intersect(&r, &e.arcl[i], &b)) continue;
            if (!blt_expand(p, &r, (r.top - band.top) * pitch * 8 + (r.left - band.left), pitch, fg)) return FALSE;
        }
    } while (more);
    return TRUE;
}

// 1: drawn; 0: not for the blitter (nothing drawn); -1: the blitter went off on the way
static int do_text(PDEV *p, STROBJ *ps, CLIPOBJ *pco, RECTL *extra, RECTL *opaque, ULONG fg, ULONG bg)
{
    GLYPHPOS *g;
    ULONG c, i, n, pitch, len;
    BOOL more;
    POINTL first = { 0, 0 };
    RECTL box = { 0x7FFFFFFF, 0x7FFFFFFF, -0x7FFFFFFF, -0x7FFFFFFF };
    LONG x, y, row, b0, rows;

    // pass 1: the bounding box; every glyph must be a bitmap
    STROBJ_vEnumStart(ps);
    n = 0;
    do {
        more = STROBJ_bEnum(ps, &c, &g);
        for (i = 0; i < c; i++, n++) {
            GLYPHBITS *gb = g[i].pgdf ? g[i].pgdf->pgb : NULL;
            if (!gb) return 0;
            glyph_at(ps, &g[i], n, &first, &x, &y);
            if (!gb->sizlBitmap.cx || !gb->sizlBitmap.cy) continue;
            if (x < box.left) box.left = x;
            if (y < box.top) box.top = y;
            if (x + gb->sizlBitmap.cx > box.right) box.right = x + gb->sizlBitmap.cx;
            if (y + gb->sizlBitmap.cy > box.bottom) box.bottom = y + gb->sizlBitmap.cy;
        }
    } while (more);
    pitch = box.right > box.left ? ((ULONG)(box.right - box.left + 1 + 31) / 32) * 4 : 0;  // + 1: BUG_GLYPH_SHIFT
    if (pitch > 2048) return 0;

    // the opaque rectangle first (a fill), then the glyphs, then underline / strike-out
    if (opaque && !BUG_NO_OPAQUE && !do_fill(p, pco, opaque, bg)) return -1;

    if (pitch) {
        // pass 2: the glyphs ORed into one 1 bpp bitmap (system RAM)
        len = pitch * (box.bottom - box.top);
        if (len > p->mono_len) {
            if (p->mono) EngFreeMem(p->mono);
            p->mono = EngAllocMem(0, len, ALLOC_TAG);
            p->mono_len = p->mono ? len : 0;
            if (!p->mono) return 0;
        }
        memset(p->mono, 0, len);
        STROBJ_vEnumStart(ps);
        n = 0;
        do {
            more = STROBJ_bEnum(ps, &c, &g);
            for (i = 0; i < c; i++, n++) {
                GLYPHBITS *gb = g[i].pgdf->pgb;
                LONG cx = gb->sizlBitmap.cx, rb = (cx + 7) / 8, j;
                ULONG ox;
                glyph_at(ps, &g[i], n, &first, &x, &y);
                ox = (ULONG)(x - box.left) + (BUG_GLYPH_SHIFT ? 1 : 0);
                for (row = 0; row < gb->sizlBitmap.cy; row++) {
                    PBYTE s = gb->aj + row * rb, d = p->mono + (y - box.top + row) * pitch;
                    for (j = 0; j < rb; j++) {
                        ULONG bit = ox + 8 * j;
                        BYTE v = s[j];
                        if (j == rb - 1 && (cx & 7)) v &= (BYTE)(0xFF << (8 - (cx & 7)));
                        if (!v) continue;
                        d[bit >> 3] |= (BYTE)(v >> (bit & 7));
                        if ((bit & 7) && (BYTE)(v << (8 - (bit & 7)))) d[(bit >> 3) + 1] |= (BYTE)(v << (8 - (bit & 7)));
                    }
                }
            }
        } while (more);
        // expanded in bands of at most 2 KB
        rows = 2048 / pitch;
        for (b0 = 0; b0 < box.bottom - box.top; b0 += rows) {
            LONG nr = box.bottom - box.top - b0 < rows ? box.bottom - box.top - b0 : rows;
            if (!text_band(p, pco, &box, pitch, b0, nr, fg)) return -1;
        }
    }

    // underline / strike-out: fills in the text colour (the list ends with an all-zero rectangle)
    if (extra)
        for (i = 0; i < 16 && (extra[i].left | extra[i].top | extra[i].right | extra[i].bottom); i++)
            if (!do_fill(p, pco, &extra[i], fg)) return -1;
    return 1;
}

BOOL APIENTRY DrvTextOut(SURFOBJ *pso, STROBJ *pstro, FONTOBJ *pfo, CLIPOBJ *pco, RECTL *prclExtra,
                         RECTL *prclOpaque, BRUSHOBJ *pboFore, BRUSHOBJ *pboOpaque, POINTL *pptlOrg, MIX mix)
{
    PDEV *p = screen_pdev(pso);
    if (p) {
        if ((p->accel & ACCEL_TEXT) && pboFore && pboFore->iSolidColor != 0xFFFFFFFF && (mix & 0xFF) == R2_COPYPEN &&
            !(pfo->flFontType & (FO_GRAY16 | FO_CLEARTYPE_X | FO_CLEARTYPE_Y)) &&
            (!prclOpaque || (pboOpaque && pboOpaque->iSolidColor != 0xFFFFFFFF)) &&
            (!pstro->ulCharInc || (pstro->flAccel & SO_HORIZONTAL))) {
            int r = do_text(p, pstro, pco, prclExtra, prclOpaque, pboFore->iSolidColor,
                            prclOpaque ? pboOpaque->iSolidColor : 0);
            if (r > 0) { p->st.Texts++; return TRUE; }
        }
        p->st.PuntTextOut++;
        STROBJ_vEnumStart(pstro);
    }
    return EngTextOut(pso, pstro, pfo, pco, prclExtra, prclOpaque, pboFore, pboOpaque, pptlOrg, mix);
}

// ---------------------------------------------------------------- the hardware cursor
static void cur_show(PDEV *p, LONG x, LONG y)
{
    LONG px = BUG_CUR_HOT ? x : x - p->hotx, py = BUG_CUR_HOT ? y : y - p->hoty;
    rw(p, BR_CUR_POS, ((ULONG)(USHORT)py << 16) | (USHORT)px);
    rw(p, BR_CUR_EN, 1);
}

static void cur_hide(PDEV *p)
{
    if (p->regs) rw(p, BR_CUR_EN, 0);
}

// a device colour (8 bpp index / 16 bpp 5:6:5) as 24-bit RGB, what the cursor's colour registers hold
static ULONG dev_rgb(PDEV *p, ULONG c)
{
    if (p->bpp == 8) {
        PALETTEENTRY *e = &p->pal[c & 0xFF];
        return ((ULONG)e->peRed << 16) | ((ULONG)e->peGreen << 8) | e->peBlue;
    } else {
        ULONG r = (c >> 11) & 31, g = (c >> 5) & 63, b = c & 31;
        return ((r << 3 | r >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (b << 3 | b >> 2);
    }
}

// one row of a 1 bpp bitmap as a dword, pixel 0 in bit 31; pixels at and beyond cx get `pad`
static ULONG mono_row(SURFOBJ *so, LONG row, LONG cx, ULONG pad)
{
    PBYTE s = (PBYTE)so->pvScan0 + row * so->lDelta;
    ULONG v = 0, i, n = (cx + 7) / 8;
    for (i = 0; i < 4; i++) v = (v << 8) | (i < n ? s[i] : 0);
    if (cx < 32) v = (v & ~(0xFFFFFFFFUL >> cx)) | (pad & (0xFFFFFFFFUL >> cx));
    return v;
}

static ULONG color_pixel(SURFOBJ *so, LONG x, LONG y)
{
    PBYTE s = (PBYTE)so->pvScan0 + y * so->lDelta;
    switch (so->iBitmapFormat) {
    case BMF_8BPP:  return s[x];
    case BMF_16BPP: return ((USHORT *)s)[x];
    case BMF_24BPP: return s[3 * x] | (s[3 * x + 1] << 8) | (s[3 * x + 2] << 16);
    case BMF_32BPP: return ((ULONG *)s)[x];
    }
    return 0xFFFFFFFF;
}

static ULONG decline(PDEV *p)
{
    cur_hide(p);
    p->cur_on = 0;
    p->st.PtrDeclined++;
    return SPS_DECLINE;
}

ULONG APIENTRY DrvSetPointerShape(SURFOBJ *pso, SURFOBJ *psoMask, SURFOBJ *psoColor, XLATEOBJ *pxlo, LONG xHot,
                                  LONG yHot, LONG x, LONG y, RECTL *prcl, FLONG fl)
{
    PDEV *p = (PDEV *)pso->dhpdev;
    ULONG and_[32], c0[32], c1[32], col[4], ncol = 0, i, k;
    LONG cx, cy, row, px;
    if (!(p->accel & ACCEL_CURSOR) || (fl & SPS_ALPHA)) return decline(p);
    if (!psoMask) {                                         // no shape: no pointer
        cur_hide(p);
        p->cur_on = 0;
        return SPS_ACCEPT_NOEXCLUDE;
    }
    cx = psoMask->sizlBitmap.cx;
    cy = psoColor ? psoColor->sizlBitmap.cy : psoMask->sizlBitmap.cy / 2;
    if (cx > 32 || cy > 32 || psoMask->iBitmapFormat != BMF_1BPP) return decline(p);
    if (psoColor && psoColor->sizlBitmap.cx != cx) return decline(p);
    for (i = 0; i < 32; i++) { and_[i] = 0xFFFFFFFF; c0[i] = c1[i] = 0; }
    if (!psoColor) {
        // mono: (screen AND a) XOR x, x = colour code 0 (000000h) or 1 (FFFFFFh); AND 1 + XOR 1 inverts the screen
        for (row = 0; row < cy; row++) {
            and_[row] = mono_row(psoMask, row, cx, 0xFFFFFFFF);
            c0[row] = mono_row(psoMask, row + cy, cx, 0);
        }
        col[0] = 0x000000; col[1] = 0xFFFFFF; col[2] = col[3] = 0;
    } else {
        // colour: (screen AND a) XOR colour; at most 4 different colours, one per code
        for (row = 0; row < cy; row++) {
            and_[row] = mono_row(psoMask, row, cx, 0xFFFFFFFF);
            for (px = 0; px < cx; px++) {
                ULONG v = color_pixel(psoColor, px, row), rgb;
                if (v == 0xFFFFFFFF) return decline(p);
                if (pxlo && !(pxlo->flXlate & XO_TRIVIAL)) v = XLATEOBJ_iXlate(pxlo, v);
                rgb = dev_rgb(p, v);
                for (k = 0; k < ncol && col[k] != rgb; k++) ;
                if (k == ncol) {
                    if (ncol == 4) return decline(p);
                    col[ncol++] = rgb;
                }
                if (k & 1) c0[row] |= 0x80000000UL >> px;
                if (k & 2) c1[row] |= 0x80000000UL >> px;
            }
        }
        for (k = ncol; k < 4; k++) col[k] = 0;
    }
    // load with the cursor off, then show it
    rw(p, BR_CUR_EN, 0);
    for (i = 0; i < 32; i++) {
        rw(p, BR_CUR_IMG + 4 * i, and_[i]);
        rw(p, BR_CUR_IMG + 128 + 4 * i, c0[i]);
        rw(p, BR_CUR_IMG + 256 + 4 * i, c1[i]);
    }
    for (k = 0; k < 4; k++) rw(p, BR_CUR_COL + 4 * k, col[k]);
    p->hotx = xHot;
    p->hoty = yHot;
    p->cur_on = 1;
    p->st.PtrHw++;
    if (x == -1) rw(p, BR_CUR_EN, 0);
    else cur_show(p, x, y);
    return SPS_ACCEPT_NOEXCLUDE;
}

VOID APIENTRY DrvMovePointer(SURFOBJ *pso, LONG x, LONG y, RECTL *prcl)
{
    PDEV *p = (PDEV *)pso->dhpdev;
    if (!p->cur_on) return;
    p->st.PtrMoves++;
    if (x == -1) rw(p, BR_CUR_EN, 0);
    else cur_show(p, x, y);
}

// ---------------------------------------------------------------- escape: counters and the cursor shadow
ULONG APIENTRY DrvEscape(SURFOBJ *pso, ULONG iEsc, ULONG cjIn, PVOID pvIn, ULONG cjOut, PVOID pvOut)
{
    PDEV *p = (PDEV *)pso->dhpdev;
    if (iEsc == QUERYESCSUPPORT)
        return cjIn >= sizeof(ULONG) && (*(ULONG *)pvIn == ARTY_ESC_STATS || *(ULONG *)pvIn == ARTY_ESC_RESET);
    if (iEsc == ARTY_ESC_STATS) {
        if (!pvOut || cjOut < sizeof(ARTY_STATS)) return 0;
        p->st.AccelMask = p->accel;
        memcpy(pvOut, &p->st, sizeof(ARTY_STATS));
        return 1;
    }
    if (iEsc == ARTY_ESC_RESET) {
        p->st.Fills = p->st.FillRects = p->st.Copies = p->st.CopyRects = 0;
        p->st.PuntBitBlt = p->st.PuntCopyBits = 0;
        p->st.PtrHw = p->st.PtrDeclined = p->st.PtrMoves = 0;
        p->st.Texts = p->st.TextRects = p->st.PuntTextOut = 0;
        return 1;
    }
    return 0;
}

// ---------------------------------------------------------------- set-up
void accel_enable(PDEV *p)
{
    memset(&p->st, 0, sizeof(p->st));
    p->st.Version = 3;
    p->accel = 0;
    p->regs = NULL;
    p->cur_on = 0;
    p->bltcmd_bpp = p->bpp == 16 ? 4 : 0;
    if ((p->info.BlitterId >> 16) != BLT_ID || !p->info.AccelMask) goto done;
#ifdef BLT_SOFT
    p->regs = (volatile BYTE *)p;                           // not used for memory accesses: "present"
    p->st.Soft = 1;
    p->accel = p->info.AccelMask;
#else
    {
        VIDEO_PUBLIC_ACCESS_RANGES pr;
        ULONG ret, id;
        memset(&pr, 0, sizeof(pr));
        if (EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_QUERY_PUBLIC_ACCESS_RANGES, NULL, 0, &pr, sizeof(pr), &ret) ||
            !pr.VirtualAddress) {
            LOG("artydisp: register page not mapped\n");
            goto done;
        }
        p->regs = pr.VirtualAddress;
        id = rr(p, BR_STATUS_ALIAS);
        p->st.BlitterId = id;
        if ((id >> 16) != BLT_ID) { LOG("artydisp: no blitter "); LOGHEX(id); LOG("\n"); goto done; }
        p->accel = p->info.AccelMask;
    }
#endif
    rw(p, BR_CUR_EN, 0);
done:
    p->st.AccelMask = p->accel;
    LOG("artydisp: accel "); LOGHEX(p->accel); LOG("\n");
}

void accel_disable(PDEV *p)
{
    cur_hide(p);
    p->cur_on = 0;
#ifndef BLT_SOFT
    if (p->regs) {
        VIDEO_MEMORY vm;
        ULONG ret;
        vm.RequestedVirtualAddress = (PVOID)p->regs;
        EngDeviceIoControl(p->hDriver, IOCTL_VIDEO_FREE_PUBLIC_ACCESS_RANGES, &vm, sizeof(vm), NULL, 0, &ret);
    }
#endif
    p->regs = NULL;
    p->accel = 0;
    if (p->mono) EngFreeMem(p->mono);
    p->mono = NULL;
    p->mono_len = 0;
}

// DrvAssertMode: off -> cursor off; on -> the cursor registers again from the shadow
void accel_assert(PDEV *p, BOOL enable)
{
    ULONG i;
    if (!p->regs) return;
    if (!enable) { rw(p, BR_CUR_EN, 0); return; }
    if (!p->cur_on) return;
    for (i = 0; i < 96; i++) rw(p, BR_CUR_IMG + 4 * i, p->st.CurImg[i]);
    for (i = 0; i < 4; i++) rw(p, BR_CUR_COL + 4 * i, p->st.CurCol[i]);
    rw(p, BR_CUR_POS, p->st.CurPos);
    rw(p, BR_CUR_EN, p->st.CurEnable);
}

FLONG accel_hooks(PDEV *p)
{
    return ((p->accel & (ACCEL_FILL | ACCEL_COPY)) ? (HOOK_BITBLT | HOOK_COPYBITS) : 0) |
           ((p->accel & ACCEL_TEXT) ? HOOK_TEXTOUT : 0);
}
