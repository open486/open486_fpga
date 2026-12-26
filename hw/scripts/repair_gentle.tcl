# the last failing paths, gently: only their own nets again (all, or one at a time), the rest of the routing kept; several tries, each from the start
proc sl {} { list [get_property SLACK [get_timing_paths -max_paths 1 -setup]] [llength [get_timing_paths -max_paths 2000 -slack_lesser_than 0 -setup]] [get_property SLACK [get_timing_paths -max_paths 1 -hold]] }
open_checkpoint loop_best.dcp
foreach p [get_timing_paths -max_paths 5 -slack_lesser_than 0 -setup] { puts "L5 PATH [get_property SLACK $p] [get_property STARTPOINT_PIN $p] -> [get_property ENDPOINT_PIN $p] levels [get_property LOGIC_LEVELS $p]" }
close_design
proc done {} { set r [sl]; puts "L5 [clock format [clock seconds] -format %H:%M:%S] $r"
  if {[lindex $r 0] >= 0 && [lindex $r 2] >= 0} { write_checkpoint -force loop3_met.dcp; report_route_status -file loop_route.txt; puts "L5 MET"; return 1 }; return 0 }
foreach t {crit place rewire lut pin all ends} {
  open_checkpoint loop_best.dcp; puts "L5 try $t"
  set P [get_timing_paths -max_paths 20 -slack_lesser_than 0 -setup]
  if {[catch { switch $t {
    crit   { phys_opt_design -critical_cell_opt -critical_pin_opt }
    place  { phys_opt_design -placement_opt }
    rewire { phys_opt_design -rewire }
    lut    { phys_opt_design -lut_opt -casc_opt }
    pin    { phys_opt_design -routing_opt }
    all    { set n [get_nets -of_objects $P]; route_design -unroute -nets $n; route_design -nets $n -delay; route_design -preserve }
    ends   { phys_opt_design -directive Explore; phys_opt_design -directive AggressiveExplore }
  } } e]} { puts "L5 failed: $e" }
  if {[catch {done} d]} { puts "L5 $d"; set d 0 }
  close_design
  if {$d} break
}
