#!/usr/bin/env bash
# sim/ddr3_lite/run.sh MODEL_DIR [plusargs]: tb_ddr3_lite with Vivado's xsim (the PHY needs the unisim primitives).
# MODEL_DIR holds Micron's DDR3 model (ddr3.v, 2048Mb_ddr3_parameters.vh, from Micron's site), not
# part of this repository.
set -e
root="$(cd "$(dirname "$0")/../.." && pwd)"
model="$(readlink -f "$1")"; shift
work="${WORK:-$root/build/ddr3_lite}"; mkdir -p "$work"; cd "$work"
cp "$model/2048Mb_ddr3_parameters.vh" .
{
  for f in hw/rtl/port/ddr3_lite_app.v hw/rtl/port/ddr3_lite_init.v hw/rtl/port/uart_tx.v third_party/litedram/litedram_core.v; do echo "verilog work \"$root/$f\""; done
  echo "verilog work \"$model/ddr3.v\""
  echo "sv work \"$root/sim/ddr3_lite/tb_ddr3_lite.v\" ${TBDEFS:-}"
  echo "verilog work \"$XILINX_VIVADO/data/verilog/src/glbl.v\""
} > p.prj
echo "run all" > r.tcl
xelab -prj p.prj -relax -L unisims_ver -L secureip tb_ddr3_lite glbl -s tb > elab.log 2>&1 || { tail -20 elab.log; exit 1; }
xsim tb -t r.tcl $(for a in "$@"; do echo "-testplusarg ${a#+}"; done) > run.log 2>&1
grep -E "^(PASS|FAIL|ERROR)" run.log | head -6
