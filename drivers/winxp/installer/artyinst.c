// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ARTYINST.EXE: installs (or removes) the open486 drivers on Windows 2000 / XP: the Arty 7 SVGA w HW Acceleration
// display driver (ours), the NE2000 and the Sound Blaster 16 (Windows' own drivers, through our INFs).
// The board has no PCI and no PnP BIOS, so Windows finds none of these devices by itself (spec 2.9: only the
// legacy VgaSave service drives the VGA; the ISA cards are never detected). For each one this creates a
// root-enumerated device with our hardware ID and installs its INF (next to this program) on it - what
// "devcon install" does, and what Add Hardware > Have Disk does by hand. The NE2000 / SB16 INFs give their fixed
// resources as a hardwired factory configuration (FactDef), which Windows applies to such a device.
//
//   ARTYINST [what]           install (or update) from the folder this program is in
//   ARTYINST [what] /reboot   the same, then restart Windows if it needs one
//   ARTYINST [what] /u        remove those devices (the files stay)
//   ARTYINST /restart         only restart Windows (for test scripts)
// what: any of /display /net /sound (default: all three).
// Exit code: 0 done, 3 done and a restart is needed, 1 something failed.
#include <windows.h>
#include <setupapi.h>
#include <newdev.h>
#include <initguid.h>
#include <devguid.h>
#include <stdio.h>
#include <string.h>

struct dev {
    const char *opt, *name, *hwid, *inf, *cls;
    const GUID *guid;
};
static const struct dev devs[] = {
    { "/display", "display driver (Arty 7 SVGA)", "ARTY\\ASVGA",       "ARTYSVGA.INF", "Display", &GUID_DEVCLASS_DISPLAY },
    { "/net",     "NE2000 network card",          "O486\\NE2000_ISA",  "O486NE.INF",   "Net",     &GUID_DEVCLASS_NET },
    { "/sound",   "Sound Blaster 16",             "O486\\SB16_ISA",    "O486SB16.INF", "MEDIA",   &GUID_DEVCLASS_MEDIA },
};
#define NDEV (int)(sizeof(devs) / sizeof(devs[0]))

static int has_hwid(HDEVINFO set, SP_DEVINFO_DATA *dev, const char *hwid)
{
    char buf[1024];
    DWORD type, need;
    const char *p;
    if (!SetupDiGetDeviceRegistryPropertyA(set, dev, SPDRP_HARDWAREID, &type, (BYTE *)buf, sizeof(buf) - 2, &need))
        return 0;
    buf[sizeof(buf) - 2] = buf[sizeof(buf) - 1] = 0;
    for (p = buf; *p; p += strlen(p) + 1)
        if (!lstrcmpiA(p, hwid)) return 1;
    return 0;
}

// count (and with remove, remove) the devices with d's hardware ID
static int for_each_ours(const struct dev *d, int remove)
{
    HDEVINFO set = SetupDiGetClassDevsA(d->guid, NULL, NULL, 0);
    SP_DEVINFO_DATA dev;
    DWORD i;
    int n = 0;
    if (set == INVALID_HANDLE_VALUE) return 0;
    dev.cbSize = sizeof(dev);
    for (i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++) {
        if (!has_hwid(set, &dev, d->hwid)) continue;
        n++;
        if (remove) {
            if (SetupDiCallClassInstaller(DIF_REMOVE, set, &dev)) printf("artyinst: removed the %s\n", d->name);
            else printf("artyinst: remove failed, error %lu\n", GetLastError());
        }
    }
    SetupDiDestroyDeviceInfoList(set);
    return n;
}

static int create_device(const struct dev *d)
{
    HDEVINFO set;
    SP_DEVINFO_DATA dev;
    char ids[64];
    memset(ids, 0, sizeof(ids));                    // a REG_MULTI_SZ: the ID, then two zeros
    lstrcpynA(ids, d->hwid, sizeof(ids) - 2);
    set = SetupDiCreateDeviceInfoList(d->guid, NULL);
    if (set == INVALID_HANDLE_VALUE) { printf("artyinst: CreateDeviceInfoList error %lu\n", GetLastError()); return 0; }
    dev.cbSize = sizeof(dev);
    if (!SetupDiCreateDeviceInfoA(set, d->cls, d->guid, NULL, NULL, DICD_GENERATE_ID, &dev) ||
        !SetupDiSetDeviceRegistryPropertyA(set, &dev, SPDRP_HARDWAREID, (const BYTE *)ids, strlen(ids) + 2) ||
        !SetupDiCallClassInstaller(DIF_REGISTERDEVICE, set, &dev)) {
        printf("artyinst: creating the device failed, error %lu\n", GetLastError());
        SetupDiDestroyDeviceInfoList(set);
        return 0;
    }
    printf("artyinst: created a root device %s\n", d->hwid);
    SetupDiDestroyDeviceInfoList(set);
    return 1;
}

static void restart(void)
{
    HANDLE tok;
    TOKEN_PRIVILEGES tp;
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        LookupPrivilegeValueA(NULL, "SeShutdownPrivilege", &tp.Privileges[0].Luid);
        tp.PrivilegeCount = 1;
        tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
        AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
        CloseHandle(tok);
    }
    printf("artyinst: restarting Windows\n");
    fflush(stdout);
    ExitWindowsEx(EWX_REBOOT | EWX_FORCE, 0);
}

// install (or update) one device; returns 0 failed, 1 done, 2 done and a restart is needed
static int install(const struct dev *d, const char *dir)
{
    char inf[MAX_PATH];
    BOOL reboot = FALSE;
    printf("artyinst: %s\n", d->name);
    if (strlen(dir) + strlen(d->inf) >= sizeof(inf)) return 0;
    strcpy(inf, dir);
    strcat(inf, d->inf);
    if (GetFileAttributesA(inf) == INVALID_FILE_ATTRIBUTES) { printf("artyinst: %s not found\n", inf); return 0; }
    if (for_each_ours(d, 0)) printf("artyinst: the device exists already: updating its driver\n");
    else if (!create_device(d)) return 0;
    if (!UpdateDriverForPlugAndPlayDevicesA(NULL, d->hwid, inf, INSTALLFLAG_FORCE, &reboot)) {
        printf("artyinst: installing %s failed, error 0x%08lX\n", inf, GetLastError());
        return 0;
    }
    printf("artyinst: installed from %s%s\n", inf, reboot ? "; restart needed" : "");
    return reboot ? 2 : 1;
}

int main(int argc, char **argv)
{
    char dir[MAX_PATH], *slash;
    int i, j, want_reboot = 0, uninstall = 0, any = 0, failed = 0, reboot = 0;
    int pick[NDEV];

    memset(pick, 0, sizeof(pick));
    for (i = 1; i < argc; i++) {
        int known = 0;
        if (!lstrcmpiA(argv[i], "/restart")) { restart(); return 0; }
        if (!lstrcmpiA(argv[i], "/reboot")) { want_reboot = 1; known = 1; }
        if (!lstrcmpiA(argv[i], "/u")) { uninstall = 1; known = 1; }
        for (j = 0; j < NDEV; j++)
            if (!lstrcmpiA(argv[i], devs[j].opt)) { pick[j] = 1; any = 1; known = 1; }
        if (!known) {
            printf("usage: ARTYINST [/display] [/net] [/sound] [/u] [/reboot] | /restart\n");
            return 1;
        }
    }
    if (!any)
        for (j = 0; j < NDEV; j++) pick[j] = 1;

    if (uninstall) {
        int n = 0;
        for (j = 0; j < NDEV; j++)
            if (pick[j]) n += for_each_ours(&devs[j], 1);
        printf("artyinst: %d device(s) removed; restart Windows to finish\n", n);
        return n ? 3 : 0;
    }

    GetModuleFileNameA(NULL, dir, sizeof(dir));
    slash = strrchr(dir, '\\');
    if (!slash) return 1;
    slash[1] = 0;

    for (j = 0; j < NDEV; j++) {
        int r;
        if (!pick[j]) continue;
        r = install(&devs[j], dir);
        if (!r) failed = 1;
        if (r == 2) reboot = 1;
    }
    if (failed) printf("artyinst: something failed (see above)\n");
    if (reboot && want_reboot) restart();
    return failed ? 1 : reboot ? 3 : 0;
}
