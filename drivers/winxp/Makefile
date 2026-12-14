# Arty 7 SVGA w HW Acceleration: the Windows 2000 / XP display driver (our own code; MinGW-w64 i686, no Microsoft
# tools). Spec: SPEC.md.
#   make bin        -> bin/ (board build) + bin/open486xp.iso, the install CD (display driver, NE2000 and SB16 INFs)
#   make            -> $(B)/ARTYSVGA.SYS (miniport), ARTYDISP.DLL (display driver), ARTYSVGA.INF,
#                      ARTYINST.EXE (installer), GDITEST.EXE (test program)
#   make DEFS="-DNOLOG"          board builds: no port E9h log
#   make DEFS="-DBUG_STRIDE=1" B=...   fault-injection builds for the fails-before checks (spec 4.4)
#   make DEFS="-DBLT_SOFT" B=...       the CPU model of the blitter (QEMU tests of the acceleration paths)
ROOT  := ../..
B     ?= $(ROOT)/build/drv/winxp
DEFS  ?=
CC    := i686-w64-mingw32-gcc
WARN  := -Wall -Wextra -Wno-cast-function-type -Wno-unused-parameter
# kernel mode: no CRT, no stack probes, no FPU / SSE (the CPU is a 486 + CX8 / TSC: no CMOV)
KCFLAGS := -O2 -march=i486 -ffreestanding -fno-builtin -fno-stack-protector -fno-asynchronous-unwind-tables \
           -mno-stack-arg-probe -mno-sse -Iinclude $(WARN) $(DEFS)
KLDFLAGS := -shared -nostdlib -nostartfiles -Wl,--subsystem,native -Wl,--image-base,0x10000 \
            -Wl,--section-alignment,0x1000 -Wl,--file-alignment,0x200 -Wl,--disable-dynamicbase \
            -Wl,--disable-nxcompat -Wl,--kill-at -Wl,--no-insert-timestamp
# user mode: msvcrt's printf (MinGW's own is built for i686 and uses CMOV), checked by tools/nocmov.py
UCFLAGS := -O2 -march=i486 -Iinclude $(WARN) $(DEFS) -D__USE_MINGW_ANSI_STDIO=0 -Wl,--no-insert-timestamp

DISP_SRC := display/enable.c display/accel.c
MINI_SRC := miniport/artysvga.c
HDRS     := include/arty.h include/ddrawint.h include/d3dnthal.h display/driver.h

all: $(B)/ARTYSVGA.SYS $(B)/ARTYDISP.DLL $(B)/ARTYSVGA.INF $(B)/ARTYINST.EXE $(B)/GDITEST.EXE $(B)/BSOD.EXE

$(B)/ARTYSVGA.SYS: $(MINI_SRC) $(HDRS) miniport/artysvga.def tools/pefix.py
	mkdir -p $(B)
	$(CC) $(KCFLAGS) $(KLDFLAGS) -Wl,--entry,_DriverEntry@8 -o $@ $(MINI_SRC) miniport/artysvga.def -lvideoprt -lgcc
	python3 -I tools/pefix.py $@ --driver
	python3 -I tools/pefix.py $@ --check
	python3 -I tools/nocmov.py $@

$(B)/ARTYDISP.DLL: $(DISP_SRC) $(HDRS) display/artydisp.def tools/pefix.py
	mkdir -p $(B)
	$(CC) $(KCFLAGS) $(KLDFLAGS) -Wl,--entry,_DrvEnableDriver@12 -o $@ $(DISP_SRC) display/artydisp.def -lwin32k -lgcc
	python3 -I tools/pefix.py $@
	python3 -I tools/pefix.py $@ --check
	python3 -I tools/nocmov.py $@

$(B)/ARTYSVGA.INF: artysvga.inf
	mkdir -p $(B)
	sed 's/$$/\r/' $< > $@

$(B)/ARTYINST.EXE: installer/artyinst.c include/arty.h tools/nocmov.py
	mkdir -p $(B)
	$(CC) $(UCFLAGS) -o $@ $< -lsetupapi -lnewdev -static
	python3 -I tools/nocmov.py $@

$(B)/GDITEST.EXE: test/gditest.c tools/nocmov.py
	mkdir -p $(B)
	$(CC) $(UCFLAGS) -o $@ $< -lgdi32 -luser32 -static
	python3 -I tools/nocmov.py $@

$(B)/BSOD.EXE: test/bsod.c tools/nocmov.py
	mkdir -p $(B)
	$(CC) $(UCFLAGS) -o $@ $< -static
	python3 -I tools/nocmov.py $@

# bin/: the released files (board build: no port E9h log) and the install CD open486xp.iso (mkiso.sh)
bin:
	$(MAKE) B=bin DEFS="-DNOLOG"
	rm -f bin/*.o
	./mkiso.sh bin/open486xp.iso bin

clean:
	rm -rf $(B)

.PHONY: all bin clean
