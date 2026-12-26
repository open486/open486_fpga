# PCI link test: the MachXO2 side with the open tools (yosys, nextpnr-machxo2, prjtrellis' ecppack), docs/LINK_TEST.md
#   make                 LCMXO2-1200HC-4TG144C, the same package and pins
# For the LCMXO2-7000HE (Lattice's breakout board) and the LCMXO2-4000HC use Lattice Diamond (diamond.tcl): the pip
# packages' nextpnr has only the 640U and 1200 chip databases. With a nextpnr built for them: make DEV=7000HE.
# From pip (pip install yowasp-yosys yowasp-nextpnr-machxo2): make YOSYS=yowasp-yosys NEXTPNR=yowasp-nextpnr-machxo2 PACK=yowasp-xo2pack
DEV     ?= 1200HC
YOSYS   ?= yosys
NEXTPNR ?= nextpnr-machxo2
PACK    ?= ecppack
OUT     := ../../build/link_test/xo2_$(DEV)
SRC     := lt_bridge.v lt_pattern.v

$(OUT)/lt_bridge.bit: $(SRC) lt_bridge.lpf Makefile
	mkdir -p $(OUT)
	$(YOSYS) -q -l $(OUT)/yosys.log -p "read_verilog $(SRC); synth_lattice -family xo2 -top lt_bridge -json $(OUT)/lt_bridge.json; stat"
	$(NEXTPNR) --device LCMXO2-$(DEV)-4TG144C --json $(OUT)/lt_bridge.json --lpf lt_bridge.lpf --textcfg $(OUT)/lt_bridge.cfg \
	    --report $(OUT)/report.json --log $(OUT)/nextpnr.log -q
	$(PACK) $(OUT)/lt_bridge.cfg $@
