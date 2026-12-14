/* Run x87 instruction sequences on the host CPU and record what each one does - the
 * golden results for sim/fpu/tb_fpu.v (tools/fpu_programs.py writes the programs).
 *
 *   x87prog < programs.txt > results.txt
 *
 * Input:   P                          start a program (FNINIT)
 *          I EE MM HEX...             instruction: ESC (0-7), ModR/M (hex), and the 108-byte
 *                                     memory operand area at [rbx] (hex, missing bytes 0)
 *          E                          end of program
 * Memory forms are executed with ModR/M rm = 011 ([rbx]) whatever the line says.
 * Output per instruction:  R SW AX HEX(108 bytes of the operand area afterwards)
 *   then, if the status word has ES set, FNCLEX is executed (so no instruction ever
 *   starts with an exception pending; the testbench does the same).
 * Output per program end:  S HEX(108 bytes: FNSAVE image, 32-bit protected-mode layout)
 */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>

static uint8_t *code;

static void run(uint8_t *mem)
{
    __asm__ volatile("mov %0, %%rbx\n\t"
                     "call *%1\n\t"
                     :: "r"(mem), "r"(code) : "rbx", "rax", "memory", "cc");
}

static int hexbytes(const char *s, uint8_t *out, int max)
{
    int n = 0;
    while (*s && n < max) {
        unsigned v;
        while (*s == ' ') s++;
        if (!s[0] || !s[1] || sscanf(s, "%2x", &v) != 1) break;
        out[n++] = v; s += 2;
    }
    return n;
}

int main(void)
{
    char line[1024];
    uint8_t mem[512];
    code = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (code == MAP_FAILED) { perror("mmap"); return 1; }
    while (fgets(line, sizeof line, stdin)) {
        if (line[0] == 'P') {
            __asm__ volatile("fninit");
        } else if (line[0] == 'E') {
            uint8_t img[108];
            __asm__ volatile("fnsave %0" : "=m"(img));
            __asm__ volatile("fninit");
            printf("S ");
            for (int i = 0; i < 108; i++) printf("%02X", img[i]);
            printf("\n");
        } else if (line[0] == 'I') {
            unsigned esc, modrm; int off;
            if (sscanf(line, "I %x %x %n", &esc, &modrm, &off) < 2) { puts("?"); continue; }
            memset(mem, 0, sizeof mem);
            hexbytes(line + off, mem, 108);
            if ((modrm & 0xC0) != 0xC0) modrm = (modrm & 0xF8) | 3;   /* [rbx] */
            int k = 0;
            code[k++] = 0xD8 + esc;
            code[k++] = modrm;
            /* mov [rbx+0x100], ax  (FNSTSW AX result) */
            code[k++] = 0x66; code[k++] = 0x89; code[k++] = 0x83;
            code[k++] = 0x00; code[k++] = 0x01; code[k++] = 0x00; code[k++] = 0x00;
            code[k++] = 0xC3;
            run(mem);
            uint16_t sw, ax;
            __asm__ volatile("fnstsw %0" : "=m"(sw));
            memcpy(&ax, mem + 0x100, 2);
            printf("R %04X %04X ", sw, ax);
            for (int i = 0; i < 108; i++) printf("%02X", mem[i]);
            printf("\n");
            if (sw & 0x80) __asm__ volatile("fnclex");
        }
    }
    return 0;
}
