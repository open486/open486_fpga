/* ARTYDD32.DLL: the 32-bit half of the Arty 7 SVGA DirectDraw driver (docs/DIRECTDRAW.md section 5).
 *
 * DirectDraw loads this DLL by the name ARTYSVGA.DRV gives it (escape DDGET32BITDRIVERNAME) and calls
 * DriverInit(context): the context is the flat address of the shared block in ARTYSVGA's data segment. DriverInit
 * fills the block's callback tables; ARTYSVGA hands them to DirectDraw (DDCREATEDRIVEROBJECT). The callbacks run on
 * the game's threads. The DLL's sections are all shared (dd32/peshare.py): Windows 95 loads it once, into the
 * shared arena, so its code and its few statics are the same in every process; the mode state lives in the block.
 *
 * D2: page flips, vertical blank, the palette, surface checks. D3 (docs/DIRECTDRAW.md section 7): on hardware with
 * the DirectDraw registers (ASVGA 28h bit 3) a flip is one store to the blitter's page (E0FFF060h), and vertical
 * blank, flip pending and the scan line come from the status there; otherwise (QEMU, older bitstreams) the VBE
 * display start and 3DAh. D4 (section 6): fills and video-memory copies on the blitter, asynchronous (one blit in
 * flight), shared with the 16-bit side under a lock word; with the blitter off they are done by the CPU here. Copies
 * from system memory to video memory: the blitter's paged source (blt_sys), synchronous.
 * No C library: kernel32 only.
 */
#include "dd32.h"

__declspec(dllimport) u32 __stdcall GetTickCount(void);
__declspec(dllimport) void *__stdcall CreateFileA(const char *, u32, u32, void *, u32, u32, void *);
__declspec(dllimport) int __stdcall DeviceIoControl(void *, u32, void *, u32, void *, u32, u32 *, void *);
__declspec(dllimport) int __stdcall CloseHandle(void *);
__declspec(dllimport) u32 __stdcall GetCurrentProcessId(void);

static blk_t *blk;

/* ---- ports */
static inline void outb(u16 p, u8 v) { __asm__ volatile("outb %0, %1" : : "a"(v), "Nd"(p)); }
static inline void outw(u16 p, u16 v) { __asm__ volatile("outw %0, %1" : : "a"(v), "Nd"(p)); }
static inline u8 inb(u16 p) { u8 v; __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(p)); return v; }
static inline u16 inw(u16 p) { u16 v; __asm__ volatile("inw %1, %0" : "=a"(v) : "Nd"(p)); return v; }

/* ---- log (port E9h: QEMU -debugcon; the board ignores it) */
static void logs(const char *s) { if (blk && blk->log) while (*s) outb(0xE9, (u8)*s++); }
static void logx(u32 v) {
    if (!blk || !blk->log) return;
    outb(0xE9, ' ');
    for (int i = 28; i >= 0; i -= 4) outb(0xE9, (u8)"0123456789ABCDEF"[(v >> i) & 15]);
}
static void lognl(void) { if (blk && blk->log) outb(0xE9, '\n'); }

/* ---- the display hardware (ASVGA, Bochs VBE style: index 1CEh, data 1CFh) */
static void vbe_set(u16 idx, u16 val) { outw(0x1CE, idx); outw(0x1CF, val); }

/* ---- D3: the DirectDraw registers on the blitter's page. 060h write: display start (byte offset, 16-byte units);
 * 064h read (any of 060h-07Fh): { D3h, 0, flip pending (17), in vertical blank (16), 0, scan line (11:0) }. Read at
 * 064h, never at 060h: the CPU may hand a load from an address it has just stored to the stored value without
 * reading the register (store-to-load forwarding; the 16-bit side's BR_STATUS works around the same thing). */
static u32 dd3;                                 /* the registers are there (DriverInit) */
static u32 flip_seen;                           /* the hardware has shown the last flip pending */
#define ST_SIG   0xFF000000u
#define ST_PEND  0x00020000u
#define ST_VB    0x00010000u
static volatile u32 *dd3_reg(void) { return (volatile u32 *)(blk->regs_lin + 0x60); }
static u32 dd3_status(void) { return *(volatile u32 *)(blk->regs_lin + 0x64); }
static void dd3_detect(void) {
    dd3 = 0;
    if (!blk->regs_lin) return;
    outw(0x1CE, 0x28);
    if (!(inw(0x1CF) & 8)) return;              /* ASVGA features: bit 3 the DirectDraw registers */
    if ((dd3_status() & ST_SIG) != 0xD3000000u) return;
    dd3 = 1;
}

/* in vertical blank: D3 the whole blanking interval; else 3DAh bit 3 (the sync pulse, 2-6 lines) */
static int in_vb(void) { return dd3 ? (dd3_status() & ST_VB) != 0 : (inb(0x3DA) & 8) != 0; }

/* wait for the retrace to begin; ~100 ms at most (the retrace comes every 16.7 ms) */
static void wait_vb_begin(void) {
    u32 t0 = GetTickCount();
    while (in_vb()) if (GetTickCount() - t0 > 100) return;
    while (!in_vb()) if (GetTickCount() - t0 > 100) return;
}

static void wait_vb_end(void) {
    u32 t0 = GetTickCount();
    while (!in_vb()) if (GetTickCount() - t0 > 100) return;
    while (in_vb()) if (GetTickCount() - t0 > 100) return;
}

/* A flip is pending until the scanout has taken the new start: it takes it once per frame, so until a retrace
 * has been seen since (or a frame's time has passed). */
static int flip_busy(void) {
    if (!blk->flip_pending) return 0;
    if (dd3) {
        /* The hardware knows - once the start's store has reached it: a later load may pass the store (core 3
         * orders a load before an older store to another address), so until the hardware has shown the flip
         * pending once, it counts as pending for 2 ms (the store lands in microseconds; pending then lasts most of
         * a frame, so polling sees it). 100 ms: a guard, never a hang. */
        u32 dt = GetTickCount() - blk->flip_tick;
        if (dd3_status() & ST_PEND) {
            flip_seen = 1;
            if (dt <= 100) return 1;
        } else if (!flip_seen && dt <= 2) return 1;
        blk->flip_pending = 0;
        return 0;
    }
    if (in_vb() || GetTickCount() - blk->flip_tick > 17) { blk->flip_pending = 0; return 0; }
    return 1;
}

static void show(u32 off) {                     /* display start = byte offset in video memory */
    if (dd3) { *dd3_reg() = off; return; }
    u32 bpp = blk->bpp / 8, y = off / blk->pitch, x = (off % blk->pitch) / bpp;
    vbe_set(8, (u16)x);                         /* X_OFFSET */
    vbe_set(9, (u16)y);                         /* Y_OFFSET */
}

/* ---- D4: the blitter (blt2d.v; registers at the start of the page). The status is read as two 16-bit loads: a
 * dword load of the CMD register right after the CMD store would be handed the stored value by the CPU (store-to-
 * load forwarding); a load of another size waits for the store instead, so the read also comes after it. */
enum { BR_CMD, BR_DST, BR_SRC, BR_PITCH, BR_SIZE, BR_COLOR, BR_BG };
#define BR(n) (((volatile u32 *)blk->regs_lin)[n])
#define BLT_SPIN 0x400000u                      /* polls before the blitter counts as gone (as the 16-bit side) */
static u32 br_status(void) {
    volatile u16 *p = (volatile u16 *)blk->regs_lin;
    u32 lo = p[0];
    return (u32)p[1] << 16 | lo;
}
/* 1 busy, 0 idle; a status without the blitter's ID: acceleration off (blk->blt = 0), idle */
static int blt_busy(void) {
    if (!(blk->blt & 1)) return 0;
    u32 st = br_status();
    if (st >> 16 != 0x2D42) { logs("DD32: blitter lost"); logx(st); lognl(); blk->blt = 0; return 0; }
    return st & 1;
}
static int blt_lock(void) {                     /* 1: taken */
    u32 v = 1;
    __asm__ volatile("xchgl %0, %1" : "+r"(v), "+m"(blk->blt_lock) : : "memory");
    return v == 0;
}
static void blt_unlock(void) { __asm__ volatile("" : : : "memory"); blk->blt_lock = 0; }
/* the lock and an idle blitter: 1 taken, 0 not now (no wait), -1 given up - the blitter is off now, no lock held.
 * wait: spin for them (GDI holds the lock only briefly, a blit lasts less than a frame) */
static int blt_take(int wait) {
    for (u32 n = 0; ; n++) {
        if (blt_lock()) {
            if (!blt_busy()) return 1;
            blt_unlock();
        }
        if (!wait) return 0;
        if (n > BLT_SPIN) { logs("DD32: blitter stuck"); lognl(); blk->blt = 0; return -1; }
    }
}

/* the CPU's fill / copy (the blitter off or absent) */
static void cpu_fill(u32 dst, u32 pitch, u32 w, u32 h, u32 bpp, u32 c) {
    for (u32 y = 0; y < h; y++, dst += pitch) {
        if (bpp == 8) { u8 *p = (u8 *)dst; for (u32 x = 0; x < w; x++) p[x] = (u8)c; }
        else { u16 *p = (u16 *)dst; for (u32 x = 0; x < w; x++) p[x] = (u16)c; }
    }
}
static void cpu_move(u8 *d, const u8 *s, u32 n) {
    if (d < s) for (u32 i = 0; i < n; i++) d[i] = s[i];
    else for (u32 i = n; i--; ) d[i] = s[i];
}
static void cpu_copy(u32 dst, u32 dpitch, u32 src, u32 spitch, u32 bytes, u32 h) {
    if (dst > src) for (u32 y = h; y--; ) cpu_move((u8 *)(dst + y * dpitch), (u8 *)(src + y * spitch), bytes);
    else for (u32 y = 0; y < h; y++) cpu_move((u8 *)(dst + y * dpitch), (u8 *)(src + y * spitch), bytes);
}

/* one rectangle: a fill (src = 0) or a copy; addresses are flat, inside video memory. 0: WASSTILLDRAWING (only
 * without wait) */
static int blt_rect(u32 cmd, u32 dst, u32 dpitch, u32 src, u32 spitch, u32 w, u32 h, u32 color, int wait) {
    u32 bpp = blk->bpp, need = cmd == 1 ? 1 : 2;
    if (blk->blt & need) {
        int t = blt_take(wait);
        if (t == 0) return 0;
        if (t > 0 && (blk->blt & need)) {
            BR(BR_DST) = dst - blk->fb_lin;
            if (cmd == 2) BR(BR_SRC) = src - blk->fb_lin;
            BR(BR_PITCH) = spitch << 16 | (dpitch & 0xFFFF);
            BR(BR_SIZE) = h << 16 | w;
            if (cmd == 1) BR(BR_COLOR) = color;
            BR(BR_CMD) = cmd | (bpp == 16 ? 4 : 0);
            blt_unlock();
            return 1;
        }
        if (t > 0) blt_unlock();                /* (switched off while we waited) */
    }
    blk->st[ST_CPU]++;
    if (cmd == 1) cpu_fill(dst, dpitch, w, h, bpp, color);
    else cpu_copy(dst, dpitch, src, spitch, w * (bpp / 8), h);
    return 1;
}

/* ---- copies from system memory (a game's sprites or frame in system RAM) to video memory: the blitter's paged
 * source (blt2d.v version 6, CMD bit 4), as the 16-bit side's memory -> screen BitBlt. The physical pages of the
 * source come from ARTYVDD (DeviceIoControl code 1, _CopyPageTable) into the page table on the register page (the
 * 2 KB bit buffer: 512 entries = 2 MB). Synchronous: Blt returns once the blitter is done - DirectDraw locks a
 * system-memory surface without asking the driver, so the game may write the source as soon as Blt returns, and the
 * pages are only known present, not locked. Small copies (less than SYS_MIN bytes) cost less with the CPU than the
 * page-table call: the CPU does them here. */
#define SYS_MIN  4096u
#define SYS_PAGES 512u
#define CMD_PAGED 0x10u

/* ARTYVDD's handle: kernel handles are per process and this DLL's statics are shared by every process, so one per
 * process id (a few at a time; a process that has gone keeps its slot until it is reused) */
#define NVDD 8
static struct { u32 pid; void *h; } vdd_h[NVDD];
static u32 vdd_next;
static void *vdd_handle(int fresh) {
    u32 pid = GetCurrentProcessId(), i;
    for (i = 0; i < NVDD; i++) if (vdd_h[i].pid == pid) break;
    if (i < NVDD && !fresh) return vdd_h[i].h;
    void *h = CreateFileA("\\\\.\\ARTYVDD", 0, 0, 0, 3 /* OPEN_EXISTING */, 0, 0);
    if (i < NVDD) { if (vdd_h[i].h != (void *)-1) CloseHandle(vdd_h[i].h); }
    else i = vdd_next++ % NVDD;
    vdd_h[i].pid = pid; vdd_h[i].h = h;
    if (h == (void *)-1) { logs("DD32: no ARTYVDD"); lognl(); }
    return h;
}
/* the page-table entries of n pages from linear page first into pte; 1 when every page is present */
static int vdd_pages(u32 first, u32 n, u32 *pte) {
    u32 in[2] = { first, n };
    for (int fresh = 0; fresh < 2; fresh++) {
        void *h = vdd_handle(fresh);
        if (h == (void *)-1) return 0;
        u32 got = 0;
        if (DeviceIoControl(h, 1, in, sizeof in, pte, n * 4, &got, 0)) return got == n * 4;
    }
    return 0;                                   /* (a stale handle - a process id used again - was opened anew) */
}

/* one rectangle's blitter registers; the source is SRC bytes into the paged space whose page 0 is the source's first
 * page. With DD_FAKEBLT (QEMU: blk->blt bit 7) the CPU runs them as the blitter would (sys_fake), so the register
 * values are what is tested there. */
typedef struct { u32 dst, src, pitch, size, cmd; } pregs_t;
static pregs_t sys_regs(u32 dst, u32 dpitch, u32 src, u32 spitch, u32 base, u32 w, u32 h) {
    pregs_t r;
    r.dst = dst - blk->fb_lin;
    r.src = src - base;
    r.pitch = spitch << 16 | (dpitch & 0xFFFF);
    r.size = h << 16 | w;
    r.cmd = 2 | CMD_PAGED | (blk->bpp == 16 ? 4 : 0);
    return r;
}
static void sys_fake(const pregs_t *r, u32 base, const u32 *pte) {
    u32 bpp = r->cmd & 4 ? 2 : 1, w = (r->size & 0xFFFF) * bpp, h = r->size >> 16;
    u32 sp = r->pitch >> 16, dp = r->pitch & 0xFFFF;
    for (u32 y = 0; y < h; y++)
        for (u32 x = 0; x < w; x++) {
            u32 v = r->src + y * sp + x;        /* the paged space: page v >> 12 of the table */
            if (!(pte[v >> 12] & 1)) { logs("DD32: fake paged copy: page not present"); lognl(); return; }
            ((u8 *)(blk->fb_lin + r->dst + y * dp))[x] = ((u8 *)(base + (v & ~0xFFFu)))[v & 0xFFF];
        }
}

/* the rectangles of a SRCCOPY from system memory (sg) to video memory (dg) */
static u32 blt_sys(blt_t *d, surf_gbl *dg, surf_gbl *sg, rect_t *bd, rect_t *bs, int wait) {
    u32 n = d->IsClipped ? d->dwRectCnt : 1, bpp = blk->bpp / 8, sp = (u32)sg->lPitch, dp = (u32)dg->lPitch;
    u32 w = (u32)(bs->right - bs->left), h = (u32)(bs->bottom - bs->top);
    u32 start = sg->fpVidMem + (u32)bs->top * sp + (u32)bs->left * bpp, end = start + (h - 1) * sp + w * bpp - 1;
    u32 first = start >> 12, np = (end >> 12) - first + 1, base = first << 12;
    int paged = (blk->blt & 0x84) && w * h * bpp >= SYS_MIN && sg->lPitch > 0 && sp <= 0xFFFF && dp <= 0xFFFF;
    u32 pte[SYS_PAGES];
    if (paged && (np > SYS_PAGES || !vdd_pages(first, np, pte))) { paged = 0; blk->st[ST_SPAGES]++; }
    int locked = 0;
    if (blk->blt & 3) {                         /* the blitter idle and ours (a blit before this one may still be
                                                   writing the destination: the order is kept) */
        int t = blt_take(wait);
        if (t == 0) { d->ddRVal = DDERR_WASSTILLDRAWING; return HANDLED; }
        locked = t > 0;
    }
    if (paged && locked && (blk->blt & 4)) {
        for (u32 i = 0; i < np; i++) ((volatile u32 *)(blk->regs_lin + 0x800))[i] = pte[i] & 0xFFFFF000u;
    } else if (!(paged && (blk->blt & 0x80))) paged = 0;
    for (u32 i = 0; i < n; i++) {
        rect_t *r = d->IsClipped ? &d->prDestRects[i] : &d->rDest;
        if (r->right <= r->left || r->bottom <= r->top) continue;
        u32 rw = (u32)(r->right - r->left), rh = (u32)(r->bottom - r->top);
        u32 dst = dg->fpVidMem + (u32)r->top * dp + (u32)r->left * bpp;
        u32 src = sg->fpVidMem + (u32)(bs->top + (r->top - bd->top)) * sp + (u32)(bs->left + (r->left - bd->left)) * bpp;
        if (!paged) { cpu_copy(dst, dp, src, sp, rw * bpp, rh); continue; }
        pregs_t g = sys_regs(dst, dp, src, sp, base, rw, rh);
        if (!(blk->blt & 4)) { sys_fake(&g, base, pte); continue; }
        for (u32 k = 0; blt_busy(); k++)        /* (the previous rectangle; we hold the lock) */
            if (k > BLT_SPIN) { logs("DD32: blitter stuck"); lognl(); blk->blt = 0; break; }
        if (!(blk->blt & 4)) { cpu_copy(dst, dp, src, sp, rw * bpp, rh); paged = 0; continue; }
        BR(BR_DST) = g.dst; BR(BR_SRC) = g.src; BR(BR_PITCH) = g.pitch; BR(BR_SIZE) = g.size; BR(BR_CMD) = g.cmd;
    }
    if (locked) blt_unlock();
    if (paged && (blk->blt & 4))                /* done before Blt returns (see above) */
        for (u32 k = 0; blt_busy(); k++)
            if (k > BLT_SPIN) { logs("DD32: blitter stuck"); lognl(); blk->blt = 0; break; }
    blk->st[paged ? ST_SCOPY : ST_SCPU]++;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static int in_vram(surf_gbl *g) { return g && g->fpVidMem >= blk->fb_lin && g->fpVidMem < blk->fb_lin + blk->fb_size; }

/* ---- callbacks (each one logs its first call) */
static u32 seen;
#define FIRST(n, name) do { if (!(seen & (1u << (n)))) { seen |= 1u << (n); logs("DD32: first " name); lognl(); } } while (0)
static u32 __stdcall cb_DestroyDriver(void *p) {
    FIRST(0, "DestroyDriver");
    destroydriver_t *d = p;
    logs("DD32: DestroyDriver; blits: fill vcopy scopy scpu spages noth cpu");
    for (int i = 0; i <= ST_CPU; i++) logx(blk->st[i]);
    lognl();
    if (blk->flip_pending || blk->excl) show(0);
    blk->attached = 0; blk->flip_pending = 0; blk->excl = 0;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_GetScanLine(void *p) {      /* (D3 only) */
    FIRST(10, "GetScanLine");
    scanline_t *d = p;
    blk->calls++;
    u32 st = dd3_status();
    if (st & ST_VB) { d->ddRVal = DDERR_VERTICALBLANKINPROGRESS; return HANDLED; }
    d->dwScanLine = st & 0xFFF;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_Blt(void *p) {
    FIRST(11, "Blt");
    blt_t *d = p;
    blk->calls++;
    u32 cmd;
    if (d->dwFlags & DDBLT_COLORFILL) cmd = 1;
    else if ((d->dwFlags & DDBLT_ROP) && d->fx_dwROP == ROP_SRCCOPY) cmd = 2;
    else return NOTHANDLED;
    surf_gbl *dg = d->lpDDDestSurface ? d->lpDDDestSurface->lpGbl : 0;
    surf_gbl *sg = (cmd == 2 && d->lpDDSrcSurface) ? d->lpDDSrcSurface->lpGbl : 0;
    int sys = cmd == 2 && sg && !in_vram(sg) && (d->lpDDSrcSurface->ddsCaps & DDSCAPS_SYSTEMMEMORY);
    if (!in_vram(dg) || (cmd == 2 && !sys && !in_vram(sg))) { blk->st[ST_NOTH]++; return NOTHANDLED; }
    rect_t *bd = d->IsClipped ? &d->rOrigDest : &d->rDest, *bs = d->IsClipped ? &d->rOrigSrc : &d->rSrc;
    if (cmd == 2 && (bd->right - bd->left != bs->right - bs->left || bd->bottom - bd->top != bs->bottom - bs->top ||
                     bs->right <= bs->left || bs->bottom <= bs->top)) {
        blk->st[ST_NOTH]++;
        return NOTHANDLED;                      /* (a stretch: not in our caps) */
    }
    if (sys) return blt_sys(d, dg, sg, bd, bs, (d->dwFlags & DDBLT_WAIT) != 0);
    blk->st[cmd == 1 ? ST_FILL : ST_VCOPY]++;
    u32 n = d->IsClipped ? d->dwRectCnt : 1, bpp = blk->bpp / 8;
    int wait = (d->dwFlags & DDBLT_WAIT) != 0;
    for (u32 i = 0; i < n; i++) {
        rect_t *r = d->IsClipped ? &d->prDestRects[i] : &d->rDest;
        if (r->right <= r->left || r->bottom <= r->top) continue;
        u32 dst = dg->fpVidMem + (u32)r->top * (u32)dg->lPitch + (u32)r->left * bpp, src = 0, sp = 0;
        if (cmd == 2) {
            i32 sx = bs->left + (r->left - bd->left), sy = bs->top + (r->top - bd->top);
            src = sg->fpVidMem + (u32)sy * (u32)sg->lPitch + (u32)sx * bpp;
            sp = (u32)sg->lPitch;
        }
        /* only the first rectangle may answer WASSTILLDRAWING: after that the blit has begun */
        if (!blt_rect(cmd, dst, (u32)dg->lPitch, src, sp, (u32)(r->right - r->left), (u32)(r->bottom - r->top),
                      d->fx_dwFillColor, wait || i > 0)) {
            d->ddRVal = DDERR_WASSTILLDRAWING;
            return HANDLED;
        }
    }
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_GetBltStatus(void *p) {
    FIRST(12, "GetBltStatus");
    status_t *d = p;
    blk->calls++;
    d->ddRVal = (blt_busy() || ((d->dwFlags & DDGBS_CANBLT) && blk->blt_lock)) ? DDERR_WASSTILLDRAWING : DD_OK;
    return HANDLED;
}

/* (D5) GetDriverInfo: DirectDraw asks for the newer callback sets by GUID; we have none of them (DirectDraw counts the
 * heap's free memory itself - GetAvailDriverMemory is for memory a driver manages outside the heaps, which we do not
 * have). Setting it tells DirectDraw the driver knows the DirectX 5 protocol. */
static u32 __stdcall cb_GetDriverInfo(void *p) {
    FIRST(13, "GetDriverInfo");
    getdrvinfo_t *d = p;
    logs("DD32: GetDriverInfo"); logx(d->guid[0]); lognl();
    d->dwActualSize = 0;
    d->ddRVal = DDERR_CURRENTLYNOTAVAIL;
    return HANDLED;
}

static u32 __stdcall cb_CanCreateSurface(void *p) {
    FIRST(1, "CanCreateSurface");
    cancreate_t *d = p;
    blk->calls++;
    d->ddRVal = d->bIsDifferentPixelFormat ? DDERR_INVALIDPIXELFORMAT : DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_WaitForVerticalBlank(void *p) {
    FIRST(2, "WaitForVerticalBlank");
    waitvb_t *d = p;
    blk->calls++;
    switch (d->dwFlags) {
    case DDWAITVB_I_TESTVB: d->bIsInVB = in_vb(); break;
    case DDWAITVB_BLOCKBEGIN: wait_vb_begin(); break;
    case DDWAITVB_BLOCKEND: wait_vb_end(); break;
    default: d->ddRVal = DDERR_UNSUPPORTED; return HANDLED;
    }
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_SetExclusiveMode(void *p) {
    FIRST(3, "SetExclusiveMode");
    togdi_t *d = p;
    logs("DD32: SetExclusiveMode"); logx(d->dwToGDI); lognl();
    blk->excl = d->dwToGDI;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_FlipToGDISurface(void *p) {
    FIRST(4, "FlipToGDISurface");
    togdi_t *d = p;
    logs("DD32: FlipToGDISurface"); lognl();
    show(0);
    blk->flip_pending = 0;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_Flip(void *p) {
    FIRST(5, "Flip");
    flip_t *d = p;
    blk->calls++;
    if (flip_busy() || blt_busy()) { d->ddRVal = DDERR_WASSTILLDRAWING; return HANDLED; }
    u32 a = d->lpSurfTarg->lpGbl->fpVidMem;
    if (a < blk->fb_lin || a >= blk->fb_lin + blk->fb_size) { d->ddRVal = DDERR_UNSUPPORTED; return HANDLED; }
    flip_seen = 0;
    show(a - blk->fb_lin);
    blk->flip_pending = !(d->dwFlags & DDFLIP_NOVSYNC);
    blk->flip_tick = GetTickCount();
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_GetFlipStatus(void *p) {
    FIRST(6, "GetFlipStatus");
    status_t *d = p;
    blk->calls++;
    d->ddRVal = (flip_busy() || ((d->dwFlags & DDGFS_CANFLIP) && blt_busy())) ? DDERR_WASSTILLDRAWING : DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_Lock(void *p) {
    FIRST(7, "Lock");
    lock_t *d = p;
    blk->calls++;
    if (blt_busy()) {                           /* a blit may still be writing it (DirectDraw retries on DDLOCK_WAIT) */
        d->ddRVal = DDERR_WASSTILLDRAWING;
        return HANDLED;
    }
    return NOTHANDLED;                          /* DirectDraw computes the pointer from fpVidMem */
}

static u32 __stdcall cb_Unlock(void *p) {
    FIRST(8, "Unlock");
    unlock_t *d = p;
    d->ddRVal = DD_OK;
    return HANDLED;
}

static u32 __stdcall cb_SetEntries(void *p) {
    FIRST(9, "SetEntries");
    setentries_t *d = p;
    blk->calls++;
    if (blk->bpp == 8 && d->dwBase < 256) {      /* PALETTEENTRY: red, green, blue, flags; the DAC is 8-bit at 8 bpp */
        u32 n = d->dwNumEntries;
        if (n > 256 - d->dwBase) n = 256 - d->dwBase;
        outb(0x3C8, (u8)d->dwBase);
        for (u32 i = 0; i < n; i++) {
            outb(0x3C9, d->lpEntries[4 * i]);
            outb(0x3C9, d->lpEntries[4 * i + 1]);
            outb(0x3C9, d->lpEntries[4 * i + 2]);
        }
    }
    d->ddRVal = DD_OK;
    return HANDLED;
}

/* ---- DriverInit: called by DirectDraw with the context ARTYSVGA gave it (may be called again, and with 0) */
__declspec(dllexport) u32 __stdcall DriverInit(u32 ctx) {
    if (!ctx) return 1;
    blk_t *b = (blk_t *)ctx;
    if (b->magic != BLK_MAGIC || b->lin != ctx) return 0;
    blk = b;
    b->ddcb.dwSize = sizeof(ddcb_t);
    b->ddcb.DestroyDriver = cb_DestroyDriver;
    b->ddcb.WaitForVerticalBlank = cb_WaitForVerticalBlank;
    b->ddcb.CanCreateSurface = cb_CanCreateSurface;
    b->ddcb.SetExclusiveMode = cb_SetExclusiveMode;
    b->ddcb.FlipToGDISurface = cb_FlipToGDISurface;
    b->ddcb.dwFlags = CB32_DESTROYDRIVER | CB32_WAITFORVERTICALBLANK | CB32_CANCREATESURFACE |
                      CB32_SETEXCLUSIVEMODE | CB32_FLIPTOGDISURFACE;
    dd3_detect();
    if (dd3) { b->ddcb.GetScanLine = cb_GetScanLine; b->ddcb.dwFlags |= CB32_GETSCANLINE; }
    b->surfcb.dwSize = sizeof(surfcb_t);
    b->surfcb.Flip = cb_Flip;
    b->surfcb.Lock = cb_Lock;
    b->surfcb.Unlock = cb_Unlock;
    b->surfcb.GetFlipStatus = cb_GetFlipStatus;
    b->surfcb.dwFlags = SURFCB32_FLIP | SURFCB32_LOCK | SURFCB32_UNLOCK | SURFCB32_GETFLIPSTATUS;
    b->surfcb.Blt = cb_Blt;                     /* (D4: DirectDraw calls it only for what the caps say - dd16.inc) */
    b->surfcb.GetBltStatus = cb_GetBltStatus;
    b->surfcb.dwFlags |= SURFCB32_BLT | SURFCB32_GETBLTSTATUS;
    b->palcb.dwSize = sizeof(palcb_t);
    b->palcb.SetEntries = cb_SetEntries;
    b->palcb.dwFlags = PALCB32_SETENTRIES;
    b->getdrvinfo = cb_GetDriverInfo;
    b->dll_ok = 1;
    logs("DD32: DriverInit"); logx(ctx); logx(b->fb_lin); logx(b->scr_w); logx(b->scr_h); logx(b->bpp); logx(dd3);
    lognl();
    return 1;
}

int __stdcall DllMain(void *inst, u32 reason, void *res) { (void)inst; (void)reason; (void)res; return 1; }
