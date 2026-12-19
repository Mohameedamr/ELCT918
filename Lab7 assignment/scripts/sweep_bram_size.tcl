#============================================================================
# sweep_bram_size.tcl -- ELCT918 Lab Assignment 7, Task 4.1
#
# Synthesises bram.v on its own, out of context, once for every combination of
# data width and depth, and records how many block RAM primitives Vivado
# actually allocated. From that it computes the storage efficiency:
#
#     eta = (DATA_W x DEPTH) / (bits physically allocated)
#
# A RAMB18E1 holds 18432 bits and a RAMB36E1 holds 36864. Those are not
# 16 x 1024 and 32 x 1024: the extra two bits in every eighteen were put there
# as parity bits, and a memory whose width is a power of two simply leaves them
# unused. Whether that waste shows up depends on the depth, because the depth
# decides which aspect ratio the primitive has to be configured in -- which is
# exactly what this sweep measures rather than assumes.
#
# Run from the sim/ directory:
#     vivado -mode batch -source ../scripts/sweep_bram_size.tcl
#
# Outputs:
#     bram_size_sweep.csv              one row per design point
#     util_bram_w<W>_d<D>.rpt          full utilisation report, for screenshots
#============================================================================

set rtl    "../rtl/bram.v"
set part   "xc7a100tcsg324-1"
set widths {8 16 18 32 36}
set depths {1024 4096}

set RAMB18_BITS 18432
set RAMB36_BITS 36864

set csv [open "bram_size_sweep.csv" w]
puts $csv "data_w,depth,useful_bits,ramb18,ramb36,allocated_bits,eta_percent,luts,regs"

puts "\n============================================================"
puts " Task 4.1  block RAM size sweep   part $part"
puts "============================================================"

foreach d $depths {
    foreach w $widths {

        catch {close_design}

        read_verilog [list $rtl]
        synth_design -top bram -part $part -mode out_of_context \
                     -generic DATA_W=$w -generic DEPTH=$d

        set rb18 [llength [get_cells -hier -quiet -filter {REF_NAME =~ "RAMB18*"}]]
        set rb36 [llength [get_cells -hier -quiet -filter {REF_NAME =~ "RAMB36*"}]]
        set luts [llength [get_cells -hier -quiet -filter {REF_NAME =~ "LUT*"}]]
        set regs [llength [get_cells -hier -quiet -filter {REF_NAME =~ "FD*"}]]

        set useful    [expr {$w * $d}]
        set allocated [expr {$rb18 * $RAMB18_BITS + $rb36 * $RAMB36_BITS}]

        if {$allocated > 0} {
            set eta [format "%.1f" [expr {100.0 * $useful / $allocated}]]
        } else {
            set eta "n/a"
        }

        report_utilization -file [format "util_bram_w%d_d%d.rpt" $w $d]

        puts [format " DATA_W=%2d DEPTH=%5d : %3d x RAMB18 + %3d x RAMB36 = %7d bits\
 for %7d useful  -> eta = %s%%   (%d LUT, %d reg)" \
              $w $d $rb18 $rb36 $allocated $useful $eta $luts $regs]

        puts $csv "$w,$d,$useful,$rb18,$rb36,$allocated,$eta,$luts,$regs"
        flush $csv
    }
}

close $csv
catch {close_design}

puts "============================================================"
puts " wrote bram_size_sweep.csv"
puts "============================================================"
