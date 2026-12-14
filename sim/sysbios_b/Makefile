# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# System BIOS harness (docs/SYS_BIOS.md): the whole pc_soc in Verilator with a system BIOS +
# a VGA BIOS as the ROM image and a disk image on the SD card model. Own build directory -
# sim/pc_soc/build belongs to other jobs.
#
#   make run DISK=test                  bios/sys/test/disktest.S: INT 13h test, PASS / FAIL by itself
#   make run DISK=freedos SD_BIN=<FD13LITE.img> CAPTURE_AT=<cycles>   boot FreeDOS, a frame at N
#   SYSBIOS=own|<file>  VGABIOS=own|<file>  (defaults: own, own)
# Results: build/out_<sysbios>_<disk>/ sim.log (POST codes, testbench), console.txt (port 8888h),
# frame.ppm. JOBS limits the Verilator build's parallelism (other jobs share the machine).

ROOT := ../..
include $(ROOT)/sim/common/pc_soc.mk
B    := build
SYSBIOS ?= own
VGABIOS ?= own
DISK ?= test
CAPTURE_AT ?= 0
JOBS ?= 4
MAX_CYCLES ?= 600000000

ifeq ($(SYSBIOS),own)
SYSBIOS_BIN := $(ROOT)/build/rom/sys/sysbios.bin
else
SYSBIOS_BIN := $(SYSBIOS)
endif
ifeq ($(VGABIOS),own)
VGABIOS_BIN := $(ROOT)/build/rom/vga/vgabios.bin
else
VGABIOS_BIN := $(VGABIOS)
endif
HD_test    := 4,16,63
HD_freedos := 65,16,63
HD_win95   := 1015,16,63
HD_osr25   := 8322,16,63
ifeq ($(DISK),test)
SD_IMG := $(B)/disktest.img
else
SD_IMG := $(SD_BIN)
endif
OUT := $(B)/out_$(notdir $(SYSBIOS))_$(DISK)

DEFINES ?=
$(shell mkdir -p $(B); echo '$(DEFINES)' | cmp -s - $(B)/defines.stamp || echo '$(DEFINES)' > $(B)/defines.stamp)
SRCS := tb_sysbios.v $(ROOT)/sim/common/mig_app_model.v $(ROOT)/sim/common/sd_card_model.v \
        $(ROOT)/sim/common/spi_flash_model.v \
        $(PC_SOC_SRCS)
DEPS := $(SRCS) $(B)/defines.stamp $(PC_SOC_DEPS)
INCS := $(PC_SOC_INCS)
VL_FLAGS := --binary -j $(JOBS) -Wno-fatal -Wno-lint -Wno-style --timing $(INCS) --top-module tb_sysbios \
            -GCAPTURE=1 -GMAX_CYCLES=$(MAX_CYCLES) $(addprefix +define+,$(DEFINES))

.PHONY: all model rom run clean
all: run

$(B)/obj/Vtb_sysbios: $(DEPS)
	verilator $(VL_FLAGS) -Mdir $(B)/obj $(SRCS) > $(B)/verilator.log 2>&1 \
	  || (tail -30 $(B)/verilator.log && false)
model: $(B)/obj/Vtb_sysbios

# the ROM image (system BIOS + VGA BIOS), the boot_config table with the disk geometry, the test disk
rom:
	$(MAKE) -s -C $(ROOT)/bios/sys
	$(MAKE) -s -C $(ROOT)/bios/vga
	@test $$(stat -c %s $(SYSBIOS_BIN)) -eq 65536 || { echo "$(SYSBIOS_BIN) is not 64 KB"; exit 1; }
	@test $$(stat -c %s $(VGABIOS_BIN)) -eq 32768 || { echo "$(VGABIOS_BIN) is not 32 KB"; exit 1; }
	cat $(SYSBIOS_BIN) $(VGABIOS_BIN) > $(B)/rom.bin
	python3 $(ROOT)/tools/bin2hex32.py $(B)/rom.bin $(B)/rom.hex --total 0x18000
	python3 $(ROOT)/tools/mkbootcfg.py $(B)/cfg.hex --hd $(HD_$(DISK))
	as --32 -o $(B)/disktest.o $(ROOT)/bios/sys/test/disktest.S
	ld -m elf_i386 -Ttext=0x7C00 --oformat binary -o $(B)/disktest.bin $(B)/disktest.o
	python3 $(ROOT)/bios/sys/test/mkdisk.py $(B)/disktest.bin $(B)/disktest.img

run: $(B)/obj/Vtb_sysbios rom
	mkdir -p $(OUT)
	$(B)/obj/Vtb_sysbios +sd_bin=$(SD_IMG) $(if $(filter-out 0,$(CAPTURE_AT)),+capture_at=$(CAPTURE_AT)) \
	    > $(OUT)/sim.log 2>&1; tail -3 $(OUT)/sim.log
	cp $(B)/console.txt $(OUT)/console.txt
	if [ -f $(B)/frame.ppm ]; then mv $(B)/frame.ppm $(OUT)/; fi

clean:
	rm -rf $(B)
