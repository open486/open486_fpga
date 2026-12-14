// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// BSOD.EXE: test machines only (spec 4.3 T2.4). Stops Windows with a blue screen on purpose, to see that the
// display driver gives the screen back to the VGA (HwResetHw) and the text is readable. QEMU's sendkey cannot hold
// Right Ctrl over two Scroll Lock presses, so CrashOnCtrlScroll is not usable there.
// How: NtRaiseHardError with OptionShutdownSystem (needs SeShutdownPrivilege, which an Administrator can enable).
#include <windows.h>
#include <stdio.h>

typedef LONG (WINAPI *RAISE)(LONG, ULONG, ULONG, PULONG_PTR, ULONG, PULONG);

int main(int argc, char **argv)
{
    HANDLE tok;
    TOKEN_PRIVILEGES tp;
    ULONG resp = 0;
    RAISE raise_err;
    if (argc < 2 || strcmp(argv[1], "/now")) {
        printf("BSOD /now  - stops Windows with a blue screen (test machines only)\n");
        return 1;
    }
    raise_err = (RAISE)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtRaiseHardError");
    if (!raise_err) { printf("no NtRaiseHardError\n"); return 1; }
    if (OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) {
        tp.PrivilegeCount = 1;
        LookupPrivilegeValueA(NULL, "SeShutdownPrivilege", &tp.Privileges[0].Luid);
        tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
        AdjustTokenPrivileges(tok, FALSE, &tp, 0, NULL, NULL);
    }
    raise_err((LONG)0xC0000420, 0, 0, NULL, 6 /* OptionShutdownSystem */, &resp);
    printf("still running (response %lu)\n", resp);
    return 1;
}
