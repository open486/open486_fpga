# post-route repair until a whole round of directives brings nothing (post_route.dcp is not written over: loop_best.dcp)
open_checkpoint post_route.dcp
proc sl {} {
    set t 0; set p [get_timing_paths -max_paths 2000 -slack_lesser_than 0 -setup]
    foreach x $p { set t [expr {$t + [get_property SLACK $x]}] }
    list [get_property SLACK [get_timing_paths -max_paths 1 -setup]] [llength $p] $t [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
}
set c [sl]; puts "LOOP start $c"; set t0 [clock seconds]; set best -9; set idle 0
set dirs {AggressiveExplore AlternateReplication AggressiveFanoutOpt}
for {set i 0} {$idle < [llength $dirs] && [clock seconds] - $t0 < 3000 && [lindex $c 0] < 0} {incr i} {
    set d [lindex $dirs [expr {$i % [llength $dirs]}]]
    if {[catch {phys_opt_design -directive $d} e]} { puts "LOOP failed: $d: $e"; incr idle; continue }
    set r [sl]; puts "LOOP [clock format [clock seconds] -format %H:%M:%S] $d: $r"
    if {[lindex $r 2] > [lindex $c 2] + 0.001} { set idle 0 } else { incr idle }
    set c $r
    if {[lindex $r 3] >= 0 && [lindex $r 0] > $best} { set best [lindex $r 0]; write_checkpoint -force loop_best.dcp }
}
report_route_status -file loop_route.txt
report_timing -max_paths 400 -nworst 1 -slack_lesser_than 0 -no_header -file failall2.txt
puts "LOOP best $best"
