# Arty 7 SVGA w HW Acceleration: the display driver for Windows 95 (our own code; GNU as + tools/mkne.py).
#   make            -> build/drv/own/ARTYSVGA.DRV (display driver, 16-bit NE)
#                      build/drv/own/ARTYVDD.VXD  (mini-VDD, 32-bit LE VxD)
#                      build/drv/own/ARTYDD32.DLL (DirectDraw HAL, 32-bit; loaded by DDRAW)
#                      build/drv/own/VGATEST.COM  (test: mode 13h picture for ~10 s)
ROOT  := ../..
B     ?= $(ROOT)/build/drv/own
# ASDEFS: e.g. "--defsym NOLOG=1" (board: no port E9 log), "--defsym BLT_SOFT=1" (QEMU: the text path drawn by
# the CPU, to test it without the blitter); with B=<another folder>
ASDEFS ?=
SRC   := src/artysvga.S
NAME  := ARTYSVGA

all: $(B)/$(NAME).DRV $(B)/ARTYVDD.VXD $(B)/ARTYDD32.DLL $(B)/VGATEST.COM $(B)/PATCH48K.COM $(B)/MODESW.EXE $(B)/DDTEST.EXE

$(B)/$(NAME).DRV: $(SRC) src/dd16.inc src/ne.inc src/ne.ld $(ROOT)/tools/mkne.py
	mkdir -p $(B)
	as --32 -I src $(ASDEFS) -o $(B)/$(NAME).o $(SRC)
	ld -m elf_i386 -T src/ne.ld --no-check-sections -o $(B)/$(NAME).elf $(B)/$(NAME).o
	objcopy -O binary -j .text  $(B)/$(NAME).elf $(B)/$(NAME).code
	objcopy -O binary -j .data  $(B)/$(NAME).elf $(B)/$(NAME).data
	objcopy -O binary -j .fixup $(B)/$(NAME).elf $(B)/$(NAME).fix
	python3 $(ROOT)/tools/mkne.py --elf $(B)/$(NAME).elf --code $(B)/$(NAME).code \
	    --data $(B)/$(NAME).data --fixups $(B)/$(NAME).fix --out $@ \
	    --desc "DISPLAY : 100, 96, 96 : Arty 7 SVGA w HW Acceleration (DIB Engine minidriver)" \
	    --entry DriverInit --import KERNEL --import DIBENG --resources display --winver 0x400

$(B)/ARTYVDD.VXD: src/artyvdd.S src/vxd.inc src/vxd.ld $(ROOT)/tools/mkle.py
	mkdir -p $(B)
	as --32 -I src -o $(B)/ARTYVDD.o src/artyvdd.S
	ld -m elf_i386 -q -T src/vxd.ld -o $(B)/ARTYVDD.elf $(B)/ARTYVDD.o
	python3 $(ROOT)/tools/mkle.py --elf $(B)/ARTYVDD.elf --out $@ --module ARTYVDD \
	    --ddb ARTYVDD_DDB --desc "ARTYVDD Arty 7 SVGA w HW Acceleration mini-VDD (Version 4.0)"

# The DirectDraw HAL. DirectDraw's driver object is shared by every process, so the callbacks' addresses must be
# the same in all of them: the DLL is based in Windows 95's shared arena (2-3 GB), as DDRAW.DLL itself is.
DD32_CC := i686-w64-mingw32-gcc -Os -march=i486 -ffreestanding -fno-asynchronous-unwind-tables -fno-builtin \
           -nostdlib -Wall -Wextra -shared -Wl,--subsystem,windows:4.0 -Wl,--major-os-version,4 \
           -Wl,--minor-os-version,0 -Wl,--enable-stdcall-fixup -Wl,--image-base,0xB7A00000 -e _DllMain@12
# DirectDraw test programs (docs/DIRECTDRAW.md section 8): Win32, no C library
TEST_CC := i686-w64-mingw32-gcc -Os -march=i486 -ffreestanding -fno-asynchronous-unwind-tables -nostdlib -Wall \
           -Wl,--subsystem,windows:4.0 -Wl,--major-os-version,4 -Wl,--minor-os-version,0 -e _start
$(B)/MODESW.EXE: test/dd/modesw.c
	mkdir -p $(B)
	$(TEST_CC) -o $@ $< -lddraw -luser32 -lgdi32 -lkernel32
$(B)/DDTEST.EXE: test/dd/ddtest.c
	mkdir -p $(B)
	$(TEST_CC) -o $@ $< -lddraw -luser32 -lgdi32 -lkernel32

$(B)/ARTYDD32.DLL: dd32/artydd32.c dd32/dd32.h dd32/artydd32.def dd32/peshare.py
	mkdir -p $(B)
	$(DD32_CC) -o $@ dd32/artydd32.c dd32/artydd32.def -lkernel32
	python3 dd32/peshare.py $@

$(B)/VGATEST.COM: test/vgatest.S
	mkdir -p $(B)
	as --32 -o $(B)/vgatest.o test/vgatest.S
	ld -m elf_i386 -Ttext=0x100 --oformat binary -o $@ $(B)/vgatest.o

$(B)/PATCH48K.COM: sb16/patch48k.S
	mkdir -p $(B)
	as --32 -o $(B)/patch48k.o sb16/patch48k.S
	ld -m elf_i386 -N -Ttext=0x100 --oformat binary -o $@ $(B)/patch48k.o

# test: PATCH48K.COM under dosbox-x
test: $(B)/PATCH48K.COM
	sb16/test_patch48k.sh $(B)/PATCH48K.COM $(B)/p48test

# bin/: the released files (the build the board uses) and the CD bin/open486w95.iso (mkiso.sh)
bin: all
	cp $(B)/$(NAME).DRV $(B)/ARTYVDD.VXD $(B)/ARTYDD32.DLL $(B)/PATCH48K.COM $(B)/DDTEST.EXE bin/
	sed 's/\r$$//; s/$$/\r/' arty_svga.inf > bin/ARTYSVGA.INF
	./mkiso.sh bin/open486w95.iso bin

clean:
	rm -rf $(B)

.PHONY: all bin test clean
