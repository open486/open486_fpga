/* Stands in for quake2.exe in "make benchtest": logs like Quake II, and in the GL runs writes NULLGLID.TXT as our DLL would.
 * STUB=die: exits at once without a result. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>
int main(int c, char **v) {
    int gl = 0, i; const char *m = getenv("NULLGLIDE"), *s = getenv("STUB"); FILE *f = fopen("baseq2/qconsole.log", "w");
    for (i = 1; i < c; i++) gl |= !strcmp(v[i], "3dfxgl");
    fprintf(f, "stub gl=%d mode=%s argc=%d\n", gl, m ? m : "-", c); fflush(f);
    if (s && !strcmp(s, "die")) return 3;
    for (i = 1; ; i++) {
        Sleep(3000);
        if (gl && i > 1) { FILE *n = fopen("NULLGLID.TXT", "a"); fprintf(n, "block %d mode %s\n", i - 1, m); fclose(n); }
        fprintf(f, "688 frames, %d.0 seconds: %d.5 fps\n", 60 + i, 10 + i); fflush(f);
    }
}
