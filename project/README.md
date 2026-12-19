# ELCT918 Project: Eyeriss row-stationary accelerator on the Nexys 4 DDR

Team 1: Mohamed Amr, Amr Walid Elkamash. Course: ELCT918 (GUC), Dr. Eman Azab, MSc Eng. Nour ElShahawy.
Paper: Eyeriss (Chen et al., IEEE JSSC 52(1), 2017). Model: AlexNet conv1-conv5, 8-bit, 100 ImageNet validation images.

## Result in one paragraph
A 64-PE (8 x 8) row-stationary array built from our unchanged Lab 5 PE runs AlexNet conv1-conv5 on the
Nexys 4 DDR (xc7a100t) at 50 MHz. All weights live in the board's DDR2 (Lab 7 MIG). Input tiles arrive over
Ethernet, and commands and results go over UART. On the board, every output of all five layers matched the
bit-accurate Python model on 5 images: 0 mismatches in 2,424,960 outputs.

| | Value |
|---|---|
| Accuracy (100 images) | float 59 % / 86 %, quantized 57 % / 85 % (top-1 / top-5) |
| Board latency | 29,063,256 cycles per image = 581 ms at 50 MHz |
| Resources (final, routed) | 49,226 LUTs (77.6 %), 34,699 FFs, 37.5 BRAM, 83 DSP |
| Timing | WNS +0.035 ns at 50 MHz |
| Power (Vivado, vectorless) | 1.438 W; about 0.84 J per image |
| Second configuration | 32 PEs: 26,717 LUTs, 0.402 W, 1.85x slower |

## Flow (how the pieces fit)
1. `elct918_task1` (Python): load AlexNet, quantize to the PE's 8-bit formats, calibrate shifts so no
   partial sum wraps, write the bit-accurate reference outputs and the hex weights and inputs (`build/`).
2. `elct918_day2` (Python): the architecture plan, mapping of each layer onto the 8 x 8 array, cycle estimates.
3. `elct918_day3` (Verilog): `conv_layer_engine.v` (64 PEs + layer controller), max pooling, self-checking
   testbench `tb_conv_layer.v` for every layer (Level A).
4. `level_b` (Verilog + Python): the full system on the board.
   - RTL: `accel_link_top.v` (top), `accel_link_core.v`, `eth_loader.v`, `cmd_unit.v` (the instruction set),
     `ddr_mover.v` (DDR2), UART, Lab 6 Ethernet receiver, Lab 7 DDR2 interface.
   - Host: `tiler.py` (splits each layer into calls that fit the 4,096-word buffers), `board.py` (Ethernet +
     UART driver), `board_run.py` (runs whole images and checks every layer), `host_run.py` (one test layer).
5. `report`: results log, screenshots, Vivado reports, block diagram.

## The accelerator's instruction set (UART, 921,600 baud)
| Opcode | Operands | Does |
|---|---|---|
| `P` | - | ping, replies "E918" |
| `S` | - | status: counters, cycle counter, DDR2 state (25 bytes) |
| `Z` | - | clear counters |
| `C` | index, 16-bit value | write one of 16 layer-configuration registers |
| `R` | - | run the configured layer call |
| `M` | buffer, 24-bit address, 16-bit count | read a buffer (outputs come back post-processed) |
| `D` | destination, 24-bit DDR2 address, 16-bit count | copy words from DDR2 into the ifmap or weight buffer |

Data (ifmap, weights, bias, DDR2 words) goes over Ethernet: UDP broadcast to port 5005, an 8-byte header
(magic 0xE9, buffer id, sequence number, 24-bit word address) and then the words.

## How to run
- Task 1: see `elct918_task1/elct918/FINISH_TASK1_WINDOWS.md` (use `--refs 100` for the 100-image board run).
- One layer in simulation (Vivado xsim): `elct918_day3/run_layer.bat`.
- Whole link in simulation: `level_b/sim/run_link.bat stride4` (add `ddr` to route weights through DDR2).
- Vivado: create the project with `level_b/rtl`, `level_b/constraints/accel_link.xdc`, the Day 3 engine and
  the Lab 5 PE, top = `accel_link_top`; then `source level_b/scripts/add_ddr2.tcl` to add the Lab 7 MIG.
- Board: PC Ethernet adapter at 192.168.10.1/24, board UART on a COM port, then in `level_b/python`:
  - `python host_run.py --ref ref --com COM4` (one synthetic layer)
  - `python board_run.py --com COM4 --images 5 --ddr` (Level C: 5 images, all layers)
  - `python board_run.py --com COM4 --images 100 --ddr --classify` (100-image accuracy, about 4.7 hours)

Dependencies: Python 3 with numpy, torch, torchvision, pyserial; Vivado 2020.1; Icarus Verilog (optional).
