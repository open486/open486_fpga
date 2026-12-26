# PCI link test: the MachXO2 side with Lattice Diamond (docs/LINK_TEST.md). Not run yet: written without Diamond at hand.
#   pnmainc hw/link_test/diamond.tcl                          Lattice's MachXO2 breakout board
#   DEV=LCMXO2-4000HC-4TG144C pnmainc hw/link_test/diamond.tcl     our bridge FPGA
# -> build/link_test/<device>/impl1/*.jed
set dev [expr {[info exists ::env(DEV)] ? $::env(DEV) : "LCMXO2-7000HE-4TG144C"}]
set src [file normalize [file dirname [info script]]]
set out [file normalize $src/../../build/link_test/$dev]
file mkdir $out; cd $out
if {[file exists lt_bridge.ldf]} { error "$out/lt_bridge.ldf exists: remove that directory for a fresh build" }
file copy -force $src/lt_bridge.lpf $out/lt_bridge.lpf
prj_project new -name lt_bridge -impl impl1 -dev $dev -synthesis lse -lpf $out/lt_bridge.lpf
prj_src add $src/lt_bridge.v $src/lt_pattern.v
prj_impl option top lt_bridge
prj_project save
prj_run Export -impl impl1 -task Jedecgen
prj_project close
