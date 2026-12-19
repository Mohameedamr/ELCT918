#============================================================================
# sweep_pe_array.tcl -- ELCT918 Lab Assignment 7, Task 4.2
#
# Sweeps N_PE for the Eyeriss PE array and records what the device spends.
#
#   vivado -mode batch -source ../scripts/sweep_pe_array.tcl \
#          -tclargs <mode> <variant> [n_pe list]
#
#   mode     synth   synthesis only, ~1 min per point at small N_PE. Use this
#                    first: it gives utilisation and finds the ceiling fast.
#            impl    full opt + place + route, which is the only way to get a
#                    real WNS and a real power number.
#
#   variant  dsp     multiply in DSP48E1  (eyeriss_rs_pe)
#            lut     multiply in LUTs     (eyeriss_rs_pe_lut, use_dsp="no")
#            spad    DSP multiply + a private 1 Ki x 16 BRAM per PE (step 5)
#
# In the Vivado GUI Tcl Console instead:
#   set argv {synth dsp}                  ; source ../scripts/sweep_pe_array.tcl
#   set argv {impl  dsp {64 80 96 104}}   ; source ../scripts/sweep_pe_array.tcl
#
# ---------------------------------------------------------------------------
# MEASUREMENT NOTE -- this script originally counted primitives with
# get_cells and that was wrong, in two directions at once:
#
#   * two LUT5s pack into one LUT6 SITE, so counting LUT cells over-states
#     logic LUTs (62 395 cells vs 57 866 sites at N_PE = 128);
#   * distributed RAM also occupies LUT sites, and two RAMD32 share one LUT6,
#     so counting RAMD/RAMS cells both mis-scales and -- worse -- those sites
#     were missing from the LUT total altogether.
#
# The net error reported 98.4 % LUT at N_PE = 128 when the true figure is
# 114.0 %: a design that does not fit, reported as one that comfortably does.
# Everything below now comes from report_utilization, which counts sites.
# get_cells is for finding things, not for measuring them.
# ---------------------------------------------------------------------------
#
# Every point is wrapped in catch. A run that fails to fit is not an error in
# this experiment -- it is the result -- so the failure is recorded and the
# sweep carries on.
#
# Outputs (in sim/):
#   pe_sweep_<variant>_<mode>.csv
#   reports/util_<variant>_N<n>.rpt, timing_..., power_..., fail_...
#============================================================================

#---------------------------------------------------------------- arguments
set mode    "synth"
set variant "dsp"
set n_list  {1 2 4 8 16 32 64 96 112 128}

if {[llength $argv] >= 1} { set mode    [lindex $argv 0] }
if {[llength $argv] >= 2} { set variant [lindex $argv 1] }
if {[llength $argv] >= 3} { set n_list  [lindex $argv 2] }

switch -- $variant {
    dsp  { set use_dsp 1 ; set with_spad 0 }
    lut  { set use_dsp 0 ; set with_spad 0 }
    spad { set use_dsp 1 ; set with_spad 1 }
    default { error "variant must be dsp, lut or spad (got '$variant')" }
}
if {$mode ne "synth" && $mode ne "impl"} {
    error "mode must be synth or impl (got '$mode')"
}

set part    "xc7a100tcsg324-1"
set rtl_dir "../rtl"
set xdc     "../constraints/pe_array.xdc"

file mkdir reports

#------------------------------------------------------------------ helpers
# One utilisation row -> {used available percent}, or {} if absent.
proc util_row {text name} {
    # used is [\d.]+, not \d+: Block RAM Tile is counted in halves (one
    # RAMB18 = 0.5 tile), and \d+ silently turned 0.5 into "not found" -> 0.
    set re "\\|\\s*${name}\\s*\\|\\s*(\[\\d.\]+)\\s*\\|\\s*\[\\d.\]+\\s*\\|\\s*(\[\\d.\]+)\\s*\\|\\s*(\[\\d.\]+)\\s*\\|"
    if {[regexp $re $text -> used avail pct]} {
        return [list $used $avail $pct]
    }
    return {}
}

proc field {text name idx dflt} {
    set r [util_row $text $name]
    if {[llength $r] == 0} { return $dflt }
    return [lindex $r $idx]
}

#--------------------------------------------------------------------- run
set csv_path "pe_sweep_${variant}_${mode}.csv"
set csv [open $csv_path w]
puts $csv "n_pe,status,slice_lut,lut_pct,lut_logic,lut_mem,lutram_pct,ff,ff_pct,dsp,dsp_pct,bram_tiles,tiles_pct,wns_ns,power_w,note"
flush $csv

puts "\n=================================================================="
puts " Task 4.2  PE array sweep    variant=$variant  mode=$mode"
puts " USE_DSP=$use_dsp  WITH_SPAD=$with_spad  part=$part"
puts " N_PE: $n_list"
puts "=================================================================="

foreach n $n_list {

    puts "\n---- N_PE = $n ----------------------------------------------"
    catch {close_design}

    set wns   "n/a"
    set power "n/a"
    set note  ""

    set rc [catch {
        read_verilog [glob $rtl_dir/*.v]
        if {[file exists $xdc]} { read_xdc [list $xdc] }

        synth_design -top pe_array -part $part \
                     -generic N_PE=$n \
                     -generic USE_DSP=$use_dsp \
                     -generic WITH_SPAD=$with_spad

        if {$mode eq "impl"} {
            opt_design
            place_design
            route_design
        }
    } msg]

    if {$rc} {
        set fp [open "reports/fail_${variant}_N${n}.txt" w]
        puts $fp "variant=$variant mode=$mode N_PE=$n"
        puts $fp "----------------------------------------------------"
        puts $fp $msg
        close $fp

        set oneline [string map {"\n" " | "} $msg]
        if {[string length $oneline] > 200} {
            set oneline "[string range $oneline 0 199]..."
        }
        puts " *** FAILED: $oneline"
        puts $csv "$n,FAILED,,,,,,,,,,,,,,\"$oneline\""
        flush $csv
        continue
    }

    #------------------------------------------- utilisation, counted as sites
    report_utilization -file "reports/util_${variant}_N${n}.rpt"
    set u ""
    catch { set u [report_utilization -return_string] }

    set slut   [field $u {Slice LUTs\*?}      0 0]
    set slutp  [field $u {Slice LUTs\*?}      2 0]
    set llog   [field $u {LUT as Logic}       0 0]
    set lmem   [field $u {LUT as Memory}      0 0]
    set lmemp  [field $u {LUT as Memory}      2 0]
    set ff     [field $u {Slice Registers}    0 0]
    set ffp    [field $u {Slice Registers}    2 0]
    set dsp    [field $u {DSPs}               0 0]
    set dspp   [field $u {DSPs}               2 0]
    set tiles  [field $u {Block RAM Tile}     0 0]
    set tilesp [field $u {Block RAM Tile}     2 0]

    if {$slutp > 100.0}  { set note "Slice LUTs over 100% -- will not fit" }
    if {$lmemp > 100.0}  { set note "LUT as Memory over 100% -- will not fit" }

    #--------------------------------------------------- timing and power
    if {$mode eq "impl"} {
        report_timing_summary -file "reports/timing_${variant}_N${n}.rpt"
        set tp [get_timing_paths -quiet -max_paths 1 -nworst 1 -setup]
        if {[llength $tp]} {
            set wns [format "%.3f" [get_property SLACK $tp]]
            if {$wns < 0 && $note eq ""} { set note "timing not met at 100 MHz" }
        }

        report_power -file "reports/power_${variant}_N${n}.rpt"
        set pstr ""
        catch { set pstr [report_power -return_string] }
        if {[regexp {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)} $pstr -> p]} {
            set power $p
        }
    }

    puts [format " N_PE=%3d  SliceLUT %6d (%6s%%)  logic %6d  mem %6d (%6s%%)\
  FF %6d (%6s%%)  DSP %3d (%6s%%)  BRAM %5s (%5s%%)  WNS %s  P %s  %s" \
          $n $slut $slutp $llog $lmem $lmemp $ff $ffp $dsp $dspp \
          $tiles $tilesp $wns $power $note]

    puts $csv "$n,ok,$slut,$slutp,$llog,$lmem,$lmemp,$ff,$ffp,$dsp,$dspp,$tiles,$tilesp,$wns,$power,\"$note\""
    flush $csv
}

close $csv
catch {close_design}

puts "\n=================================================================="
puts " wrote $csv_path"
puts "=================================================================="
