# pc_soc end-to-end simulation (DDR3 via a MIG app-interface model, UART console, VGA,
# motherboard devices).
#   make                          ROM=cpu_smoke with Icarus
#   make verilator ROM=vga_test   Verilator (use this for VGA; much faster)
#   make flash ROM=ddr_test       Verilator, the boot loader reading the ROM from the SPI flash model
#   make frame ROM=vga_test       Verilator + capture one video frame -> build/frame.png
#   make bios                     our system BIOS + VGA BIOS (bios/sys, bios/vga): prints POST codes and the BIOS debug
#                                 port, captures the screen at CAPTURE_AT cycles -> build/frame.png
#   make bios DISK=test           ... with the SD card holding the boot-sector disk test
#                                 (sim/disk_test/boot.S); exits PASS/FAIL by itself
# ROM is one of: cpu_smoke, vga_test, svga_test, ddr_test, triple_test (+expect_reset), fpu_cpu, bios
# DISK: none (no hard disk), test, freedos, win95 or osr25 (geometry only; for the board image)
# ASFLAGS passes assembler options, e.g. ASFLAGS=--defsym=BLOCK_SIZE=0x07F00000

ROOT := ../..
include $(ROOT)/sim/common/pc_soc.mk
B    := build
ROM  ?= cpu_smoke

ROM_SRC_cpu_smoke := $(ROOT)/sim/cpu_smoke/test.S
ROM_SRC_vga_test  := $(ROOT)/sim/vga_test/vga_test.S
ROM_SRC_svga_test := $(ROOT)/sim/svga_test/svga_test.S
ROM_SRC_ddr_test  := $(ROOT)/sim/ddr_test/ddr_test.S
ROM_SRC_triple_test := $(ROOT)/sim/triple_test/triple.S
ROM_SRC_pit_test  := $(ROOT)/sim/pit_test/pit.S
ROM_SRC_sti_test  := $(ROOT)/sim/sti_test/sti.S
ROM_SRC_cslgp_test := $(ROOT)/sim/cslgp/cslgp.S
ROM_SRC_iospec_test := $(ROOT)/sim/io_spec_test/iospec.S
ROM_SRC_fpu_cpu   := $(ROOT)/sim/fpu_cpu/fpu_cpu.S
ROM_SRC_warm_test := $(ROOT)/sim/warm_test/warm.S
ROM_SRC_bios      := bios
ROM_SRC ?= $(ROM_SRC_$(ROM))
ifeq ($(ROM_SRC),)
$(error unknown ROM '$(ROM)')
endif
BIOS_BIN    := $(ROOT)/build/rom/sys/sysbios.bin     # make -C bios/sys
VGABIOS_BIN := $(ROOT)/build/rom/vga/vgabios.bin     # make -C bios/vga

DISK ?= none
# Disk geometry for the CMOS / IDENTIFY data (boot_config). The test disk is tiny.
# freedos: the FreeDOS 1.3 Lite USB image (FD13LITE.img) written raw to the card.
HD_test    := 4,16,63
HD_freedos := 65,16,63
# win95: build/win95/win95.img (MS-DOS 6.22 + Windows 95 OSR2, FAT16, installed in QEMU isapc)
HD_win95   := 1015,16,63
# osr25: build/win95/osr25/osr25.img (Windows 95 OSR 2.5, 4 GB FAT32, LBA translation)
HD_osr25   := 8322,16,63
HD_ARGS := $(if $(HD_$(DISK)),--hd $(HD_$(DISK)))
SD_ARGS := $(if $(filter test,$(DISK)),+sd_image=$(B)/disk.hex)
# DISK=freedos in simulation: SD_BIN=<path to FD13LITE.img> loads the raw image into the card
SD_ARGS += $(if $(SD_BIN),+sd_bin=$(SD_BIN))
TRACE ?= 0

CAPTURE_AT ?= 60000000
MAX_CYCLES ?= 80000000

# DEFINES="L2_CACHE ..." (as in the board build): Verilog defines; a change rebuilds the models
DEFINES ?=
$(shell mkdir -p build; echo '$(DEFINES)' | cmp -s - build/defines.stamp || echo '$(DEFINES)' > build/defines.stamp)
SRCS := tb_pc_soc.v $(ROOT)/sim/common/mig_app_model.v $(ROOT)/sim/common/sd_card_model.v \
        $(ROOT)/sim/common/spi_flash_model.v \
        $(PC_SOC_SRCS)
# (memlat) DEFINES with LITE_SIM: LiteDRAM's controller in place of mig_app_model (sim/memlat); MEMLAT: the probes
ifneq ($(filter LITE_SIM,$(DEFINES)),)
SRCS := $(filter-out $(ROOT)/sim/common/mig_app_model.v,$(SRCS)) $(ROOT)/sim/memlat/litedram_sim_model.v \
        $(ROOT)/sim/memlat/xil_stubs.v $(ROOT)/hw/rtl/port/ddr3_lite_app.v $(ROOT)/hw/rtl/port/ddr3_lite_init.v \
        $(ROOT)/third_party/litedram/litedram_core.v
endif
DEPS := $(SRCS) build/defines.stamp $(PC_SOC_DEPS) $(wildcard $(ROOT)/sim/memlat/*.vh)
INCS := $(PC_SOC_INCS) -I$(ROOT)/sim/memlat

.PHONY: all run verilator flash frame bios image clean
all: run

$(B):
	mkdir -p $(B)

# build/rom.hex: 96 KB = 64 KB for 0xF0000 + 32 KB for 0xC0000 (see boot_loader.v).
#   ROM=bios: our system BIOS + VGA BIOS. Test ROMs: the 64 KB ROM, then 32 KB of zeros.
# build/cfg.hex: boot_config table (PIT/RTC timing, CMOS).
# Rebuilt every time so switching ROM= takes effect.
image: | $(B)
	@if [ "$(ROM_SRC)" = bios ]; then \
	  echo "ROM: system BIOS + VGA BIOS"; \
	  cat $(BIOS_BIN) $(VGABIOS_BIN) > $(B)/rom.bin; \
	else \
	  echo "ROM: $(ROM_SRC)"; \
	  as --32 $(ASFLAGS) -o $(B)/rom.o $(ROM_SRC) && \
	  ld -m elf_i386 -Ttext=0 --oformat binary -o $(B)/rom.bin $(B)/rom.o && \
	  test $$(stat -c %s $(B)/rom.bin) -eq 65536 || { echo "ROM is not 64 KB"; exit 1; }; \
	fi
	python3 $(ROOT)/tools/bin2hex32.py $(B)/rom.bin $(B)/rom.hex --total 0x18000
	python3 $(ROOT)/tools/mkbootcfg.py $(B)/cfg.hex $(HD_ARGS)
	@if [ "$(DISK)" = test ]; then \
	  as --32 -o $(B)/boot.o $(ROOT)/sim/disk_test/boot.S && \
	  ld -m elf_i386 -Ttext=0x7C00 --oformat binary -o $(B)/boot.bin $(B)/boot.o && \
	  python3 $(ROOT)/sim/disk_test/mkdisk.py $(B)/boot.bin $(B)/disk.hex; \
	fi

$(B)/tb.vvp: $(DEPS) | $(B)
	iverilog -g2005 -o $@ $(INCS) -Ptb_pc_soc.MIG_LINE_BITS=18 -s tb_pc_soc $(SRCS)

run: $(B)/tb.vvp image
	vvp -n $(B)/tb.vvp

VL_J ?= 4
# VL_EXTRA: more Verilator options (e.g. the differential runs' "-O3 --x-assign fast --x-initial fast --threads 2")
VL_EXTRA ?=
VL_FLAGS := --binary -j $(VL_J) -Wno-fatal -Wno-lint -Wno-style --timing $(INCS) --top-module tb_pc_soc $(addprefix +define+,$(DEFINES)) $(VL_EXTRA)
# the differential record / replay's DPI (tb DIFF_REC / DIFF_REP; unused otherwise)
VL_CPP := diff_dpi.cpp

$(B)/obj_dir/Vtb_pc_soc: $(DEPS) $(VL_CPP) | $(B)
	verilator $(VL_FLAGS) -Mdir $(B)/obj_dir $(SRCS) $(abspath $(VL_CPP)) > $(B)/verilator.log 2>&1 \
	  || (tail -30 $(B)/verilator.log && false)

$(B)/obj_cap/Vtb_pc_soc: $(DEPS) | $(B)
	verilator $(VL_FLAGS) -GCAPTURE=1 -Mdir $(B)/obj_cap $(SRCS) > $(B)/verilator_cap.log 2>&1 \
	  || (tail -30 $(B)/verilator_cap.log && false)

verilator: $(B)/obj_dir/Vtb_pc_soc image
	$(B)/obj_dir/Vtb_pc_soc $(EXTRA_ARGS)

# The same, with the boot loader reading the ROM from the SPI flash model (as on the board)
$(B)/obj_flash/Vtb_pc_soc: $(DEPS) | $(B)
	verilator $(VL_FLAGS) -GBOOT_FLASH=1 -Mdir $(B)/obj_flash $(SRCS) > $(B)/verilator_flash.log 2>&1 \
	  || (tail -30 $(B)/verilator_flash.log && false)

flash: $(B)/obj_flash/Vtb_pc_soc image
	$(B)/obj_flash/Vtb_pc_soc

frame: $(B)/obj_cap/Vtb_pc_soc image
	$(B)/obj_cap/Vtb_pc_soc +max_cycles=40000000
	python3 $(ROOT)/tools/ppm2png.py $(B)/frame.ppm $(B)/frame.png

bios: ROM_SRC := bios
bios: $(B)/obj_cap/Vtb_pc_soc image
	$(B)/obj_cap/Vtb_pc_soc +capture_at=$(CAPTURE_AT) +max_cycles=$(MAX_CYCLES) $(SD_ARGS) +trace=$(TRACE) $(EXTRA_ARGS)
	python3 $(ROOT)/tools/ppm2png.py $(B)/frame.ppm $(B)/frame.png

clean:
	rm -rf build
