/* Host reference for sim/fpu_cpu/fpu_cpu.S: performs the same x87 operations on the
 * host CPU and prints the expected result buffer as .byte lines.
 *   gcc -O1 -masm=intel -o build/fpu/fpu_cpu_expect sim/fpu_cpu/expect.c */
#include <stdio.h>
#include <string.h>
#include <stdint.h>

static unsigned char R[0x60];
static const double two = 2.0, one = 1.0;
static const int32_t seven = 7, bcdsrc = 987654321;
static const int16_t six = 6;
static const float f15 = 1.5f, f325 = 3.25f;
static const int64_t big = 0x0123456789ABCDEFLL;
static const uint16_t cw_zm = 0x037B;
static unsigned char save[108];

int main(void)
{
    memset(R, 0xCC, sizeof R);
    __asm__ volatile("fninit\n fld1\n fldpi\n faddp st(1), st\n fstp qword ptr [%0]" :: "r"(R + 0x00) : "memory");
    __asm__ volatile("fld qword ptr [%1]\n fsqrt\n fstp tbyte ptr [%0]" :: "r"(R + 0x0B), "r"(&two) : "memory");
    __asm__ volatile("fild dword ptr [%1]\n fimul word ptr [%2]\n fistp dword ptr [%0]" :: "r"(R + 0x18), "r"(&seven), "r"(&six) : "memory");
    __asm__ volatile("fld1\n fldz\n fcomp st(1)\n fnstsw ax\n mov [%0], ax\n fstp st(0)" :: "r"(R + 0x1C) : "ax", "memory");
    __asm__ volatile("fnstcw [%0]" :: "r"(R + 0x1E) : "memory");
    __asm__ volatile("fld qword ptr [%1]\n fsin\n fstp qword ptr [%0]" :: "r"(R + 0x20), "r"(&one) : "memory");
    __asm__ volatile("fld dword ptr [%1]\n fld dword ptr [%2]\n fmulp st(1), st\n fstp dword ptr [%0]" :: "r"(R + 0x28), "r"(&f15), "r"(&f325) : "memory");
    __asm__ volatile("fild qword ptr [%1]\n fistp qword ptr [%0]" :: "r"(R + 0x30), "r"(&big) : "memory");
    __asm__ volatile("fild dword ptr [%1]\n fbstp tbyte ptr [%0]" :: "r"(R + 0x38), "r"(&bcdsrc) : "memory");
    __asm__ volatile("fld1\n fldpi\n fnsave [%1]\n fld1\n fld1\n frstor [%1]\n fmulp st(1), st\n fstp qword ptr [%0]" :: "r"(R + 0x48), "r"(save) : "memory");
    /* #MF: the ROM's handler counts (1) and stores the status word it sees */
    __asm__ volatile("fldcw [%1]\n fld1\n fldz\n fdivp st(1), st\n fnstsw ax\n mov [%0], ax\n fnclex\n fninit" :: "r"(R + 0x52), "r"(&cw_zm) : "ax", "memory");
    R[0x50] = 1; R[0x51] = 0;
    /* #NM: two faults (FLD1 with TS, FWAIT with MP and TS), then FLD1 stored */
    R[0x54] = 2; R[0x55] = 0;
    __asm__ volatile("fld1\n fstp qword ptr [%0]" :: "r"(R + 0x58) : "memory");
    printf("expect:\n");
    for (int i = 0; i < (int)sizeof R; i += 16) {
        printf("        .byte   ");
        for (int j = 0; j < 16; j++) printf("0x%02X%s", R[i + j], j < 15 ? ", " : "\n");
    }
    return 0;
}
