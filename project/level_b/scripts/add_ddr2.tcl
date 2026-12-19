# add_ddr2.tcl : add the DDR2 parts to YOUR accel_link Vivado project.
# 1. Open the accel_link project in Vivado (the one that made the BOARD PASS bitstream).
# 2. Tcl Console:
#      source {C:/Users/alsaad/Documents/GitHub/ELCT918/project/level_b/scripts/add_ddr2.tcl}
# 3. Generate Bitstream.
set here  [file normalize [file dirname [info script]]]
set lb    [file normalize "$here/.."]
set lab7  [file normalize "$here/../../../Lab7 assignment"]

# RTL: our new files + Lab 7's adapter and MIG wrapper (used unchanged)
add_files -norecurse [list \
    "$lb/rtl/ddr_mover.v" \
    "$lab7/rtl/ddr_if.v" \
    "$lab7/rtl/ram2ddr_fixed.vhd" ]
# make sure the edited files are the ones in the project (re-adding is harmless)
add_files -norecurse [list "$lb/rtl/accel_link_top.v" "$lb/rtl/accel_link_core.v" \
    "$lb/rtl/cmd_unit.v" "$lb/rtl/eth_loader.v"]

# the MIG IP generated in Lab 7 (component name "ddr": 300 MHz DDR2, 200 MHz sys clock)
set xci "$lab7/vivado_ddr/ddr_sweep.srcs/sources_1/ip/ddr/ddr.xci"
if {[llength [get_ips -quiet ddr]] == 0} {
    import_ip -files [list $xci] -name ddr
}
generate_target all [get_ips ddr]
catch { create_ip_run [get_ips ddr] }

# simulation-only models must not go into synthesis
foreach f {ddr_model.v ram2ddr_model.v} {
    set h [get_files -quiet $f]
    if {[llength $h]} { set_property used_in_synthesis false $h; set_property used_in_implementation false $h }
}
set_property top accel_link_top [current_fileset]
update_compile_order -fileset sources_1
puts "\n*** DDR2 parts added. Now: Generate Bitstream. ***\n"
