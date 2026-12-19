#============================================================================
# run_modelsim_lab7.do -- ELCT918 Lab Assignment 7, Task 2
#
# Run from the sim/ directory:
#     ModelSim>  do run_modelsim_lab7.do
#
# Runs two testbenches:
#   1. tb_bram          the memory on its own, preload + write + read-first
#   2. tb_mem_ctrl_bram the controller driving it, all six data patterns
#
# $finish inside a testbench would otherwise stop this macro, so onbreak
# resumes it.
#============================================================================

onbreak {resume}
onerror {resume}

if {[file exists work]} { vdel -all }
vlib work
vmap work work

echo "=== compiling ==="
vlog -work work ../rtl/bram.v
vlog -work work ../rtl/bram_if.v
vlog -work work ../rtl/mem_ctrl.v
vlog -work work ../tb/tb_bram.v
vlog -work work ../tb/tb_mem_ctrl_bram.v

echo ""
echo "=== TEST 1 : tb_bram  (16-bit x 4096, preloaded) ==="
vsim -c -voptargs="+acc" work.tb_bram
run -all
quit -sim

echo ""
echo "=== TEST 2 : tb_mem_ctrl_bram  (32-bit x 1024, six patterns) ==="
vsim -c -voptargs="+acc" work.tb_mem_ctrl_bram
run -all
quit -sim

echo ""
echo "=== done ==="
