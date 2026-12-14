# Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
#
# The pc_soc RTL for the whole-SoC simulations (sim/pc_soc*, sim/sysbios*, sim/vgabios), from hw/rtl/pc_soc.f
# (the list the board build reads too). Set ROOT first. Gives:
#   PC_SOC_SRCS  the RTL files (the testbench and its models are the including Makefile's)
#   PC_SOC_INCS  include directories (-I...)
#   PC_SOC_DEPS  everything a model rebuild depends on (sources, headers, the list itself)
PC_SOC_F    := $(ROOT)/hw/rtl/pc_soc.f
PC_SOC_SRCS := $(addprefix $(ROOT)/,$(shell sed -e 's/\#.*//' $(PC_SOC_F)))
PC_SOC_INCS := -I$(ROOT)/hw/rtl/fpu -I$(ROOT)/hw/rtl/cpu/core2 -I$(ROOT)/hw/rtl/cpu/core3 -I$(ROOT)/hw/rtl/fpu3
PC_SOC_DEPS := $(PC_SOC_SRCS) $(PC_SOC_F) $(wildcard $(ROOT)/hw/rtl/cpu/core2/*.vh) $(wildcard $(ROOT)/hw/rtl/cpu/core3/*.vh) $(ROOT)/hw/rtl/fpu/fpu_ucode.vh $(ROOT)/hw/rtl/fpu3/fpu3n_uop.vh
