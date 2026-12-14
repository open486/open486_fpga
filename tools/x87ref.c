/* Golden x87 results from the host CPU, for testing our FPU.
 *
 *   x87ref < ops.txt > results.txt
 *
 * Each input line:  OP CW A B
 *   OP  add sub mul div sqrt  (ST0 = A, ST1 = B; result = A op B, or sqrt(A))
 *       rndint                (FRNDINT of A)
 *       fst32 fst64           (FSTP of A to a 32 / 64-bit real in memory, which starts out
 *                              as A5A5...: unchanged when an unmasked exception stops it)
 *   CW  control word (hex), A / B 80-bit extended values (20 hex digits: sign+exponent,
 *       then the 64-bit significand)
 * Each output line: R SW   - the 80-bit result (for fst32 / fst64 the memory contents,
 *                            right-aligned in 20 hex digits) and the status word (hex), after the
 * operation; with an unmasked exception the result is whatever the hardware left in ST0.
 * These operations are exactly rounded IEEE operations, the same on every x87.
 */
#include <stdio.h>
#include <stdint.h>
#include <string.h>

typedef struct { uint64_t m; uint16_t se; } __attribute__((packed)) ext80;

static int parse80(const char *s, ext80 *v)
{
    unsigned se; unsigned long long m;
    if (strlen(s) != 20 || sscanf(s, "%4x%16llx", &se, &m) != 2) return 0;
    v->se = se; v->m = m; return 1;
}

int main(void)
{
    char line[256], op[16], as[64], bs[64];
    unsigned cw;
    while (fgets(line, sizeof line, stdin)) {
        ext80 a, b, r; uint16_t sw, c = 0;
        if (sscanf(line, "%15s %x %63s %63s", op, &cw, as, bs) != 4 || !parse80(as, &a) || !parse80(bs, &b)) {
            fputs("?\n", stdout); continue;
        }
        c = (uint16_t)cw;
        memset(&r, 0, sizeof r);
        /* fninit; load the control word with every exception masked while loading the
           operands, then the real one; ST1 = B, ST0 = A */
        __asm__ volatile("fninit\n\t"
                         "fldt %1\n\t"
                         "fldt %0\n\t"
                         :: "m"(a), "m"(b));
        __asm__ volatile("fldcw %0" :: "m"(c));
        if (!strcmp(op, "add"))       __asm__ volatile("faddp %%st, %%st(1)" ::: "st");
        else if (!strcmp(op, "sub"))  __asm__ volatile("fsubp %%st, %%st(1)" ::: "st");  /* ST1 = ST0 - ST1 (AT&T: fsubp) */
        else if (!strcmp(op, "mul"))  __asm__ volatile("fmulp %%st, %%st(1)" ::: "st");
        else if (!strcmp(op, "div"))  __asm__ volatile("fdivp %%st, %%st(1)" ::: "st");  /* ST1 = ST0 / ST1 (AT&T: fdivp) */
        else if (!strcmp(op, "sqrt")) __asm__ volatile("fsqrt" ::: "st");
        else if (!strcmp(op, "rndint")) __asm__ volatile("frndint" ::: "st");
        else if (!strcmp(op, "fst32") || !strcmp(op, "fst64")) {
            uint64_t mem = 0xA5A5A5A5A5A5A5A5ull;
            if (op[3] == '3') { uint32_t m32 = 0xA5A5A5A5u; __asm__ volatile("fstps %0" : "+m"(m32)); mem = m32; }
            else              __asm__ volatile("fstpl %0" : "+m"(mem));
            __asm__ volatile("fnstsw %0" : "=m"(sw));
            __asm__ volatile("fninit");
            printf("%04X%016llX %04X\n", 0, (unsigned long long)mem, sw);
            continue;
        }
        else { fputs("?\n", stdout); continue; }
        /* read the status word before anything else can change it, then store ST0 with
           all exceptions masked (a plain copy: fstp of an 80-bit value never rounds) */
        __asm__ volatile("fnstsw %0" : "=m"(sw));
        {
            uint16_t all = 0x037F;
            __asm__ volatile("fnclex\n\tfldcw %1\n\tfstpt %0" : "=m"(r) : "m"(all));
        }
        __asm__ volatile("fninit");
        printf("%04X%016llX %04X\n", r.se, (unsigned long long)r.m, sw);
    }
    return 0;
}
