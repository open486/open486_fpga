# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# System BIOS harness (docs/SYS_BIOS.md): the whole pc_soc in Verilator with a system BIOS +
# a VGA BIOS as the ROM image and a disk image on the SD card model. Own build directory -
# sim/pc_soc/build belongs to other jobs.
#
#   make run DISK=test                  bios/sys/test/disktest.S: INT 13h test, PASS / FAIL by itself
#   make run DISK=freedos SD_BIN=<FD13LITE.img> CAPTURE_AT=<cycles>   boot FreeDOS, a frame at N
#   SYSBIOS=own|<file>  VGABIOS=own|<file>  (defaults: own, own)
#   ... QUICK=1                       BIOS quick boot: the logo holds 0.5 s (25 M cycles) instead of 5 s (250 M)
#   make run DISK=test TEST=sizetest CARD=<card>   the hard disk's size from the card (bios/sys/test/mksizedisk.py:
#                                     the card image, the bitstream's geometry and the card model's options per card)
#   make sizetests QUICK=1            every card but `setup`; CARD=setup needs DEFINES=UART_KBD (typed keys)
#   make run DISK=test TEST=cdtest CARD=<card>   the CD-ROM drive (bios/sys/test/mkcddisk.py: the card with its
#                                     CDROMS partition, what the BIOS must give the drive, Setup's CD settings)
#   make cdtests QUICK=1              every CD-ROM card (with the POST line; a card's expected one: build/cd_post.txt)
#   make run DISK=test TEST=boottest CARD=<card>  booting from the CD (bios/sys/test/boottest.S; the cards: BOOT_CARDS
#                                     in mkcddisk.py, the discs: mkiso.py); the F11 cards need DEFINES=UART_KBD
#   make boottests QUICK=1            every CD boot card (DEFINES=UART_KBD for f11, f11hd, f11esc, f11menu, setuporder)
#   make menutests QUICK=1 DEFINES=UART_KBD   the CD-ROM disc menu (bios/sys/test/menutest.S): CARD=menu (the hotkey,
#                                     a disc change, a restart), then CARD=menucold (that run's flash, no CMOS block),
#                                     CARD=menuold (long names, a flash as a BIOS with 32-character names left it)
#   make fdtests QUICK=1 DEFINES="UART_KBD FLOPPY"   floppy drive A: from images (bios/sys/test/fdtest.S; FD_CARDS in
#                                     mkcddisk.py; fdmenucold takes the flash fdmenu left)
# Results: build/out_<sysbios>_<disk>/ sim.log (POST codes, testbench), console.txt (port 8888h),
# frame.ppm. JOBS limits the Verilator build's parallelism (other jobs share the machine).

ROOT := ../..
include $(ROOT)/sim/common/pc_soc.mk
B    := build
SYSBIOS ?= own
VGABIOS ?= own
DISK ?= test
# DISK=test: the boot sector program (bios/sys/test/$(TEST).S: disktest, clocktest, ticktest, sizetest);
# TEST=sizetest: the card (CARD, bios/sys/test/mksizedisk.py)
TEST ?= disktest
CARD ?=
CAPTURE_AT ?= 0
JOBS ?= 4
# more Verilator options, e.g. VL_OPT="-O3 -CFLAGS -O2": a slower build, a faster run
VL_OPT ?=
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
OUT := $(B)/out_$(notdir $(SYSBIOS))_$(DISK)$(if $(CARD),_$(CARD))

DEFINES ?=
$(shell mkdir -p $(B); echo '$(DEFINES)' | cmp -s - $(B)/defines.stamp || echo '$(DEFINES)' > $(B)/defines.stamp)
SRCS := tb_sysbios.v $(ROOT)/sim/common/mig_app_model.v $(ROOT)/sim/common/sd_card_model.v \
        $(ROOT)/sim/common/spi_flash_model.v \
        $(PC_SOC_SRCS)
DEPS := $(SRCS) $(B)/defines.stamp $(PC_SOC_DEPS)
INCS := $(PC_SOC_INCS)
VL_FLAGS := --binary -j $(JOBS) -Wno-fatal -Wno-lint -Wno-style --timing $(INCS) --top-module tb_sysbios \
            -GCAPTURE=1 -GMAX_CYCLES=$(MAX_CYCLES) -GROM_HEX='"$(B)/rom.hex"' -GCFG_HEX='"$(B)/cfg.hex"' \
            -GFRAME_FILE='"$(B)/frame.ppm"' -GOUT_DIR='"$(B)"' \
            $(addprefix +define+,$(DEFINES)) $(VL_OPT)

.PHONY: all model rom run clean sizetests cdtests boottests menutests fdtests
SIZE_CARDS := blank win98 osr25 cdroms nocsd large sdsc bitstream
sizetests: $(B)/obj/Vtb_sysbios
	@for c in $(SIZE_CARDS); do $(MAKE) -s run TEST=sizetest CARD=$$c > /dev/null 2>&1; \
	  printf '%-10s ' $$c; grep -a "sizetest: \(PASS\|FAIL\)" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt || echo "no result"; done
CD_CARDS := frag names toofrag nocd cdoff hidden rootlabel longnames cue
cdtests: $(B)/obj/Vtb_sysbios
	@for c in $(CD_CARDS); do $(MAKE) -s run TEST=cdtest CARD=$$c > /dev/null 2>&1; \
	  printf '%-10s ' $$c; grep -a "cdtest: \(PASS\|FAIL\)" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt || echo "no result"; \
	  while IFS= read -r l; do tr -d '\r' < $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt | grep -aqxF -- "$$l" \
	    || echo "           FAIL: no POST line \"$$l\""; done < $(B)/cd_post.txt; \
	  grep -a "^CD-ROM:" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt | sed 's/^/           /'; done
BOOT_CARDS := noemu floppy fd288 hdemu nonboot noentry nodisc hdfirst f11 f11hd f11esc f11menu setuporder
boottests: $(B)/obj/Vtb_sysbios
	@for c in $(BOOT_CARDS); do $(MAKE) -s run TEST=boottest CARD=$$c > /dev/null 2>&1; \
	  printf '%-10s ' $$c; grep -a "boottest: \(PASS\|FAIL\)" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt || echo "no result"; \
	  grep -a "^Not booting\|^Booting" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt | sed 's/^/           /'; done
MENU_CARDS := menu menucold menuold
menutests: $(B)/obj/Vtb_sysbios
	@rm -f $(B)/menu_nv.hex
	@for c in $(MENU_CARDS); do $(MAKE) -s run TEST=menutest CARD=$$c > /dev/null 2>&1; \
	  printf '%-10s ' $$c; grep -a "menutest: \(PASS\|FAIL\)" $(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt || echo "no result"; done
FD_CARDS := fd fd360 fd12 fddmf fd2880 fdro fdcdoff fdempty fdnone fdnopart fdboot fdnoboot fdnodisk fdlast fdf11 fdsetup \
            fdmenu fdmenucold
fdtests: $(B)/obj/Vtb_sysbios
	@for c in $(FD_CARDS); do $(MAKE) -s run TEST=fdtest CARD=$$c > /dev/null 2>&1; o=$(B)/out_$(notdir $(SYSBIOS))_$(DISK)_$$c/console.txt; \
	  printf '%-10s ' $$c; grep -a "fdtest: \(PASS\|FAIL\)" $$o || echo "no result"; \
	  while IFS= read -r l; do tr -d '\r' < $$o | grep -aqxF -- "$$l" || echo "           FAIL: no line \"$$l\""; done < $(B)/cd_post.txt; \
	  grep -a "^Floppy:\|^Not booting\|^Booting\|^fdtest: block" $$o | sed 's/^/           /'; done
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
	python3 $(ROOT)/tools/mkbootcfg.py $(B)/cfg.hex --hd $(HD_$(DISK)) $(if $(QUICK),--quick-boot)
	as --32 -o $(B)/disktest.o $(ROOT)/bios/sys/test/$(TEST).S
	ld -m elf_i386 -Ttext=0x7C00 --oformat binary -o $(B)/disktest.bin $(B)/disktest.o
ifeq ($(CARD),)
	python3 $(ROOT)/bios/sys/test/mkdisk.py $(B)/disktest.bin $(B)/disktest.img
	echo "+sd_bin=$(SD_IMG)" > $(B)/sd_args
else
	python3 $(ROOT)/bios/sys/test/$(if $(filter cdtest boottest menutest fdtest,$(TEST)),mkcddisk.py,mksizedisk.py) $(B)/disktest.bin $(B) \
	    $(CARD) $(if $(QUICK),--quick-boot) $(if $(filter CD_AUDIO,$(DEFINES)),--cda) $(if $(filter FLOPPY,$(DEFINES)),--fd) \
	    $(if $(filter cdtest boottest menutest fdtest,$(TEST)),$(if $(filter UART_KBD,$(DEFINES)),--skip-logo)) > $(B)/sd_args
endif

run: $(B)/obj/Vtb_sysbios rom
	mkdir -p $(OUT)
	$(B)/obj/Vtb_sysbios $$(cat $(B)/sd_args) $(if $(filter-out 0,$(CAPTURE_AT)),+capture_at=$(CAPTURE_AT)) \
	    > $(OUT)/sim.log 2>&1; tail -3 $(OUT)/sim.log
	cp $(B)/console.txt $(OUT)/console.txt
	if [ -f $(B)/frame.ppm ]; then mv $(B)/frame.ppm $(OUT)/; fi

clean:
	rm -rf $(B)
