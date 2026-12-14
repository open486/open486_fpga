// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ARTYSVGA.SYS: Windows 2000 / XP video miniport for the Arty 7 SVGA w HW Acceleration (ASVGA) hardware.
// Spec: drivers/winxp/SPEC.md, section 2.2.
//
// - Detection: ASVGA ID B0C0h-B0C5h at 1CEh / 1CFh (also true in QEMU), the features register 28h (0 in QEMU) and
//   the blitter ID at E0FFF7E0h (board only).
// - Modes: 640x480, 800x600, 1024x768 at 8 and 16 bpp (what svga_scanout.v shows), set through the DISPI registers
//   directly (no int 10h). The display driver (ARTYDISP.DLL) draws.
// - HwResetHw: ASVGA off, so the VGA (blue screen, int 10h text mode) shows again.
// - A PnP-style miniport (power and child callbacks present) on the root devnode our installer creates.
// Log: text on port E9h (QEMU -debugcon), left out with -DNOLOG (board builds).
#include <ntdef.h>
#include <devioctl.h>
#include <ddk/dderror.h>
#include <ddk/miniport.h>
#include <ntddvdeo.h>
#include <ddk/video.h>
#include "arty.h"

// fault injection for the fails-before checks (spec 4.4); never set in a release build
#ifndef BUG_STRIDE
#define BUG_STRIDE 0
#endif

typedef struct {
    USHORT x, y, bpp;
} ARTY_MODE;

static const ARTY_MODE modes[ARTY_NUM_MODES] = {
    { 640, 480, 8 }, { 800, 600, 8 }, { 1024, 768, 8 },
    { 640, 480, 16 }, { 800, 600, 16 }, { 1024, 768, 16 },
};

typedef struct {
    PHYSICAL_ADDRESS fb_phys;
    ULONG   vram;                   // bytes of video memory (index 10 x 64 KB)
    PVOID   fb;                     // our own mapping (clears)
    ULONG   features;               // index 28h
    ULONG   blt_id;                 // ID / STATUS at the alias, 0 without the register page
    PHYSICAL_ADDRESS regs_phys;
    ULONG   accel;                  // AccelMask (registry), cut to the hardware
    ULONG   mode_ok;                // bit i: modes[i] fits video memory and the GETCAPS maxima
    ULONG   cur;                    // current mode index, ~0 = none
} DEVEXT;

// ---------------------------------------------------------------- log (port E9h)
#ifdef NOLOG
#define LOG(s)          do { } while (0)
#define LOGHEX(v)       do { } while (0)
#else
static void LOG(const char *s)
{
    while (*s) VideoPortWritePortUchar((PUCHAR)0xE9, (UCHAR)*s++);
}
static void LOGHEX(ULONG v)
{
    int i;
    for (i = 28; i >= 0; i -= 4) VideoPortWritePortUchar((PUCHAR)0xE9, (UCHAR)"0123456789ABCDEF"[(v >> i) & 15]);
    VideoPortWritePortUchar((PUCHAR)0xE9, ' ');
}
#endif

// ---------------------------------------------------------------- ASVGA registers
static void wr(USHORT index, USHORT v)
{
    VideoPortWritePortUshort((PUSHORT)ASVGA_INDEX, index);
    VideoPortWritePortUshort((PUSHORT)ASVGA_DATA, v);
}

static USHORT rd(USHORT index)
{
    VideoPortWritePortUshort((PUSHORT)ASVGA_INDEX, index);
    return VideoPortReadPortUshort((PUSHORT)ASVGA_DATA);
}

static ULONG stride_of(ULONG i)
{
    return (ULONG)modes[i].x * (modes[i].bpp / 8);
}

// the DISPI mode-set sequence of the VGA BIOS (docs/VGA_BIOS_IMPL.md 8.5)
static void set_mode(DEVEXT *d, ULONG i, BOOLEAN clear)
{
    ULONG stride = stride_of(i);
    USHORT vw = modes[i].x + (BUG_STRIDE ? 16 : 0);
    wr(ASVGA_ENABLE, 0);
    wr(ASVGA_BPP, modes[i].bpp);
    wr(ASVGA_XRES, modes[i].x);
    wr(ASVGA_YRES, modes[i].y);
    wr(ASVGA_BANK, 0);
    wr(ASVGA_VIRT_WIDTH, vw);
    wr(ASVGA_VIRT_HEIGHT, (USHORT)(d->vram / stride));
    wr(ASVGA_X_OFFSET, 0);
    wr(ASVGA_Y_OFFSET, 0);
    if (clear && d->fb) VideoPortZeroDeviceMemory(d->fb, stride * modes[i].y);
    wr(ASVGA_ENABLE, ASVGA_EN_ON | ASVGA_EN_LFB | ASVGA_EN_NOCLEAR | (modes[i].bpp == 8 ? ASVGA_EN_DAC8 : 0));
    // again after ENABLE: QEMU's DISPI sets VIRT_WIDTH back to XRES (and the offsets to 0) when ENABLE is written,
    // ASVGA keeps them. Writing them last makes both run the pitch we wrote (and lets the QEMU tests see it).
    wr(ASVGA_VIRT_WIDTH, vw);
    wr(ASVGA_VIRT_HEIGHT, (USHORT)(d->vram / stride));
    wr(ASVGA_X_OFFSET, 0);
    wr(ASVGA_Y_OFFSET, 0);
    d->cur = i;
    LOG("artysvga: mode "); LOGHEX(modes[i].x); LOGHEX(modes[i].y); LOGHEX(modes[i].bpp); LOG("\n");
}

static void mode_info(DEVEXT *d, ULONG i, VIDEO_MODE_INFORMATION *m)
{
    ULONG stride = stride_of(i);
    VideoPortZeroMemory(m, sizeof(*m));
    m->Length = sizeof(*m);
    m->ModeIndex = i;
    m->VisScreenWidth = modes[i].x;
    m->VisScreenHeight = modes[i].y;
    m->ScreenStride = stride;
    m->NumberOfPlanes = 1;
    m->BitsPerPlane = modes[i].bpp;
    m->Frequency = 60;
    m->XMillimeter = 320;
    m->YMillimeter = 240;
    m->AttributeFlags = VIDEO_MODE_COLOR | VIDEO_MODE_GRAPHICS | VIDEO_MODE_LINEAR;
    if (modes[i].bpp == 8) {
        m->NumberRedBits = m->NumberGreenBits = m->NumberBlueBits = 8;   // 8-bit DAC
        m->AttributeFlags |= VIDEO_MODE_PALETTE_DRIVEN | VIDEO_MODE_MANAGED_PALETTE;
    } else {
        m->NumberRedBits = 5; m->NumberGreenBits = 6; m->NumberBlueBits = 5;
        m->RedMask = 0xF800; m->GreenMask = 0x07E0; m->BlueMask = 0x001F;
    }
    m->VideoMemoryBitmapWidth = modes[i].x;
    m->VideoMemoryBitmapHeight = d->vram / stride;
}

// ---------------------------------------------------------------- registry
static VP_STATUS NTAPI reg_cb(PVOID hw, PVOID ctx, PWSTR name, PVOID data, ULONG len)
{
    (void)hw; (void)name;
    if (len != sizeof(ULONG)) return ERROR_INVALID_PARAMETER;
    *(ULONG *)ctx = *(ULONG *)data;
    return NO_ERROR;
}

// ---------------------------------------------------------------- miniport callbacks
static VIDEO_ACCESS_RANGE ranges[] = {
    // RangeStart, RangeLength, InIoSpace, Visible, Shareable, Passive
    { { { ASVGA_INDEX, 0 } }, 4, 1, 0, 0, 0 },          // 1CEh-1D1h (the CPU splits 1CFh into 1CCh / 1D0h)
    { { { 0x3C0, 0 } }, 0x20, 1, 0, 1, 0 },             // VGA 3C0h-3DFh: the DAC (shared with VgaSave)
    { { { ARTY_FB_PHYS, 0 } }, 0x200000, 0, 0, 0, 0 },  // framebuffer (length from index 10)
    { { { ARTY_REGS_PHYS, 0 } }, ARTY_REGS_LEN, 0, 0, 0, 0 },  // register page (board only)
};
#define NRANGES_NOREGS 3

static VIDEO_ACCESS_RANGE legacy[] = {
    { { { 0x3B0, 0 } }, 0x0C, 1, 1, 1, 0 },
    { { { 0x3C0, 0 } }, 0x20, 1, 1, 1, 0 },
    { { { 0xA0000, 0 } }, 0x20000, 0, 0, 1, 0 },
};

static VP_STATUS NTAPI find_adapter(PVOID hw, PVOID ctx, PWSTR arg, PVIDEO_PORT_CONFIG_INFO ci, PUCHAR again)
{
    DEVEXT *d = hw;
    USHORT id;
    ULONG n, i, accel, maxx, maxy, maxb;
    VP_STATUS st;
    (void)ctx; (void)arg;
    *again = FALSE;
    if (ci->Length < SIZE_OF_NT4_VIDEO_PORT_CONFIG_INFO) return ERROR_INVALID_PARAMETER;

    id = rd(ASVGA_ID);
    LOG("artysvga: find_adapter id "); LOGHEX(id); LOG("\n");
    if (id < ASVGA_ID_MIN || id > ASVGA_ID_MAX) return ERROR_DEV_NOT_EXIST;

    d->vram = (ULONG)rd(ASVGA_VMEM_64K) << 16;
    if (d->vram < 0x100000 || d->vram > 0x1000000) d->vram = 0x200000;
    d->features = rd(ASVGA_FEATURES);
    ranges[2].RangeLength = d->vram;
    n = d->features ? 4 : NRANGES_NOREGS;
    st = VideoPortVerifyAccessRanges(hw, n, ranges);
    if (st != NO_ERROR) {
        LOG("artysvga: VerifyAccessRanges failed "); LOGHEX(st); LOG("\n");
        return st;
    }

    d->fb_phys.QuadPart = ARTY_FB_PHYS;
    d->regs_phys.QuadPart = ARTY_REGS_PHYS;
    d->fb = VideoPortGetDeviceBase(hw, d->fb_phys, d->vram, FALSE);
    d->blt_id = 0;
    if (d->features) {
        PUCHAR regs = VideoPortGetDeviceBase(hw, d->regs_phys, ARTY_REGS_LEN, FALSE);
        if (regs) {
            d->blt_id = VideoPortReadRegisterUlong((PULONG)(regs + BR_STATUS_ALIAS));
            VideoPortFreeDeviceBase(hw, regs);
        }
    }

#ifdef BLT_SOFT
    // the display driver's CPU model of the blitter stands in for the hardware (QEMU tests): ID 2D42h, version 6
    if (!d->features) d->blt_id = ((ULONG)BLT_ID << 16) | 0x0600;
#endif

    // the modes: within the GETCAPS maxima and video memory
    wr(ASVGA_ENABLE, ASVGA_EN_GETCAPS);
    maxx = rd(ASVGA_XRES); maxy = rd(ASVGA_YRES); maxb = rd(ASVGA_BPP);
    wr(ASVGA_ENABLE, 0);
    d->mode_ok = 0;
    for (i = 0; i < ARTY_NUM_MODES; i++)
        if (modes[i].x <= maxx && modes[i].y <= maxy && modes[i].bpp <= maxb &&
            stride_of(i) * modes[i].y <= d->vram)
            d->mode_ok |= 1u << i;

    // AccelMask: registry (default all), cut to the hardware
    accel = ACCEL_ALL;
    VideoPortGetRegistryParameters(hw, L"AccelMask", FALSE, reg_cb, &accel);
    if ((d->blt_id >> 16) != BLT_ID) accel = 0;
    else {
        ULONG ver = (d->blt_id >> 8) & 0xFF;
        if (ver < 3) accel &= ~ACCEL_COPY;
        if (ver < 4) accel &= ~ACCEL_CURSOR;
        if (ver < 5) accel &= ~ACCEL_TEXT;
    }
    d->accel = accel;
    d->cur = ~0u;

    // what Windows shows in the adapter properties
    {
        static WCHAR chip[] = L"Arty 7 SVGA (ASVGA)";
        static WCHAR dac[] = L"8-bit DAC";
        static WCHAR name[] = L"Arty 7 SVGA w HW Acceleration";
        ULONG mem = d->vram;
        VideoPortSetRegistryParameters(hw, L"HardwareInformation.ChipType", chip, sizeof(chip));
        VideoPortSetRegistryParameters(hw, L"HardwareInformation.DacType", dac, sizeof(dac));
        VideoPortSetRegistryParameters(hw, L"HardwareInformation.MemorySize", &mem, sizeof(mem));
        VideoPortSetRegistryParameters(hw, L"HardwareInformation.AdapterString", name, sizeof(name));
    }

    // the VDM / full-screen emulation: none
    ci->NumEmulatorAccessEntries = 0;
    ci->EmulatorAccessEntries = NULL;
    ci->EmulatorAccessEntriesContext = 0;
    ci->VdmPhysicalVideoMemoryAddress.QuadPart = 0;
    ci->VdmPhysicalVideoMemoryLength = 0;
    ci->HardwareStateSize = 0;

    LOG("artysvga: vram "); LOGHEX(d->vram); LOG("features "); LOGHEX(d->features);
    LOG("blt "); LOGHEX(d->blt_id); LOG("modes "); LOGHEX(d->mode_ok); LOG("accel "); LOGHEX(d->accel); LOG("\n");
    return NO_ERROR;
}

static BOOLEAN NTAPI initialize(PVOID hw)
{
    (void)hw;
    return TRUE;
}

static BOOLEAN NTAPI reset_hw(PVOID hw, ULONG cols, ULONG rows)
{
    (void)cols; (void)rows;
    wr(ASVGA_ENABLE, 0);
    ((DEVEXT *)hw)->cur = ~0u;
    return FALSE;                   // the HAL then sets text mode through int 10h
}

static VP_STATUS NTAPI get_power(PVOID hw, ULONG id, PVIDEO_POWER_MANAGEMENT p)
{
    (void)hw; (void)id; (void)p;
    return NO_ERROR;                // nothing to switch: every state is accepted and changes nothing
}

static VP_STATUS NTAPI set_power(PVOID hw, ULONG id, PVIDEO_POWER_MANAGEMENT p)
{
    (void)hw; (void)id; (void)p;
    return NO_ERROR;
}

static VP_STATUS NTAPI get_child(PVOID hw, PVIDEO_CHILD_ENUM_INFO ei, PVIDEO_CHILD_TYPE type, PUCHAR desc,
                                 PULONG uid, PULONG unused)
{
    (void)hw; (void)ei; (void)type; (void)desc; (void)uid; (void)unused;
    return ERROR_NO_MORE_DEVICES;
}

static BOOLEAN NTAPI start_io(PVOID hw, PVIDEO_REQUEST_PACKET rp)
{
    DEVEXT *d = hw;
    VP_STATUS st = NO_ERROR;
    ULONG i, n;
    rp->StatusBlock->Information = 0;

    switch (rp->IoControlCode) {
    case IOCTL_VIDEO_QUERY_NUM_AVAIL_MODES: {
        VIDEO_NUM_MODES *nm = rp->OutputBuffer;
        if (rp->OutputBufferLength < sizeof(*nm)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        for (n = 0, i = 0; i < ARTY_NUM_MODES; i++) if (d->mode_ok & (1u << i)) n++;
        nm->NumModes = n;
        nm->ModeInformationLength = sizeof(VIDEO_MODE_INFORMATION);
        rp->StatusBlock->Information = sizeof(*nm);
        break;
    }
    case IOCTL_VIDEO_QUERY_AVAIL_MODES: {
        VIDEO_MODE_INFORMATION *m = rp->OutputBuffer;
        for (n = 0, i = 0; i < ARTY_NUM_MODES; i++) if (d->mode_ok & (1u << i)) n++;
        if (rp->OutputBufferLength < n * sizeof(*m)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        for (i = 0; i < ARTY_NUM_MODES; i++) if (d->mode_ok & (1u << i)) mode_info(d, i, m++);
        rp->StatusBlock->Information = n * sizeof(*m);
        break;
    }
    case IOCTL_VIDEO_SET_CURRENT_MODE: {
        VIDEO_MODE *vm = rp->InputBuffer;
        if (rp->InputBufferLength < sizeof(*vm)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        i = vm->RequestedMode & 0xFFFF;
        if (i >= ARTY_NUM_MODES || !(d->mode_ok & (1u << i))) { st = ERROR_INVALID_PARAMETER; break; }
        set_mode(d, i, !(vm->RequestedMode & VIDEO_MODE_NO_ZERO_MEMORY));
        break;
    }
    case IOCTL_VIDEO_QUERY_CURRENT_MODE:
        if (d->cur >= ARTY_NUM_MODES) { st = ERROR_INVALID_FUNCTION; break; }
        if (rp->OutputBufferLength < sizeof(VIDEO_MODE_INFORMATION)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        mode_info(d, d->cur, rp->OutputBuffer);
        rp->StatusBlock->Information = sizeof(VIDEO_MODE_INFORMATION);
        break;
    case IOCTL_VIDEO_RESET_DEVICE:
        wr(ASVGA_ENABLE, 0);
        d->cur = ~0u;
        LOG("artysvga: reset\n");
        break;
    case IOCTL_VIDEO_MAP_VIDEO_MEMORY: {
        VIDEO_MEMORY *vm = rp->InputBuffer;
        VIDEO_MEMORY_INFORMATION *mi = rp->OutputBuffer;
        ULONG len = d->vram, io = 0;
        if (rp->InputBufferLength < sizeof(*vm) || rp->OutputBufferLength < sizeof(*mi)) {
            st = ERROR_INSUFFICIENT_BUFFER; break;
        }
        mi->VideoRamBase = vm->RequestedVirtualAddress;
        st = VideoPortMapMemory(hw, d->fb_phys, &len, &io, &mi->VideoRamBase);
        if (st != NO_ERROR) break;
        mi->VideoRamLength = len;
        mi->FrameBufferBase = mi->VideoRamBase;
        mi->FrameBufferLength = len;
        rp->StatusBlock->Information = sizeof(*mi);
        break;
    }
    case IOCTL_VIDEO_UNMAP_VIDEO_MEMORY: {
        VIDEO_MEMORY *vm = rp->InputBuffer;
        if (rp->InputBufferLength < sizeof(*vm)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        st = VideoPortUnmapMemory(hw, vm->RequestedVirtualAddress, 0);
        break;
    }
    case IOCTL_VIDEO_QUERY_PUBLIC_ACCESS_RANGES: {
        VIDEO_PUBLIC_ACCESS_RANGES *pr = rp->OutputBuffer;
        ULONG len = ARTY_REGS_LEN, io = 0;
        if ((d->blt_id >> 16) != BLT_ID) { st = ERROR_DEV_NOT_EXIST; break; }
        if (rp->OutputBufferLength < sizeof(*pr)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        pr->InIoSpace = 0;
        pr->MappedInIoSpace = 0;
        pr->VirtualAddress = NULL;
        st = VideoPortMapMemory(hw, d->regs_phys, &len, &io, &pr->VirtualAddress);
        if (st == NO_ERROR) rp->StatusBlock->Information = sizeof(*pr);
        break;
    }
    case IOCTL_VIDEO_FREE_PUBLIC_ACCESS_RANGES: {
        VIDEO_MEMORY *vm = rp->InputBuffer;
        if (rp->InputBufferLength < sizeof(*vm)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        st = VideoPortUnmapMemory(hw, vm->RequestedVirtualAddress, 0);
        break;
    }
    case IOCTL_VIDEO_SET_COLOR_REGISTERS: {
        VIDEO_CLUT *c = rp->InputBuffer;
        if (rp->InputBufferLength < sizeof(*c) - sizeof(c->LookupTable) ||
            rp->InputBufferLength < (sizeof(*c) - sizeof(c->LookupTable)) + c->NumEntries * sizeof(ULONG) ||
            (ULONG)c->FirstEntry + c->NumEntries > 256) {
            st = ERROR_INVALID_PARAMETER; break;
        }
        // 3C8h index, 3C9h R, G, B; 8-bit values (8-bit DAC: ENABLE bit 5). The board snoops these into the
        // SVGA palette; QEMU's VBE DAC works the same way.
        VideoPortWritePortUchar((PUCHAR)0x3C8, (UCHAR)c->FirstEntry);
        for (i = 0; i < c->NumEntries; i++) {
            VideoPortWritePortUchar((PUCHAR)0x3C9, c->LookupTable[i].RgbArray.Red);
            VideoPortWritePortUchar((PUCHAR)0x3C9, c->LookupTable[i].RgbArray.Green);
            VideoPortWritePortUchar((PUCHAR)0x3C9, c->LookupTable[i].RgbArray.Blue);
        }
        break;
    }
    case IOCTL_ARTY_GET_INFO: {
        ARTY_INFO *ai = rp->OutputBuffer;
        if (rp->OutputBufferLength < sizeof(*ai)) { st = ERROR_INSUFFICIENT_BUFFER; break; }
        ai->Version = 1;
        ai->Features = d->features;
        ai->BlitterId = d->blt_id;
        ai->AccelMask = d->accel;
        ai->VideoMemory = d->vram;
        rp->StatusBlock->Information = sizeof(*ai);
        break;
    }
    default:
        st = ERROR_INVALID_FUNCTION;
        break;
    }
    rp->StatusBlock->Status = st;
    return TRUE;
}

ULONG NTAPI DriverEntry(PVOID ctx1, PVOID ctx2)
{
    VIDEO_HW_INITIALIZATION_DATA h;
    ULONG st;
    VideoPortZeroMemory(&h, sizeof(h));
    h.HwInitDataSize = SIZE_OF_W2K_VIDEO_HW_INITIALIZATION_DATA;     // Windows 2000 and XP
    h.AdapterInterfaceType = Isa;
    h.HwFindAdapter = find_adapter;
    h.HwInitialize = initialize;
    h.HwStartIO = start_io;
    h.HwResetHw = reset_hw;
    h.HwDeviceExtensionSize = sizeof(DEVEXT);
    h.HwGetPowerState = get_power;
    h.HwSetPowerState = set_power;
    h.HwGetVideoChildDescriptor = get_child;
    h.HwLegacyResourceList = legacy;
    h.HwLegacyResourceCount = sizeof(legacy) / sizeof(legacy[0]);
    st = VideoPortInitialize(ctx1, ctx2, &h, NULL);
    LOG("artysvga: VideoPortInitialize "); LOGHEX(st); LOG("\n");
    return st;
}
