#============================================================================
# build_bram_board.tcl -- ELCT918 Lab Assignment 7, Task 2.4
#
# Builds bram_sweep_top end to end and writes every report the task asks for:
# utilisation, timing and power. Non-project mode, so it runs from the Tcl
# Console with no clicking and leaves a reproducible record.
#
#     cd {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/sim}
#     source ../scripts/build_bram_board.tcl
#
# About five minutes. Outputs into sim/:
#     bram_sweep_top.bit                 program this onto the board
#     reports/task2_util.rpt             utilisation  (BRAM row)
#     reports/task2_timing.rpt           timing summary (WNS)
#     reports/task2_power.rpt            power (BRAM row -- Task 3 needs it)
#     reports/task2_drc.rpt              design rule check
#
# NOTE ON SOURCES: rtl/ now also holds pe_array.v and the two PE variants
# from Task 4.2. They are listed explicitly below rather than globbed, so
# this build cannot accidentally pull in the array or pick the wrong top.
#============================================================================

set part "xc7a100tcsg324-1"
set top  "bram_sweep_top"

set srcs {
    ../rtl/bram.v
    ../rtl/bram_if.v
    ../rtl/mem_ctrl.v
    ../rtl/bram_sweep_top.v
}
set xdc "../constraints/nexys4ddr_bram.xdc"

file mkdir reports
catch {close_design}

puts "\n=================================================================="
puts " Task 2.4  board build    top=$top  part=$part"
puts "=================================================================="

foreach s $srcs {
    if {![file exists $s]} { error "missing source: $s" }
    read_verilog [list $s]
}
if {![file exists $xdc]} { error "missing constraints: $xdc" }
read_xdc [list $xdc]

synth_design -top $top -part $part
opt_design
place_design
route_design

#--------------------------------------------------------------- the reports
report_utilization    -file reports/task2_util.rpt
report_timing_summary -file reports/task2_timing.rpt
report_drc            -file reports/task2_drc.rpt

# Vector-less estimate: no switching activity has been annotated, so Vivado
# assumes default toggle rates. Good enough for Task 2.4, which only needs
# the magnitude and the BRAM share. Task 3 compares data patterns, and that
# needs a real SAIF from simulation -- a default-toggle estimate cannot tell
# all-zeros from an LFSR, because it never looks at the data.
report_power -file reports/task2_power.rpt

#----------------------------------------------------------- key numbers out
set tp [get_timing_paths -quiet -max_paths 1 -nworst 1 -setup]
set wns "n/a"
if {[llength $tp]} { set wns [format "%.3f" [get_property SLACK $tp]] }

set u ""
catch { set u [report_utilization -return_string] }
proc row {text name} {
    set re "\\|\\s*${name}\\s*\\|\\s*(\[\\d.\]+)\\s*\\|\\s*\[\\d.\]+\\s*\\|\\s*(\[\\d.\]+)\\s*\\|\\s*(\[\\d.\]+)\\s*\\|"
    if {[regexp $re $text -> used avail pct]} { return [list $used $avail $pct] }
    return {0 0 0}
}
set bram [row $u {Block RAM Tile}]
set lut  [row $u {Slice LUTs\*?}]
set ff   [row $u {Slice Registers}]

set p ""
set ptot "n/a"
catch { set p [report_power -return_string] }
if {[regexp {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)} $p -> v]} { set ptot $v }

write_bitstream -force ${top}.bit

puts "\n=================================================================="
puts " RESULTS -- copy these into the report"
puts "------------------------------------------------------------------"
puts [format " Block RAM tiles : %s of %s   (%s %%)" \
      [lindex $bram 0] [lindex $bram 1] [lindex $bram 2]]
puts [format " Slice LUTs      : %s of %s   (%s %%)" \
      [lindex $lut 0] [lindex $lut 1] [lindex $lut 2]]
puts [format " Flip-flops      : %s of %s   (%s %%)" \
      [lindex $ff 0] [lindex $ff 1] [lindex $ff 2]]
puts " WNS at 100 MHz  : $wns ns"
puts " Total on-chip P : $ptot W   (see reports/task2_power.rpt for the BRAM row)"
puts "------------------------------------------------------------------"
puts " bitstream: [pwd]/${top}.bit"
puts "=================================================================="
puts ""
puts " Expected on the board, with SW0 SW2 SW3 SW4 up and CPU RESET pressed:"
puts "   LED\[2\] lit        -- PASS, zero mismatches"
puts "   LED\[15:8\] dark    -- error count zero"
puts "   display 00018000  -- 98304 cycles = 16384 words x 6"
puts "   SW\[8\] up          -- shows the read pass, same number"
puts "=================================================================="
