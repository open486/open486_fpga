# loop_best.dcp's last failing path: its wires routed again for the shortest delay (one net at a time, longest first), then all other nets around them
proc sl {} { set p [get_timing_paths -max_paths 2000 -slack_lesser_than 0 -setup]
  list [get_property SLACK [get_timing_paths -max_paths 1 -setup]] [llength $p] [get_property SLACK [get_timing_paths -max_paths 1 -hold]] }
foreach n {99 3 1} {
  open_checkpoint loop_best.dcp
  set p [get_timing_paths -max_paths 1 -setup]
  set nets [get_nets -of_objects $p]
  if {$n < 99} { set nets [lrange [lsort -integer -increasing -index 1 [lmap x $nets { list $x [get_property FLAT_PIN_COUNT $x] }]] 0 end]; set nets [get_nets [lmap x [lrange $nets 0 [expr {$n*2}]] { lindex $x 0 }]] }
  puts "L4 try $n: [llength $nets] nets"
  if {[catch { route_design -unroute -nets $nets; route_design -nets $nets -delay; route_design -directive NoTimingRelaxation } e]} { puts "L4 failed: $e"; close_design; continue }
  set r [sl]; puts "L4 [clock format [clock seconds] -format %H:%M:%S] $r"
  if {[lindex $r 0] < 0} { catch {phys_opt_design -directive AggressiveExplore}; set r [sl]; puts "L4 [clock format [clock seconds] -format %H:%M:%S] phys_opt $r" }
  if {[lindex $r 0] >= 0 && [lindex $r 2] >= 0} { write_checkpoint -force loop3_met.dcp; report_route_status -file loop_route.txt; puts "L4 MET"; break }
  close_design
}
