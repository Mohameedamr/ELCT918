#============================================================================
# power_bram.tcl -- ELCT918 Lab Assignment 7, Task 3, BRAM half
#
# Runs all ten BRAM cases (2 operations x 5 data patterns) end to end:
#
#   1. implement bram_power_top once, and write the post-implementation
#      functional netlist
#   2. for each case, simulate that netlist and record a SAIF
#   3. for each case, annotate the implemented design with its SAIF and
#      run report_power
#   4. collect the breakdown into one CSV
#
# One netlist serves all ten cases, which is what Task 3 asks for: measuring
# ten separately placed designs would compare placements, not data patterns.
#
#     cd {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/sim}
#     source ../scripts/power_bram.tcl
#
# Roughly 30-45 minutes: one implementation, then ten gate-level simulations
# of 200 us each.
#
# WHY A NETLIST SAIF AND NOT AN RTL ONE
# Lab 5 annotated an RTL SAIF onto the implemented design and Vivado matched
# 13 % of the nets, because synthesis renames, merges and retimes nearly
# everything. Simulating the post-implementation functional netlist instead
# took the match to 97 % and the confidence from Low to High. Task 3 refuses
# a vectorless estimate outright, so this is the difference between a
# measurement and a guess.
#============================================================================

set part   "xc7a100tcsg324-1"
set top    "bram_power_top"
set srcs   { ../rtl/bram.v ../rtl/bram_if.v ../rtl/mem_ctrl.v ../rtl/bram_power_top.v }
set xdc    "../constraints/nexys4ddr_bram_power.xdc"
set tb     "../tb/tb_power_bram.v"

set netlist "${top}_funcsim.v"
set dcp     "${top}_impl.dcp"

# pattern number -> short name used in file names
array set PNAME {0 zeros 1 ones 2 alt 3 55aa 4 lfsr 5 addr}
set patterns {0 1 2 3 4}          ;# the five patterns Task 3 lists
set ops      {write read}

file mkdir reports
file mkdir saif

#----------------------------------------------------------------------------
# 1. implement once
#----------------------------------------------------------------------------
if {![file exists $dcp]} {
    puts "\n==== implementing $top ===="
    catch {close_design}
    foreach s $srcs { read_verilog [list $s] }
    read_xdc [list $xdc]

    synth_design -top $top -part $part
    opt_design
    place_design
    route_design

    write_checkpoint -force $dcp
    write_verilog -force -mode funcsim $netlist
    report_utilization -file reports/power_bram_util.rpt
    report_timing_summary -file reports/power_bram_timing.rpt
    puts "wrote $dcp and $netlist"
} else {
    puts "\n==== reusing existing $dcp ===="
}

#----------------------------------------------------------------------------
# 2. simulate the netlist once per case and record a SAIF
#
# glbl is needed because the netlist instantiates Xilinx primitives that
# depend on the global set/reset net; without it the design never leaves
# reset and the SAIF records a dead circuit.
#----------------------------------------------------------------------------
#
# The netlist and testbench are compiled once into one snapshot (with
# -debug typical, which log_saif needs). Each case then only writes
# power_case.txt and reruns xsim. The case goes through a file because
# xsim is a .bat wrapper on Windows and cmd.exe splits plusargs at '='.
#
# Read-only cases: the testbench first fills the RAM with the same pattern
# for 260 us (see tb_power_bram.v), so the SAIF opens later.
#----------------------------------------------------------------------------
set glbl [file join $::env(XILINX_VIVADO) data verilog src glbl.v]

proc compile_sim {netlist tb glbl} {
    puts "\n==== compiling netlist + testbench ===="
    if {[catch {
        exec -ignorestderr xvlog -nolog $netlist $tb $glbl
        exec -ignorestderr xelab -nolog -debug typical \
             -L simprims_ver -L unisims_ver -s sim_power tb_power_bram glbl
    } msg]} {
        puts "  *** compile failed: $msg"
        return 0
    }
    return 1
}

proc run_case {pat opw opr saif} {
    set tag [file rootname [file tail $saif]]
    set do  "xsim_${tag}.tcl"
    set lead "264us"        ;# 260 us prefill + restart, see tb_power_bram.v

    set f [open power_case.txt w]
    puts $f "$pat $opw $opr"
    close $f

    set f [open $do w]
    puts $f "run $lead"
    puts $f "open_saif {$saif}"
    puts $f "log_saif \[get_objects -r /tb_power_bram/dut/*\]"
    puts $f "run 200us"
    puts $f "close_saif"
    puts $f "quit"
    close $f

    puts "  simulating -> $saif"
    if {[catch {
        exec -ignorestderr xsim sim_power -nolog -t $do
    } msg]} {
        puts "  *** simulation failed: $msg"
        return 0
    }
    return [file exists $saif]
}

#----------------------------------------------------------------------------
# 3. annotate and report
#----------------------------------------------------------------------------
proc power_row {rpt} {
    # pull the breakdown out of report_power's text
    array set v {total 0 dynamic 0 static 0 clocks 0 signals 0 logic 0 \
                 bram 0 io 0 mmcm 0 conf Unknown match ""}
    if {[regexp {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)} $rpt -> x]} { set v(total)   $x }
    if {[regexp {Dynamic \(W\)\s*\|\s*([0-9.]+)}            $rpt -> x]} { set v(dynamic) $x }
    if {[regexp {Device Static \(W\)\s*\|\s*([0-9.]+)}      $rpt -> x]} { set v(static)  $x }
    if {[regexp {\|\s*Clocks\s*\|\s*([0-9.]+)}              $rpt -> x]} { set v(clocks)  $x }
    if {[regexp {\|\s*Signals\s*\|\s*([0-9.]+)}             $rpt -> x]} { set v(signals) $x }
    if {[regexp {\|\s*Slice Logic\s*\|\s*([0-9.]+)}         $rpt -> x]} { set v(logic)   $x }
    if {[regexp {\|\s*Block RAM\s*\|\s*([0-9.]+)}           $rpt -> x]} { set v(bram)    $x }
    if {[regexp {\|\s*I/O\s*\|\s*([0-9.]+)}                 $rpt -> x]} { set v(io)      $x }
    if {[regexp {\|\s*MMCM\s*\|\s*([0-9.]+)}                $rpt -> x]} { set v(mmcm)    $x }
    if {[regexp {Confidence Level\s*\|\s*(\w+)}             $rpt -> x]} { set v(conf)    $x }
    return [array get v]
}

if {![compile_sim $netlist $tb $glbl]} { return }

catch {close_design}
open_checkpoint $dcp

set csv [open "power_bram.csv" w]
puts $csv "memory,operation,pattern,pattern_name,total_w,dynamic_w,static_w,clocks_w,signals_w,logic_w,bram_w,io_w,confidence"
flush $csv

puts "\n==== ten cases ===="
foreach op $ops {
    if {$op eq "write"} { set opw 1 ; set opr 0 } else { set opw 0 ; set opr 1 }

    foreach pat $patterns {
        set name $PNAME($pat)
        set tag  "bram_${op}_${name}"
        set saif "saif/${tag}.saif"

        puts "\n-- $op / $name"

        if {![file exists $saif]} {
            if {![run_case $pat $opw $opr $saif]} {
                puts $csv "BRAM,$op,$pat,$name,,,,,,,,,SIM_FAILED"
                flush $csv
                continue
            }
        } else {
            puts "  reusing $saif"
        }

        reset_switching_activity -all
        if {[catch { read_saif -strip_path tb_power_bram/dut $saif } msg]} {
            puts "  *** read_saif failed: $msg"
            puts $csv "BRAM,$op,$pat,$name,,,,,,,,,SAIF_FAILED"
            flush $csv
            continue
        }

        report_power -file "reports/power_${tag}.rpt" -xpe "reports/power_${tag}.xpe"
        set f [open "reports/power_${tag}.rpt" r] ; set rpt [read $f] ; close $f
        array set r [power_row $rpt]

        puts [format "  total %s W  dynamic %s W  BRAM %s W  confidence %s" \
              $r(total) $r(dynamic) $r(bram) $r(conf)]

        puts $csv "BRAM,$op,$pat,$name,$r(total),$r(dynamic),$r(static),$r(clocks),$r(signals),$r(logic),$r(bram),$r(io),$r(conf)"
        flush $csv
    }
}

close $csv

#----------------------------------------------------------------------------
# 4. toggle-rate sweep (Task 3 plot 2): write-only, the LFSR SAIF for every
#    control net, then the 32 write-data bits forced to 0/25/50/100 % of the
#    100 MHz clock with static probability 0.5. Rates above one change per
#    access (16.7 %) cannot occur with this controller; the sweep measures
#    sensitivity, not a reachable operating point.
#----------------------------------------------------------------------------
set dnets [get_nets -quiet {mem_wdata[*]}]
foreach c [get_cells -hier -filter {REF_NAME =~ RAMB*}] {
    foreach p [get_pins -quiet $c/DI*DI[*]] {
        set n [get_nets -quiet -of $p]
        if {$n ne ""} { lappend dnets $n }
    }
}
set dnets [lsort -unique $dnets]
puts "\n==== toggle sweep on [llength $dnets] write-data nets ===="

set csv [open "power_bram_toggle.csv" w]
puts $csv "memory,operation,toggle_pct,static_prob,total_w,dynamic_w,static_w,clocks_w,signals_w,logic_w,bram_w,io_w,confidence"
foreach tr {0 25 50 100} {
    reset_switching_activity -all
    read_saif -strip_path tb_power_bram/dut saif/bram_write_lfsr.saif
    set_switching_activity -static_probability 0.5 -signal_rate [expr {$tr * 1.0}] $dnets
    set tag "bram_toggle_${tr}"
    report_power -file "reports/power_${tag}.rpt" -xpe "reports/power_${tag}.xpe"
    set f [open "reports/power_${tag}.rpt" r] ; set rpt [read $f] ; close $f
    array set r [power_row $rpt]
    puts [format "  toggle %3d %%  dynamic %s W  BRAM %s W" $tr $r(dynamic) $r(bram)]
    puts $csv "BRAM,write,$tr,0.5,$r(total),$r(dynamic),$r(static),$r(clocks),$r(signals),$r(logic),$r(bram),$r(io),$r(conf)"
}
close $csv

puts "\n=================================================================="
puts " wrote power_bram.csv"
puts " per-case reports in reports/power_bram_*.rpt"
puts "=================================================================="
puts ""
puts " CHECK THE CONFIDENCE COLUMN. Anything below High means the SAIF did"
puts " not annotate enough nets and the numbers are not a measurement."
puts " Each report's 'Design Nets Matched' line gives the percentage."
