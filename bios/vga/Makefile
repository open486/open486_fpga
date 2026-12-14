# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Our VGA BIOS (docs/VGA_BIOS_IMPL.md) and its test programs.
#   make            -> build/rom/vga/vgabios.bin     (32 KB option ROM for 0xC0000)
#   make test       -> build/rom/vga/vgadump_rom.bin (64 KB simulation system ROM, sim/vgabios)
#                      build/rom/vga/vgadump_disk.img (boot disk for QEMU, tools/vgabios_qemu.py)
#   make vbetest    -> build/rom/vga/vbedump_rom.bin / vbedump_disk.img (the VBE test, the same way)
#   make LOG=1      -> debug build: every INT 10h call logged (docs/VGA_BIOS_IMPL.md 2.9)
ROOT  := ../..
B     := $(ROOT)/build/rom/vga
LOG   ?= 0
VERSION ?= 0.2
FONTS := $(B)/font8x8.bin $(B)/font8x14.bin $(B)/font8x16.bin
SRCS  := $(wildcard *.S inc/*.inc tables/*.S)

all: $(B)/vgabios.bin
test: $(B)/vgadump_rom.bin $(B)/vgadump_disk.img
vbetest: $(B)/vbedump_rom.bin $(B)/vbedump_disk.img

$(B)/font%.bin: fonts/vga%.txt $(ROOT)/tools/mkfont.py
	mkdir -p $(B)
	python3 $(ROOT)/tools/mkfont.py build $< -o $@

$(B)/version.inc: Makefile
	mkdir -p $(B)
	printf '.macro VERSION_STR\n.ascii "$(VERSION)"\n.endm\n' > $@

$(B)/vgabios.bin: $(SRCS) vgabios.ld $(FONTS) $(B)/version.inc $(ROOT)/tools/mkrom.py
	as --32 -I . -I inc -I $(B) --defsym LOG=$(LOG) -o $(B)/vgabios.o vgabios.S
	ld -m elf_i386 -T vgabios.ld -Map $(B)/vgabios.map -o $(B)/vgabios.elf $(B)/vgabios.o
	objcopy -O binary $(B)/vgabios.elf $(B)/vgabios.raw
	python3 $(ROOT)/tools/mkrom.py $(B)/vgabios.raw -o $@ --size 32768

# ---- test programs
$(B)/vgadump.bin: test/vgadump.S test/cases.inc $(FONTS)
	mkdir -p $(B)
	as --32 -I . -I $(B) -o $(B)/vgadump.o test/vgadump.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $@ $(B)/vgadump.o

$(B)/vgadump_rom.bin: test/rom_wrap.S $(B)/vgadump.bin
	as --32 -I $(B) -o $(B)/rom_wrap.o test/rom_wrap.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $@ $(B)/rom_wrap.o
	test $$(stat -c %s $@) -eq 65536

$(B)/vgadump_disk.img: test/boot.S $(B)/vgadump.bin
	as --32 --defsym NSECT=$$(( ($$(stat -c %s $(B)/vgadump.bin) + 511) / 512 )) -o $(B)/boot.o test/boot.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $(B)/boot.bin $(B)/boot.o
	cat $(B)/boot.bin $(B)/vgadump.bin > $@
	truncate -s 1M $@

$(B)/vbedump.bin: test/vbedump.S
	mkdir -p $(B)
	as --32 -I . -o $(B)/vbedump.o test/vbedump.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $@ $(B)/vbedump.o

$(B)/vbedump_rom.bin: test/rom_wrap.S $(B)/vbedump.bin
	as --32 -I $(B) --defsym VBEDUMP=1 -o $(B)/rom_wrap_vbe.o test/rom_wrap.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $@ $(B)/rom_wrap_vbe.o
	test $$(stat -c %s $@) -eq 65536

$(B)/vbedump_disk.img: test/boot.S $(B)/vbedump.bin
	as --32 --defsym NSECT=$$(( ($$(stat -c %s $(B)/vbedump.bin) + 511) / 512 )) -o $(B)/boot_vbe.o test/boot.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $(B)/boot_vbe.bin $(B)/boot_vbe.o
	cat $(B)/boot_vbe.bin $(B)/vbedump.bin > $@
	truncate -s 1M $@

clean:
	rm -rf $(B)

.PHONY: all test vbetest clean
