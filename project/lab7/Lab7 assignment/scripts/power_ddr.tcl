#============================================================================
# power_ddr.tcl -- ELCT918 Lab Assignment 7, Task 3, DDR2 half
#
# Opens the routed DDR2 design from Task 1 (ddr_sweep_top: the pattern is
# SW[2:0], write/read SW[3]/SW[4], loop forever SW[5], so every case runs on
# this one netlist) and runs report_power once per case, with the activity
# of the data nets set per case using set_switching_activity, as Task 3
# prescribes for DDR2 ("simulating the MIG through calibration is slow").
#
#     cd {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/sim}
#     vivado -mode batch -source ../scripts/power_ddr.tcl
#
# Writes power_ddr.csv (10 cases), power_ddr_toggle.csv (toggle sweep) and
# one report per run in reports/.
#
#----------------------------------------------------------------------------
# HOW THE ACTIVITY IS DERIVED (from the measured controller timing, Task 1)
#
#   access rate      write: 1 word / 18 cycles  @100 MHz = 180.0 ns
#                    read : 1 word / 35.24 cycles        = 352.4 ns
#
#   alpha = probability that a data bit changes from one word to the next
#           zeros 0 · ones 0 · alternating 1 · 55/AA 1 · LFSR 0.5
#   SP    = static probability of a data bit being 1
#           zeros 0 · ones 1 · the other three 0.5
#
#   write path   mem_wdata (100 MHz) and app_wdf_data (ui_clk) change once
#                per access, so their rate is alpha x access rate.
#                ram2ddr copies the word into all four 16-bit lanes and
#                masks off the three it does not want, so the BL8 burst on
#                ddr2_dq carries the SAME word eight times: one possible
#                transition per access on the pins, alpha x access rate.
#
#   read path    the DRAM returns the whole aligned 8-word burst, and in a
#                sequential sweep those 8 columns hold 8 consecutive pattern
#                words, so ddr2_dq makes up to 8 transitions per access:
#                8 alpha x access rate. app_rd_data carries the burst in two
#                64-bit beats (2 alpha). ram_dq_o holds the one selected word
#                (alpha).
#
#   the idle direction is quiet: in write-only the read-data nets do not
#   toggle, and in read-only the write-data nets do not.
#
# Rates are given with -signal_rate (million transitions per second), which
# is unambiguous across the 100, 150 and 300 MHz domains. Everything not
# named here keeps Vivado's default activity, identical in every case, so
# differences between cases come only from the data.
#
# Bidirectional DQ pins: the FPGA drives them only during a write burst
# (BL8 = 4 tCK plus preamble/postamble, about 6 tCK of every 54 tCK write
# period, 11 %), and with IO Power Reduction ON the MIG enables the FPGA's
# input termination only around read bursts (about 8 tCK of every 106 tCK
# read period, 7.6 %). Those duty cycles are set on the IOBUF T and
# INTERMDISABLE nets when they are driven by logic; this is what makes the
# I/O row differ between write-only and read-only.
#============================================================================

set dcp {../vivado_ddr/ddr_sweep.runs/impl_1/ddr_sweep_top_routed.dcp}

array set PNAME {0 zeros 1 ones 2 alt 3 55aa 4 lfsr}
array set ALPHA {0 0.0   1 0.0   2 1.0   3 1.0   4 0.5}
array set SPROB {0 0.0   1 1.0   2 0.5   3 0.5   4 0.5}

set T_WR_NS 180.0
set T_RD_NS 352.4
set WR_DRIVE_DUTY 0.111      ;# fraction of time the FPGA drives DQ, write-only
set RD_TERM_DUTY  0.076      ;# fraction of time input termination is on, read-only

file mkdir reports

open_checkpoint $dcp

#------------------------------------------------------------ net groups
set wr_nets [concat [get_nets -quiet {mem_wdata[*]}] \
                    [get_nets -quiet -hier -filter {NAME =~ "*app_wdf_data[*"}]]
set rd_nets [concat [get_nets -quiet -hier -filter {NAME =~ "*app_rd_data[*"}] \
                    [get_nets -quiet {ram_dq_o[*]}]]
set dq      [get_ports {ddr2_dq[*]}]

set dq_iobufs [get_cells -hier -filter {NAME =~ "*gen_dq_iobuf*u_iobuf_dq"}]
proc logic_nets {cells pinname} {
    set out {}
    foreach c $cells {
        set n [get_nets -quiet -of [get_pins -quiet $c/$pinname]]
        if {$n eq ""} continue
        set drv [get_cells -quiet -of [get_pins -quiet -leaf -of $n -filter {DIRECTION == OUT}]]
        if {$drv eq "" || [get_property REF_NAME $drv] in {GND VCC}} continue
        lappend out $n
    }
    return [lsort -unique $out]
}
set t_nets   [logic_nets $dq_iobufs T]
set idm_nets [logic_nets $dq_iobufs INTERMDISABLE]

puts "write-data nets: [llength $wr_nets]   read-data nets: [llength $rd_nets]"
puts "dq ports: [llength $dq]   dq iobufs: [llength $dq_iobufs]"
puts "T nets driven by logic: [llength $t_nets]   INTERMDISABLE nets: [llength $idm_nets]"

#------------------------------------------------------------ helpers
proc act {objs sp rate} {
    if {[llength $objs] == 0} return
    # rate in Mtr/s; a constant net has rate 0 and its SP pinned to 0 or 1
    set_switching_activity -static_probability $sp -signal_rate $rate $objs
}

proc set_dir {op} {
    global t_nets idm_nets WR_DRIVE_DUTY RD_TERM_DUTY
    # T = 1 -> output tristated; INTERMDISABLE = 1 -> termination off
    if {$op eq "write"} {
        act $t_nets   [expr {1.0 - $WR_DRIVE_DUTY}] 0.0
        act $idm_nets 1.0 0.0
    } else {
        act $t_nets   1.0 0.0
        act $idm_nets [expr {1.0 - $RD_TERM_DUTY}] 0.0
    }
}

proc power_row {rpt} {
    array set v {total "" dynamic "" static "" clocks "" signals "" logic "" \
                 bram "" io "" mmcm "" pll "" phaser "" conf ""}
    foreach {key pat} {
        total   {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)}
        dynamic {Dynamic \(W\)\s*\|\s*([0-9.]+)}
        static  {Device Static \(W\)\s*\|\s*([0-9.]+)}
        clocks  {\|\s*Clocks\s*\|\s*([0-9.<]+)}
        signals {\|\s*Signals\s*\|\s*([0-9.<]+)}
        logic   {\|\s*Slice Logic\s*\|\s*([0-9.<]+)}
        bram    {\|\s*Block RAM\s*\|\s*([0-9.<]+)}
        io      {\|\s*I/O\s*\|\s*([0-9.<]+)}
        mmcm    {\|\s*MMCM\s*\|\s*([0-9.<]+)}
        pll     {\|\s*PLL\s*\|\s*([0-9.<]+)}
        phaser  {\|\s*PHASER\s*\|\s*([0-9.<]+)}
        conf    {Confidence Level\s*\|\s*(\w+)}
    } {
        if {[regexp $pat $rpt -> x]} { set v($key) $x }
    }
    return [array get v]
}

set HDR "memory,operation,pattern,pattern_name,alpha,static_prob,total_w,dynamic_w,static_w,clocks_w,signals_w,logic_w,bram_w,io_w,mmcm_w,pll_w,phaser_w,confidence"
proc csv_row {fh prefix tag} {
    set fn "reports/power_${tag}.rpt"
    report_power -file $fn -xpe "reports/power_${tag}.xpe"
    set f [open $fn r] ; set txt [read $f] ; close $f
    array set r [power_row $txt]
    puts $fh "$prefix,$r(total),$r(dynamic),$r(static),$r(clocks),$r(signals),$r(logic),$r(bram),$r(io),$r(mmcm),$r(pll),$r(phaser),$r(conf)"
    flush $fh
    puts [format "  %-28s total %s  dynamic %s  I/O %s  signals %s" $tag \
          $r(total) $r(dynamic) $r(io) $r(signals)]
}

#------------------------------------------------------------ ten cases
set fh [open power_ddr.csv w]
puts $fh $HDR

foreach op {write read} {
    set f_acc [expr {1000.0 / ($op eq "write" ? $T_WR_NS : $T_RD_NS)}]   ;# M accesses/s
    foreach pat {0 1 2 3 4} {
        set a  $ALPHA($pat)
        set sp $SPROB($pat)
        reset_switching_activity -all
        set_dir $op
        if {$op eq "write"} {
            act $wr_nets $sp [expr {$a * $f_acc}]
            act $dq      $sp [expr {$a * $f_acc}]
            act $rd_nets 0.0 0.0
        } else {
            act [get_nets -quiet {ram_dq_o[*]}] $sp [expr {$a * $f_acc}]
            act [get_nets -quiet -hier -filter {NAME =~ "*app_rd_data[*"}] $sp [expr {2.0 * $a * $f_acc}]
            act $dq      $sp [expr {8.0 * $a * $f_acc}]
            act $wr_nets 0.0 0.0
        }
        csv_row $fh "DDR2,$op,$pat,$PNAME($pat),$a,$sp" "ddr_${op}_$PNAME($pat)"
    }
}
close $fh

#------------------------------------------------------------ toggle sweep
# Task 3 plot 2: dynamic power versus toggle rate 0/25/50/100 %, write-only,
# SP 0.5. "Toggle rate" is per clock of each net's own domain: mem_wdata
# 100 MHz, app_wdf_data 150 MHz (ui_clk), ddr2_dq 300 MHz (the memory clock).
set fh [open power_ddr_toggle.csv w]
puts $fh "memory,operation,toggle_pct,static_prob,total_w,dynamic_w,static_w,clocks_w,signals_w,logic_w,bram_w,io_w,mmcm_w,pll_w,phaser_w,confidence"
foreach tr {0 25 50 100} {
    set k [expr {$tr / 100.0}]
    reset_switching_activity -all
    set_dir write
    act [get_nets -quiet {mem_wdata[*]}] 0.5 [expr {$k * 100.0}]
    act [get_nets -quiet -hier -filter {NAME =~ "*app_wdf_data[*"}] 0.5 [expr {$k * 150.0}]
    act $dq      0.5 [expr {$k * 300.0}]
    act $rd_nets 0.0 0.0
    csv_row $fh "DDR2,write,$tr,0.5" "ddr_toggle_${tr}"
}
close $fh

puts "\nwrote power_ddr.csv and power_ddr_toggle.csv"
