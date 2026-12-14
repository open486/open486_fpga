// cpu_muldiv vectors from this x86 host (gcc -m32): "op sz a ahi b -> lo hi cf_of de"
// op 0 MUL, 1 IMUL (one-operand forms), 2 DIV, 3 IDIV; #DE cases are predicted, not run.
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
static uint32_t rnd(void){ return ((uint32_t)rand() << 17) ^ ((uint32_t)rand() << 3) ^ (uint32_t)rand(); }
static uint32_t pick(void){ switch(rand() % 7){ case 0: return 0; case 1: return 0xFFFFFFFF; case 2: return 0x80000000u >> (rand() % 32);
    case 3: return 0x7FFFFFFF; case 4: return rand() % 256; case 5: return rand() % 7; default: return rnd(); } }
int main(void){
    srand(11);
    for(int it = 0; it < 6000; it++){
        int op = rand() % 4, sz = rand() % 3;
        uint32_t a = pick(), ahi = pick(), b = pick(), lo = 0, hi = 0, f = 0; int de = 0;
        if(op >= 2 && rand() % 3 == 0){                       // make some quotients fit
            if(sz == 0) a &= 0x7F; else if(sz == 1) ahi = (rand() & 1) ? 0 : 0xFFFF; else ahi = (rand() & 1) ? 0 : 0xFFFFFFFF;
        }
        if(op == 0 || op == 1){
            if(sz == 0){ uint32_t ax = a & 0xFF;
                if(op == 0) asm volatile("mulb %b2; pushf; pop %1" : "+a"(ax), "=r"(f) : "q"(b) : "cc", "edx");
                else        asm volatile("imulb %b2; pushf; pop %1" : "+a"(ax), "=r"(f) : "q"(b) : "cc", "edx");
                lo = ax & 0xFF; hi = (ax >> 8) & 0xFF; }
            else if(sz == 1){ uint32_t ax = a & 0xFFFF, dx = 0;
                if(op == 0) asm volatile("mulw %w3; pushf; pop %2" : "+a"(ax), "=d"(dx), "=r"(f) : "r"(b) : "cc");
                else        asm volatile("imulw %w3; pushf; pop %2" : "+a"(ax), "=d"(dx), "=r"(f) : "r"(b) : "cc");
                lo = ax & 0xFFFF; hi = dx & 0xFFFF; }
            else { uint32_t ax = a, dx = 0;
                if(op == 0) asm volatile("mull %3; pushf; pop %2" : "+a"(ax), "=d"(dx), "=r"(f) : "r"(b) : "cc");
                else        asm volatile("imull %3; pushf; pop %2" : "+a"(ax), "=d"(dx), "=r"(f) : "r"(b) : "cc");
                lo = ax; hi = dx; }
        } else {
            // predict #DE with 64-bit arithmetic
            uint64_t n; int64_t sn; uint32_t m = sz == 0 ? 0xFF : sz == 1 ? 0xFFFF : 0xFFFFFFFF; uint32_t d = b & m;
            if(sz == 0){ n = a & 0xFFFF; sn = (int16_t)(a & 0xFFFF); }
            else if(sz == 1){ n = ((ahi & 0xFFFF) << 16) | (a & 0xFFFF); sn = (int32_t)n; }
            else { n = ((uint64_t)ahi << 32) | a; sn = (int64_t)n; }
            if(d == 0) de = 1;
            else if(op == 2){ if(n / d > m) de = 1; }
            else { int64_t sd = sz == 0 ? (int8_t)d : sz == 1 ? (int16_t)d : (int32_t)d;
                   if(sd == -1 && sn == (sz == 2 ? INT64_MIN : 0)) {}   /* handled below */
                   int64_t q; if(sz == 2 && sn == INT64_MIN && sd == -1) de = 1; else { q = sn / sd;
                   int64_t lim = sz == 0 ? 127 : sz == 1 ? 32767 : 2147483647LL; if(q > lim || q < -lim - 1) de = 1; } }
            if(!de){
                if(sz == 0){ uint32_t ax = a & 0xFFFF;
                    if(op == 2) asm volatile("divb %b1" : "+a"(ax) : "q"(b) : "cc", "edx"); else asm volatile("idivb %b1" : "+a"(ax) : "q"(b) : "cc", "edx");
                    lo = ax & 0xFF; hi = (ax >> 8) & 0xFF; }
                else if(sz == 1){ uint32_t ax = a & 0xFFFF, dx = ahi & 0xFFFF;
                    if(op == 2) asm volatile("divw %w2" : "+a"(ax), "+d"(dx) : "r"(b) : "cc"); else asm volatile("idivw %w2" : "+a"(ax), "+d"(dx) : "r"(b) : "cc");
                    lo = ax & 0xFFFF; hi = dx & 0xFFFF; }
                else { uint32_t ax = a, dx = ahi;
                    if(op == 2) asm volatile("divl %2" : "+a"(ax), "+d"(dx) : "r"(b) : "cc"); else asm volatile("idivl %2" : "+a"(ax), "+d"(dx) : "r"(b) : "cc");
                    lo = ax; hi = dx; }
            }
        }
        printf("%d %d %08x %08x %08x %08x %08x %d %d\n", op, sz, a, ahi, b, lo, hi, (f & 1) ? 1 : 0, de);
    }
    return 0;
}
