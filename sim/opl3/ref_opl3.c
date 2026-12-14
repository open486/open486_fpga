/* Reference for the opl3.v test: runs a register-write script through Nuked-OPL3
 * (https://github.com/nukeykt/Nuked-OPL3, not part of this repository; the Makefile
 * builds against a checkout given by NUKED=<dir>) and prints one "left right" line per
 * sample at the chip's rate (OPL3_Generate, no resampling).
 * Script lines: "w <reg hex 0-1ff> <value hex>" writes a register, "s <n>" generates n
 * samples, "#" starts a comment. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "opl3.h"

int main(int argc, char **argv)
{
    static opl3_chip chip;
    char line[256];
    FILE *f;
    if (argc < 2 || !(f = fopen(argv[1], "r"))) {
        fprintf(stderr, "usage: ref_opl3 script.txt > samples.txt\n");
        return 1;
    }
    long dump = getenv("DUMP") ? atol(getenv("DUMP")) : -1, cnt = 0;
    OPL3_Reset(&chip, 49716);
    while (fgets(line, sizeof line, f)) {
        unsigned r, v;
        long n;
        if (sscanf(line, "w %x %x", &r, &v) == 2) {
            OPL3_WriteReg(&chip, (uint16_t)r, (uint8_t)v);
        } else if (sscanf(line, "s %ld", &n) == 1) {
            while (n-- > 0) {
                int16_t b[2];
                OPL3_Generate(&chip, b);
                printf("%d %d\n", b[0], b[1]);
                if (cnt++ == dump) {
                    int k;
                    for (k = 0; k < 36; k++)    /* operator state, as in tb_opl3 +dump= */
                        fprintf(stderr, "op %2d phase %05x env %03x stage %d out %d\n", k,
                                (unsigned)(chip.slot[k].pg_phase & 0x7FFFF), chip.slot[k].eg_rout,
                                chip.slot[k].eg_gen, chip.slot[k].out);
                }
            }
        }
    }
    fclose(f);
    return 0;
}
