# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# VBETEST.COM (docs/VBE_TESTING.md)
#   make            -> build/vbetest/VBETEST.COM (the board: output on port 8888h, the debug UART)
#   make qemu       -> runs the QEMU build (port E9h, SHOT / END lines) under dosshim with build/rom/vga/vgabios.bin
#                      (VGABIOS=... for another ROM); the log in build/vbetest/qemu/dump.txt

ROOT    := ../..
B       := $(ROOT)/build/vbetest
VGABIOS ?= $(ROOT)/build/rom/vga/vgabios.bin

all: $(B)/VBETEST.COM

$(B)/VBETEST.COM: vbetest.S
	mkdir -p $(B)
	as --32 -o $(B)/vbetest.o vbetest.S
	ld -m elf_i386 -Ttext=0x100 --oformat binary -o $@ $(B)/vbetest.o

$(B)/vbetest_q.com: vbetest.S
	mkdir -p $(B)
	as --32 --defsym QEMU=1 -o $(B)/vbetest_q.o vbetest.S
	ld -m elf_i386 -Ttext=0x100 --oformat binary -o $@ $(B)/vbetest_q.o

$(B)/disk.img: dosshim.S $(B)/vbetest_q.com $(ROOT)/bios/vga/test/boot.S
	as --32 -o $(B)/dosshim.o dosshim.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $(B)/dosshim.bin $(B)/dosshim.o
	test $$(stat -c %s $(B)/dosshim.bin) -eq 256
	cat $(B)/dosshim.bin $(B)/vbetest_q.com > $(B)/payload.bin
	as --32 --defsym NSECT=$$(( ($$(stat -c %s $(B)/payload.bin) + 511) / 512 )) -o $(B)/boot.o $(ROOT)/bios/vga/test/boot.S
	ld -m elf_i386 -Ttext=0 --oformat binary -o $(B)/boot.bin $(B)/boot.o
	cat $(B)/boot.bin $(B)/payload.bin > $@
	truncate -s 1M $@

qemu: $(B)/disk.img
	python3 $(ROOT)/tools/vgabios_qemu.py $(VGABIOS) $(B)/qemu --disk $(B)/disk.img --timeout 240

.PHONY: all qemu
