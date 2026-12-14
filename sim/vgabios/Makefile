# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# VGA BIOS harness (docs/VGA_BIOS_IMPL.md 3.1): the whole pc_soc in Verilator with the
# vgadump test ROM (bios/vga/test) as the system ROM and a chosen VGA BIOS at 0xC0000.
# Own build directory - sim/pc_soc/build is used by other jobs.
#
#   make run VGABIOS=own         -> build/out_own/...   (build/rom/vga/vgabios.bin)
#   make run VGABIOS=<file>      -> build/out_<basename>/...
#   make cmp REF=<name>          -> tools/vgadump_cmp.py build/out_<name> build/out_own (allowlist): a reference
#                                   VGA BIOS run first with VGABIOS=<file> (e.g. SeaBIOS's vgabios-isavga.bin)
# JOBS limits the Verilator build's parallelism (other jobs share the machine).

ROOT := ../..
include $(ROOT)/sim/common/pc_soc.mk
B    := build
VGABIOS ?= own
# TEST: vgadump (the VGA BIOS cases) or vbedump (VBE; built by make -C bios/vga vbetest)
TEST ?= vgadump
REF ?= vgabios-isavga.bin
JOBS ?= 4
MAX_CYCLES ?= 600000000

ifeq ($(VGABIOS),own)
VGABIOS_BIN := $(ROOT)/build/rom/vga/vgabios.bin
else
VGABIOS_BIN := $(VGABIOS)
endif
OUT := $(B)/out_$(if $(filter vgadump,$(TEST)),,$(TEST)_)$(notdir $(VGABIOS))

DEFINES ?=
$(shell mkdir -p $(B); echo '$(DEFINES)' | cmp -s - $(B)/defines.stamp || echo '$(DEFINES)' > $(B)/defines.stamp)
SRCS := tb_vgabios.v $(ROOT)/sim/common/mig_app_model.v $(ROOT)/sim/common/sd_card_model.v \
        $(ROOT)/sim/common/spi_flash_model.v \
        $(PC_SOC_SRCS)
DEPS := $(SRCS) $(B)/defines.stamp $(PC_SOC_DEPS)
INCS := $(PC_SOC_INCS)
VL_FLAGS := --binary -j $(JOBS) -Wno-fatal -Wno-lint -Wno-style --timing $(INCS) --top-module tb_vgabios \
            -GCAPTURE=1 -GMAX_CYCLES=$(MAX_CYCLES) $(addprefix +define+,$(DEFINES))

.PHONY: all model rom run cmp clean
all: run

$(B)/obj/Vtb_vgabios: $(DEPS)
	verilator $(VL_FLAGS) -Mdir $(B)/obj $(SRCS) > $(B)/verilator.log 2>&1 \
	  || (tail -30 $(B)/verilator.log && false)
model: $(B)/obj/Vtb_vgabios

# the test ROM (+ the VGA BIOS under test) and the boot_config table
rom:
	$(MAKE) -s -C $(ROOT)/bios/vga test vbetest
	@test -f $(VGABIOS_BIN) || { echo "no VGA BIOS $(VGABIOS_BIN)"; exit 1; }
	@test $$(stat -c %s $(VGABIOS_BIN)) -eq 32768 || { echo "$(VGABIOS_BIN) is not 32 KB"; exit 1; }
	cat $(ROOT)/build/rom/vga/$(TEST)_rom.bin $(VGABIOS_BIN) > $(B)/rom.bin
	python3 $(ROOT)/tools/bin2hex32.py $(B)/rom.bin $(B)/rom.hex --total 0x18000
	python3 $(ROOT)/tools/mkbootcfg.py $(B)/cfg.hex

run: $(B)/obj/Vtb_vgabios rom
	rm -f $(B)/cap_*.ppm
	mkdir -p $(OUT)
	$(B)/obj/Vtb_vgabios > $(OUT)/sim.log 2>&1; tail -3 $(OUT)/sim.log
	cp $(B)/console.txt $(OUT)/dump.txt
	rm -f $(OUT)/cap_*.ppm; mv $(B)/cap_*.ppm $(OUT)/ 2>/dev/null || true

cmp:
	python3 $(ROOT)/tools/vgadump_cmp.py $(B)/out_$(REF) $(B)/out_own --frames \
	    --allow $(ROOT)/bios/vga/test/allowed_diffs.txt

clean:
	rm -rf $(B)
