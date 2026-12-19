#============================================================================
# create_ddr_project.tcl -- ELCT918 Lab Assignment 7, Task 1
#
# Builds the Vivado project for the DDR2 sweep and generates the Clocking
# Wizard, so the only IP left to create by hand is the MIG.
#
# In the Vivado Tcl Console (welcome screen, no project open):
#   source {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/scripts/create_ddr_project.tcl}
#
# Creates  <lab>/vivado_ddr/ddr_sweep.xpr  with
#   sources      rtl/ram2ddr_fixed.vhd, ddr_if.v, mem_ctrl.v, ddr_sweep_top.v
#   constraints  constraints/nexys4ddr_ddr.xdc
#   top          ddr_sweep_top
#   IP           clk_wiz_0: 100 MHz in -> 200 MHz (clk_out1) + 100 MHz (clk_out2),
#                active-high reset, locked output
#
# Deliberately NOT added: top.v, ddr_test_top.v, BRAM_top.v, bram_sweep_top.v,
# pe_array.v -- alternative top levels with the same port names.
#
# Then, by hand: IP Catalog -> Memory Interface Generator, component name
# "ddr" (see docs/TASK1_howto.md, Step 2).
#============================================================================

set here     [file normalize [file dirname [info script]]]
set root     [file normalize "$here/.."]
set proj_dir "$root/vivado_ddr"
set part     "xc7a100tcsg324-1"

if {[file exists "$proj_dir/ddr_sweep.xpr"]} {
    puts "\n*** $proj_dir/ddr_sweep.xpr already exists -- opening it, not rebuilding."
    puts "*** Delete the vivado_ddr folder first if you really want a fresh project.\n"
    open_project "$proj_dir/ddr_sweep.xpr"
    return
}

create_project ddr_sweep $proj_dir -part $part
set_property target_language Verilog [current_project]

#------------------------------------------------------------------ sources
add_files -norecurse [list \
    "$root/rtl/ram2ddr_fixed.vhd" \
    "$root/rtl/ddr_if.v" \
    "$root/rtl/mem_ctrl.v" \
    "$root/rtl/ddr_sweep_top.v" ]
# [list ...] matters: the lab folder is "Lab7 assignment", and a bare string
# with a space in it is split into two file names.
add_files -fileset constrs_1 -norecurse [list "$root/constraints/nexys4ddr_ddr.xdc"]
set_property top ddr_sweep_top [current_fileset]

#------------------------------------------------------- Clocking Wizard
# clk_out1 MUST be 200 MHz: it is the MIG's sys_clk_i and, with
# "Reference Clock = Use System Clock", also its IDELAYCTRL reference.
create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_0
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ                {100.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ  {200.000} \
    CONFIG.CLKOUT2_USED                {true}    \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ  {100.000} \
    CONFIG.RESET_TYPE                  {ACTIVE_HIGH} \
    CONFIG.USE_LOCKED                  {true}    \
] [get_ips clk_wiz_0]
generate_target all [get_files clk_wiz_0.xci]

#----------------------------------------------------------------- report
set ip [get_ips clk_wiz_0]
puts "\n=================================================================="
puts " project   $proj_dir/ddr_sweep.xpr"
puts " part      $part   top ddr_sweep_top"
puts " clk_wiz_0 in  [get_property CONFIG.PRIM_IN_FREQ $ip] MHz"
puts "           out1 [get_property CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $ip] MHz  (to MIG)"
puts "           out2 [get_property CONFIG.CLKOUT2_REQUESTED_OUT_FREQ $ip] MHz  (user logic)"
puts "           reset [get_property CONFIG.RESET_TYPE $ip], locked [get_property CONFIG.USE_LOCKED $ip]"
puts ""
puts " NEXT: IP Catalog -> Memory Interface Generator (MIG 7 Series),"
puts "       component name  ddr   -- docs/TASK1_howto.md, Step 2"
puts "==================================================================\n"
