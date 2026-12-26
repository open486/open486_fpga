/* q2bench: the Quake II benchmark's three runs (docs/NULLGLIDE.md). Console program, no C runtime, 486 code, Windows 95 and later.
 * Started with only + set commands, the Quake II demo plays q2demo1.dm2 over and over and logs an "fps" line after each round.
 * We watch that log and end the game after two rounds. It has no usable way to be closed from outside: Alt-F4 destroys only its
 * window, and the game runs on and draws on the desktop. Older logs and results are renamed (.000, .001, ...). */
#include <windows.h>
#define LIMIT (20 * 60)                 /* seconds per run before we give up */
static const char LOG[] = "BASEQ2\\QCONSOLE.LOG", NG[] = "NULLGLID.TXT", RES[] = "RESULT.TXT";
static char buf[65536];
static HANDLE out;
static void put(HANDLE f, const char *s) { DWORD n; WriteFile(f, s, lstrlenA(s), &n, 0); }
static void say(const char *s) { put(out, s); }
static void zero(void *p, int n) { volatile char *c = p; while (n--) *c++ = 0; }
static int keep(const char *name) {     /* rename an older file out of the way; 0: it is still there */
    char to[64]; int i, n = lstrlenA(name) - 3;
    if (GetFileAttributesA(name) == 0xFFFFFFFF) return 1;
    for (i = 0; i < 1000; i++) {
        lstrcpyA(to, name);
        to[n] = '0' + i / 100; to[n + 1] = '0' + i / 10 % 10; to[n + 2] = '0' + i % 10;
        if (GetFileAttributesA(to) == 0xFFFFFFFF) return MoveFileA(name, to) != 0;
    }
    return 0;
}
static HANDLE rd(const char *name) {
    return CreateFileA(name, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, 0, OPEN_EXISTING, 0, 0);
}
static int load(const char *name) {     /* the file's first 64 KB into buf */
    DWORD n = 0; HANDLE f = rd(name);
    buf[0] = 0;
    if (f == INVALID_HANDLE_VALUE) return 0;
    if (!ReadFile(f, buf, sizeof buf - 1, &n, 0)) n = 0;
    CloseHandle(f); buf[n] = 0;
    return n;
}
/* counts the complete lines that contain " fps"; copies them to res if it is given */
static int fpslines(HANDLE res, const char *name) {
    int c = 0; char *p, *e, *q;
    load(name);
    for (p = buf; *p; p = e + 1) {
        for (e = p; *e && *e != '\n'; e++) ;
        if (!*e) break;
        *e = 0;
        for (q = p; *q; q++) if (q[0] == ' ' && q[1] == 'f' && q[2] == 'p' && q[3] == 's') break;
        if (!*q) continue;
        c++;
        if (!res) continue;
        if (e > p && e[-1] == '\r') e[-1] = 0;
        put(res, "  "); put(res, p); put(res, "\r\n");
    }
    return c;
}
static void run(HANDLE res, const char *title, const char *mode, const char *args) {
    char cmd[400]; STARTUPINFOA si; PROCESS_INFORMATION pi; HANDLE f;
    DWORD t0, t2 = 0, size, last = 0; int i, grew = 0, rounds = 0, ended = 0;
    say(title); say("\r\n"); put(res, title); put(res, "\r\n");
    if (!keep(LOG) || !keep(NG)) { say("  an old log is in use: is Quake II still running?\r\n"); put(res, "  skipped: an old log is in use\r\n\r\n"); return; }
    SetEnvironmentVariableA("NULLGLIDE", mode);
    lstrcpyA(cmd, "quake2.exe "); lstrcatA(cmd, args);
    lstrcatA(cmd, " +set vid_fullscreen 0 +set s_initsound 0 +set timedemo 1 +set logfile 2");
    zero(&si, sizeof si); si.cb = sizeof si;
    if (!CreateProcessA("quake2.exe", cmd, 0, 0, FALSE, 0, 0, 0, &si, &pi)) {
        say("  quake2.exe did not start\r\n"); put(res, "  quake2.exe did not start\r\n\r\n"); return;
    }
    t0 = GetTickCount();
    while (GetTickCount() - t0 < LIMIT * 1000u) {
        if (WaitForSingleObject(pi.hProcess, 2000) == WAIT_OBJECT_0) { ended = 1; break; }
        i = fpslines(0, LOG);
        if (i > rounds) { rounds = i; say("  round finished\r\n"); if (rounds >= 2 && !t2) t2 = GetTickCount(); }
        /* our DLL writes a round's figures when the next round starts: give the second one up to 90 s to do so */
        f = rd(NG);
        if (f != INVALID_HANDLE_VALUE) { size = GetFileSize(f, 0); CloseHandle(f); if (size > last) { last = size; grew++; } }
        if (rounds >= 2 && (!mode || grew >= 2 || GetTickCount() - t2 > 90000)) break;
    }
    if (ended) { say("  Quake II ended by itself\r\n"); put(res, "  Quake II ended by itself\r\n"); }
    else { TerminateProcess(pi.hProcess, 0); WaitForSingleObject(pi.hProcess, 10000); }     /* only the one we started */
    CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
    Sleep(1000);
    if (!fpslines(res, LOG)) {          /* no result: the end of the log may say why */
        say("  no result\r\n"); put(res, "  no result; the log ends with:\r\n");
        i = load(LOG); put(res, i > 1500 ? buf + i - 1500 : buf); put(res, "\r\n");
    }
    if (mode && load(NG)) put(res, buf);
    put(res, "\r\n");
}
void __stdcall start(void) {
    HANDLE res; STARTUPINFOA si; PROCESS_INFORMATION pi; char cmd[] = "notepad RESULT.TXT";
    out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (GetFileAttributesA("quake2.exe") == 0xFFFFFFFF || GetFileAttributesA("glide2x.dll") == 0xFFFFFFFF) {
        say("Copy this to C:\\Q2NULL and run it there.\r\n"); Sleep(8000); ExitProcess(1);
    }
    res = keep(RES) ? CreateFileA(RES, GENERIC_WRITE, FILE_SHARE_READ, 0, CREATE_NEW, 0, 0) : INVALID_HANDLE_VALUE;
    if (res == INVALID_HANDLE_VALUE) { say("Cannot write RESULT.TXT\r\n"); Sleep(8000); ExitProcess(1); }
    say("Three runs. Each ends by itself after the demo has played twice.\r\n"
        "Do not touch the keyboard or the mouse until Notepad opens.\r\n\r\n");
    run(res, "1 of 3: software picture, 320x240 window", 0, "+set vid_ref soft +set sw_mode 0");
    run(res, "2 of 3: Voodoo without a card, realistic (no picture)", "1", "+set vid_ref gl +set gl_driver 3dfxgl");
    run(res, "3 of 3: Voodoo without a card, counting only (no picture)", "0", "+set vid_ref gl +set gl_driver 3dfxgl");
    CloseHandle(res);
    zero(&si, sizeof si); si.cb = sizeof si;
    CreateProcessA(0, cmd, 0, 0, FALSE, 0, 0, 0, &si, &pi);
    ExitProcess(0);
}
