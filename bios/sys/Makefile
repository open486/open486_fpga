# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# Our system BIOS (docs/SYS_BIOS.md).
#   make            -> build/rom/sys/sysbios.bin   (64 KB for 0xF0000)
#   make image      -> build/rom/sys/bios96.bin    (+ build/rom/vga/vgabios.bin: the 96 KB flash image)
ROOT  := ../..
B     := $(ROOT)/build/rom/sys
VERSION ?= 0.2.3
LOG   ?= 0
SRCS  := $(wildcard *.S inc/*.inc)

all: $(B)/sysbios.bin

$(B)/font8x8.bin: ../vga/fonts/vga8x8.txt $(ROOT)/tools/mkfont.py
	mkdir -p $(B)
	python3 $(ROOT)/tools/mkfont.py build $< -o $@

$(B)/version.inc: Makefile
	mkdir -p $(B)
	printf '.macro VERSION_STR\n.ascii "$(VERSION)"\n.endm\n' > $@

$(B)/sysbios.bin: $(SRCS) sysbios.ld $(B)/font8x8.bin $(B)/version.inc $(ROOT)/tools/mkrom.py
	as --32 -I . -I inc -I $(B) --defsym LOG=$(LOG) -o $(B)/sysbios.o sysbios.S
	ld -m elf_i386 -T sysbios.ld -Map $(B)/sysbios.map -o $(B)/sysbios.elf $(B)/sysbios.o
	objcopy -O binary $(B)/sysbios.elf $(B)/sysbios.raw
	python3 $(ROOT)/tools/mkrom.py $(B)/sysbios.raw -o $@ --size 65536 --system

image: $(B)/sysbios.bin
	$(MAKE) -C ../vga
	cat $(B)/sysbios.bin $(ROOT)/build/rom/vga/vgabios.bin > $(B)/bios96.bin

clean:
	rm -rf $(B)

.PHONY: all image clean
