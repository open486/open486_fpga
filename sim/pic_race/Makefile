# PIC tests (hw/rtl/port/pic8259.v): the acknowledge race (tb_pic_race.v) and the random PC-like load (tb_pic.sv)
#   make [SEED=n OPS=n]
ROOT := ../..
SEED ?= 1
OPS  ?= 20000
run:
	iverilog -g2012 -o build_pic_race $(ROOT)/sim/pic_race/tb_pic_race.v $(ROOT)/hw/rtl/port/pic8259.v && vvp -n build_pic_race
	verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_pic -Mdir build tb_pic.sv \
	    $(ROOT)/hw/rtl/port/pic8259.v > build.log 2>&1 || (tail -20 build.log && false)
	build/Vtb_pic +seed=$(SEED) +ops=$(OPS)
