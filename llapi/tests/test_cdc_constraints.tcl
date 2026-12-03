# SPDX-License-Identifier: GPL-2.0-or-later
# Tcl-side inventory/coverage checks. This is not a Quartus fitted-netlist test.
set sdc [lindex $argv 0]
set fixtures {}
foreach port {0 1} {
    set prefix [format {emu|snes_llapi_bridge:llapi_bridge|llapi_snapshot_cdc:port[%d].mailbox|} $port]
    for {set bit 0} {$bit < 42} {incr bit} {lappend fixtures $prefix[format {holding[%d]} $bit]}
    for {set bit 0} {$bit < 41} {incr bit} {lappend fixtures $prefix[format {dst_data[%d]} $bit]}
    foreach leaf {dst_valid request_level captured_level arrived_meta arrived_sync returned_meta returned_sync} {
        lappend fixtures $prefix$leaf
    }
}
proc get_registers {patterns} {
    set result {}
    foreach name $::inventory {
        foreach pattern $patterns {
            if {[string match $pattern $name]} {lappend result $name;break}
        }
    }
    return $result
}
proc foreach_in_collection {var collection body} {uplevel 1 [list foreach $var $collection $body]}
proc get_register_info {item option} {
    if {$option ne "-name"} {error "unsupported register query"}
    return $item
}
proc set_net_delay {args} {
    if {[llength $args]!=6 || [lindex $args 0] ne "-max" || [lindex $args 1]!=8.0
        || [lindex $args 2] ne "-from" || [lindex $args 4] ne "-to"} {
        error "unexpected physical bound"
    }
    lappend ::bounded [list [lindex $args 3] [lindex $args 5]]
}
proc run {label names wanted_failure} {
    set ::inventory $names;set ::bounded {}
    catch {namespace delete ::snes_llapi_cdc}
    set failed [catch {source $::sdc} message]
    if {$failed != $wanted_failure} {error "$label: unexpected result: $message"}
    if {!$failed && ([llength $::bounded]!=88 || [llength [lsort -unique $::bounded]]!=88)} {
        error "$label: incomplete or duplicate physical coverage"
    }
}
run complete $fixtures 0
run missing_data [lreplace $fixtures 13 13] 1
run duplicate_register [concat $fixtures [list [lindex $fixtures 0]]] 1
set alias [string map [list {holding[0]} holdingA0B] [lindex $fixtures 0]]
run ambiguous_bracket_match [concat $fixtures [list $alias]] 1
puts "PASS CDC Tcl inventory:88uniquephysicalbounds;missing/duplicate/ambiguousreject"
