# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Build-time configuration of the system BIOS.

# Warm boot (1234h at 40:72h + a jump to the reset entry: Ctrl+Alt+Del, Windows' Restart)
# always requests a full hardware reset (8042 command FEh, then port 92h bit 0): on the board
# that is sys_reset_req, which reloads the ROM image and the CMOS and resets every device.
# (Decided by the user, 19 Nov 2026; POST runs in place only if no reset happens.)

        .set CFG_EBDA_SEG,  0x9FC0      # 1 KB EBDA at 639 KB
        .set CFG_MAX_MEM_MB, 128        # memory never reported above this (the board's DDR3 above
                                        # 128 MB is the ASVGA framebuffer, mapped at 0xE0000000)
