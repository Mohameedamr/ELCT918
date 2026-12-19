#============================================================================
# bram_ooc.xdc -- out-of-context constraints for the block RAM depth sweep
# ELCT918 Lab Assignment 7, Task 4.1 steps 2 and 4
#
# Only a clock. There are no pin assignments because this build is deliberately
# out of context: at DATA_W = 36 the memory has data_in, data_out and a 19-bit
# address, about 93 ports, and the XC7A100T in the CSG324 package offers 210
# usable I/O. A top level with real pins would still fit at 36 bits but would
# be measuring the pinout, not the memory, and the sweep's whole purpose is to
# find the block RAM ceiling. Out of context removes the I/O from the question.
#
# Task 4.1 step 2 asks for WNS at 100 MHz, so the period here is what that
# number is measured against.
#============================================================================

create_clock -name clk -period 10.000 -waveform {0 5} [get_ports clk]

# The sweep drives the memory from a testbench, not from pads, so the input
# and output paths have no board timing to meet. Leaving them unconstrained
# keeps the reported WNS about the block RAM itself.
set_false_path -from [get_ports {w_en addr[*] data_in[*]}]
set_false_path -to   [get_ports {data_out[*]}]
