# opl3.v against Nuked-OPL3 (the test oracle, not part of this repository):
#   make NUKED=<Nuked-OPL3 checkout>      (https://github.com/nukeykt/Nuked-OPL3)
# builds the RTL with Verilator, the reference program against the checkout, runs every
# script from gen_tests.py through both and compares the samples (they must be equal).
#   make lint                             verilator --lint-only -Wall on opl3.v
ROOT  := ../..
B     := build
NUKED ?= $(error set NUKED=<path to a Nuked-OPL3 checkout>)
RTL   := $(ROOT)/hw/rtl/port/opl3.v
TESTS := waves env fb lfo rhythm all9 all18 4op stereo fuzz1 fuzz2 fuzz3

.PHONY: all lint clean
all: $(B)/obj/Vtb_opl3 $(B)/ref_opl3 $(B)/scripts.stamp
	@fail=0; for t in $(TESTS); do \
	  $(B)/ref_opl3 $(B)/$$t.txt > $(B)/$$t.ref && \
	  $(B)/obj/Vtb_opl3 +cmd=$(B)/$$t.txt +out=$(B)/$$t.rtl > /dev/null && \
	  python3 compare.py $(B)/$$t.rtl $(B)/$$t.ref || fail=1; \
	done; if [ $$fail = 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi

$(B)/obj/Vtb_opl3: tb_opl3.v $(RTL)
	verilator --binary --timing -j 0 -Wno-fatal -Wno-lint -Wno-style -Mdir $(B)/obj --top-module tb_opl3 tb_opl3.v $(RTL) > $(B)/verilator.log 2>&1 \
	  || (mkdir -p $(B); tail -30 $(B)/verilator.log; false)

$(B)/ref_opl3: ref_opl3.c | $(B)
	gcc -O2 -I$(NUKED) -o $@ ref_opl3.c $(NUKED)/opl3.c

$(B)/scripts.stamp: gen_tests.py | $(B)
	python3 gen_tests.py $(B) && touch $@

$(B):
	mkdir -p $(B)

lint:
	verilator --lint-only -Wall --top-module opl3 $(RTL)

clean:
	rm -rf $(B)
