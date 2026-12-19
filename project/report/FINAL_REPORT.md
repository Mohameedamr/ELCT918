<div class="cover">

<p class="uni">German University in Cairo</p>
<p class="course">ELCT918: Selected Topics in AI Accelerators Hardware Design</p>

<h1 class="title">From Processing Element to Accelerator</h1>
<p class="subtitle">Validating the Eyeriss Row-Stationary Architecture on the Nexys 4 DDR FPGA</p>
<p class="kind">Final Project Report</p>

<table class="covertab">
<tr><td>Team</td><td>Team 1: Mohamed Amr, Amr Walid Elkamash</td></tr>
<tr><td>Paper</td><td>Eyeriss (Chen, Krishna, Emer, Sze, IEEE JSSC 2017)</td></tr>
<tr><td>Model</td><td>AlexNet conv1–conv5, ImageNet (100 images)</td></tr>
<tr><td>Submitted to</td><td>Dr. Eman Azab and MSc Eng. Nour ElShahawy</td></tr>
<tr><td>GitHub repository</td><td><a href="https://github.com/Mohameedamr/ELCT918">https://github.com/Mohameedamr/ELCT918</a> (folder project/)</td></tr>
<tr><td>Date</td><td>19 December 2026</td></tr>
</table>

</div>

<div class="pb"></div>

@@TOC@@

<div class="pb"></div>

## Abstract

**The paper.** Eyeriss (Chen et al., ISSCC 2016 and IEEE JSSC 2017) is an accelerator chip for convolutional neural networks (CNNs). Its authors observe that in a CNN accelerator, moving data costs much more energy than computing with it: one DRAM access costs far more than a multiply-accumulate (MAC). Eyeriss therefore proposes the **row-stationary (RS) dataflow**. Each processing element (PE) keeps one filter row in a small local scratchpad and computes a 1-D convolution. PEs are arranged so that filter rows, input rows and partial sums are each reused as much as possible before going back to larger, more expensive memories. The 65 nm chip has 168 PEs (12 × 14), a 108 kB global buffer, a multicast network-on-chip, run-length compression of zeros and zero-data gating. It runs the AlexNet convolution layers at 34.7 frames/s with 278 mW.

**What we did.** We built an Eyeriss-style accelerator on the Digilent Nexys 4 DDR board (Artix-7 xc7a100t), around our unchanged Lab 5 RS processing element, and ran the AlexNet conv1–conv5 layers on it. We worked in steps. (1) We quantized torchvision AlexNet to the PE's 16-bit fixed-point format and wrote a bit-accurate Python model. This showed that the array needs 20-bit accumulators and a bias correction for truncation. (2) We planned an 8 × 8 = 64-PE array with flexible RS mapping, column adder trees and a polyphase method for the stride-4 first layer. (3) We wrote the RTL: the layer engine, a CRC-safe Ethernet loader, a UART command unit and a DDR2 mover. (4) We validated it in Verilator and Vivado xsim, then on the board. (5) We measured resources, timing, power, latency and energy.

**Results.** On the real board, every output of all five layers matched the Python model for 5 ImageNet images (**0 mismatches in 2,424,960 outputs**). One image takes **29.1 M cycles = 581.3 ms at 50 MHz**. The final design uses **49,218 LUTs (78 %), 83 DSPs and 37.5 BRAM tiles**, meets timing with **+0.188 ns** of slack, and draws an estimated **1.432 W (≈ 0.83 J per image)**. Accuracy on 100 images is **57 % top-1 / 85 % top-5** after quantization, compared with 59 % / 86 % in floating point. The DDR2 interface takes about 0.88 W of the total, which supports the paper's main claim that off-chip memory access dominates the energy cost.

### Level reached

| Level | Requirement (project brief) | Status | Main evidence |
|---|---|---|---|
| A (40 %) | Task 1 done; all conv layers bit-exact in simulation | **Done** | Verilator 25/25 layers bit-exact (Fig. 10); xsim conv3 0 / 64,896 mismatches (Fig. 11) |
| B (20 %) | All layers with control unit, DDR2 and host link, bit-exact in simulation | **Done** | xsim LINK PASS (Fig. 13) |
| C (15 %) | Required layers bit-exact on the board | **Done** | Board: conv1–conv5, 5 images, 0 mismatches (Fig. 15, 16) |
| D (15 %) | Accuracy and hardware evaluation | **Done** | 100-image accuracy 57 % / 85 % (bit-exact model, identical to the board); resources, Fmax, power, latency, energy and a second 32-PE configuration (Section 7) |
| Task 6 | Application proposal with first evidence | **Done** | Zero gating vs array density, with evidence from our final design: 46 % zero MACs, power by block, 32- vs 64-PE energy (Section 9) |

All required levels, A to D, are complete, and the design runs all five AlexNet convolution layers bit-exact on the real board.

<div class="pb"></div>

## 1. The Eyeriss paper: what it does

**Problem.** A CNN layer reads every weight and every input value many times. If each read goes to DRAM, the energy for moving data is far higher than the energy for the arithmetic. The paper ranks the storage levels from most to least expensive: DRAM, the global buffer (GLB), communication between PEs, and the PE's own scratchpad. The goal is to keep data in the cheap levels as long as possible.

**The row-stationary dataflow.** The basic job of a PE is a 1-D convolution: one filter row stays in the PE ("stationary"), one input-feature-map (ifmap) row slides past it, and one row of partial sums (psums) comes out (Fig. 1). A 2-D convolution is the sum of several such 1-D convolutions. Eyeriss places them on the 2-D array (Fig. 2) so that:

- **filter rows** are reused horizontally: each array row holds the same filter row;
- **ifmap rows** are reused diagonally: ifmap row *i + j* goes to PE (*i*, *j*);
- **psums** are accumulated vertically: each column adds its PEs' psums into one output row.

![Figure 1](figures/arch_pe_1d_conv.png)

*Figure 1. The RS primitive inside one PE: filter row [1, 2, 1] stays in the PE while the ifmap row streams past, giving one psum per position.*

![Figure 2](figures/arch_row_stationary.png)

*Figure 2. RS on a 3 × 3 array (filter 3 rows, ifmap 5 rows, output 3 rows). Wi = filter row i, Ii = ifmap row i. Each column sums to one output row. This figure shows our variant, where a column adder tree does the sum.*

**The chip.** 168 PEs (12 × 14) in 65 nm CMOS, 200 MHz core clock, 16-bit fixed point. Each PE has an ifmap scratchpad (12 × 16 b), a filter scratchpad (224 × 16 b) and a psum scratchpad (24 × 16 b), so it can work on up to p = 24 filters at once. A 108 kB GLB connects to DRAM over a 64-bit link. A custom network-on-chip multicasts data to the PEs that need it, using row and column ID tags. Run-length compression (RLC) shrinks the zeros in feature maps before they go to DRAM, and zero-data gating skips the MAC when an input is zero, which saves 45 % of PE power.

**Results reported.** For AlexNet conv1–conv5 at batch 4, the chip runs at 34.7 frames/s (23.1 GMAC/s) with 278 mW, which is 83.1 GMAC/s per W. It needs 0.0029 DRAM accesses per MAC.

**What we kept and what we changed.** We kept the RS primitive and the scratchpad sizes (through our Lab 5 PE), and the same reuse pattern. The paper's GLB, NoC, RLC and gating were not required by the brief. We replaced them with FPGA-friendly parts (section 4), and compare the two designs in section 8.

## 2. Our work in steps

| Step | Task (brief) | What we did | Result | Figures |
|---|---|---|---|---|
| 1 | Task 1 | Loaded AlexNet + 100 ImageNet images, measured float accuracy | 59 % / 86 % | 3 |
| 2 | Task 1 | Quantized to 16-bit fixed point, wrote the bit-accurate model, calibrated shifts, fixed PE wrap and truncation bias | 57 % / 85 %, 0 overflows | 3, 4 |
| 3 | Task 1 | Exported weights, inputs and golden references as hex files | 14 tensors per image, 100 images | 5 |
| 4 | Task 2 | Planned the 8 × 8 array, mapping, polyphase stride 4 and cycle estimates | 169.5 ms @ 100 MHz, u = 60.4 % | 6–8 |
| 5 | Task 3 | Wrote the layer engine RTL (64 Lab 5 PEs + controller + pooling) | – | 6 |
| 6 | Task 4 | Self-checking testbench on real layers (Verilator, xsim) | Level A: 0 mismatches | 10–12 |
| 7 | Task 3 | Wrote the host link: Ethernet loader, UART command unit, buffers | – | 9 |
| 8 | Task 4 | Whole-link testbench in xsim | Level B: LINK PASS | 13 |
| 9 | Task 3/4 | Synthesized and implemented on xc7a100t, first board test | BOARD PASS (stride-4 layer) | 14 |
| 10 | Task 3 | Added DDR2 (Lab 7 MIG + our mover) and tiling | 4.9 MB of weights in DDR2 | 9 |
| 11 | Task 4 | Ran all AlexNet conv layers on the board, 5 images | Level C: 0 mismatches | 15–17 |
| 12 | Task 5 | Resources, timing, power, latency, energy, 32-PE configuration | Level D | 18–23 |
| 13 | Task 6 | Zero gating vs array density proposal, evidence from our final design | 46 % zero MACs; 30 % less energy with 64 PEs | 24 |

<div class="pb"></div>

## 3. Task 1: model preparation

### Step 1: load the model and the data, and measure float accuracy

We used torchvision AlexNet (weights IMAGENET1K_V1) and ILSVRC2012 validation images 1–100 with their official labels, downloaded from the Hugging Face imagenet-1k dataset. The floating-point model scores **59 % top-1 and 86 % top-5** on these 100 images (Fig. 3).

### Step 2: quantize and build the bit-accurate model

Weights and activations are 16-bit signed fixed point, the format of our Lab 5 PE. A PE multiplies 16 b × 16 b into a 32-bit product, keeps 16 bits after a right shift, and accumulates a row of products in its 16-bit wrapping psum. The array then adds up to 8 PE psums (19 bits) into a **20-bit wrapping accumulator** per column. For each layer, the script chooses a right shift (`shift`) before accumulation and an output shift (`out_shift`) after it. The Python model (`fastconv.conv2d_hw`) performs the operations in exactly the hardware's order, including where values wrap.

Two problems found by this model changed the design:

1. **PE psum wrap.** The first calibration let the PE's 16-bit psum wrap inside a row for conv2–conv5. The calibration now raises the shift until no row-unit psum can exceed 16 bits.
2. **Truncation bias.** Each right shift rounds down, losing about 0.5 LSB on average. Over thousands of MACs this became an offset of −180 to −571 LSB per output, and SQNR fell to 9–12 dB. A per-channel correction folded into the bias recovered **7 to 16 dB per layer** (Fig. 4).

![Figure 3](figures/task1_summary.png)

*Figure 3. Task 1 result file (`task1_summary.json`, 100 images): float 59 % / 86 %, quantized 57 % / 85 %, per-layer formats, shifts, peak PE psum and bias correction. Console figures in this report are rendered from the log and result files in the repository; screenshots taken on our PC are labelled "Screenshot".*

![Figure 4](figures/chart_sqnr.png)

*Figure 4. Per-layer SQNR on real weights over 100 images, before and after the bias correction (`layer_sqnr.py`).*

| Version | Top-1 | Top-5 | Accumulator overflows |
|---|---|---|---|
| Floating point | 59 % | 86 % | – |
| 16-bit, first calibration | 59 % | 84 % | 0 |
| **16-bit, final (hardware-ordered, bias-corrected)** | **57 %** | **85 %** | **0** |

The 2-point top-1 change is 2 images out of 100. With 100 images the standard error of a top-1 score is about 5 points, so this change is within noise. Top-5 moved the other way.

### Step 3: export for the hardware

The script writes the hardware constants (Fig. 5), the weights and inputs as hex files, and golden reference outputs (14 tensors per image) for all 100 images. The same files feed the testbenches and the board scripts.

![Figure 5](figures/task1_layer_config.png)

*Figure 5. `layer_config.txt`: per-layer constants exported for the RTL and the host.*

<div class="pb"></div>

## 4. Task 2: architecture plan

### Step 4a: block diagram

![Figure 6](figures/block_diagram.png)

*Figure 6. Block diagram of `accel_link_top` with bus widths. Data arrives over Ethernet, commands over UART, and the weights live in DDR2. All of our logic runs at 50 MHz.*

### Step 4b: mapping AlexNet onto the 8 × 8 array (flexible row stationary)

- **Array row i** holds one *row unit*: (channel *c*, filter row *r*), or (*c*, *r*, phase) for conv1. Its filter rows are broadcast along the row.
- **Array column j** computes output row *e₀ + j*. Its 8 PEs hold 8 different row units of the same output row.
- **A column adder tree** (8 × 16 b → 19 b) feeds a **20-bit accumulator** per column. The Lab 5 PE has no psum input, so the tree replaces Eyeriss's PE-to-PE psum chain. The PE's cycle count does not depend on the data, so all 64 PEs run in lockstep.
- The accumulator wraps modulo 2²⁰, so **any 8 row units can share a column** in any order. Array rows stay busy even when R = 3.
- **p filters per PE**, chosen per layer for the fewest cycles, with p · S ≤ 224 and p ≤ 24 (the scratchpad sizes).

One PE job takes S + E·(S·p + p + 2) cycles, from Lab 5. Fig. 2 shows this mapping on a 3 × 3 example.

### Step 4c: stride 4 without changing the PE (polyphase)

The Lab 5 PE only supports stride 1, but conv1 has stride 4. We split every 11-tap filter row into 4 phases by tap index modulo 4. Each phase is a 3-tap, stride-1 convolution over every 4th ifmap column, and the 12th tap is an exact zero. The four phases add into the same accumulator, so the result is exactly the stride-4 convolution. This cuts conv1 from 5.93 M cycles at 18.5 % PE use to **1.74 M cycles at 63.3 %**.

![Figure 7](figures/arch_polyphase.png)

*Figure 7. Polyphase decomposition of a stride-4, 11-tap filter row into four stride-1, 3-tap row units.*

### Step 4d: tiling, cycles and the time estimate

![Figure 8](figures/task2_mapping_plan.png)

*Figure 8. Output of `elct918_day2/mapping_plan.py`: per-layer mapping, cycles, MACs and utilization, and the brief's formula T = M / (P · f · u).*

| Layer | C → M | R, stride | E | p | Row units | Planned cycles | PE use | ms @ 100 MHz |
|---|---|---|---|---|---|---|---|---|
| conv1 | 3 → 64 | 11, stride 4 (polyphase S = 3) | 55 | 16 | 132 | 1,735,836 | 63.3 % | 17.4 |
| conv2 | 64 → 192 | 5 | 27 | 24 | 320 | 5,128,960 | 68.2 % | 51.3 |
| conv3 | 192 → 384 | 3 | 13 | 24 | 576 | 3,108,096 | 56.4 % | 31.1 |
| conv4 | 384 → 256 | 3 | 13 | 16 | 1,152 | 4,188,672 | 55.8 % | 41.9 |
| conv5 | 256 → 256 | 3 | 13 | 16 | 768 | 2,792,448 | 55.8 % | 27.9 |
| **Total** | | | | | | **16,954,012** | **60.4 %** | **169.5** |

**Time per input:** T = M / (P · f · u) = 655,566,528 / (64 × 100 MHz × 0.604) = **169.5 ms**. The ideal-packing lower bound is 132 ms at u = 77.3 %. With the Lab 7 DDR2 path, which reads one word per access, the design would be memory-bound at about 1 s per image. 8-word bursts would bring that near 128 ms.

<div class="pb"></div>

## 5. Task 3: RTL implementation

### Step 5: the layer engine

`conv_layer_engine.v` instantiates 64 Lab 5 PEs in lockstep and loops m-group → e-group → unit-group through four states: **ASSIGN** (pick row units), **LOAD** (fill the scratchpads), **RUN** (all PEs compute) and **POST** (ReLU, `>> out_shift`, 16-bit saturation). `maxpool_engine.v` does 3 × 3, stride-2 max pooling. The memories sit outside the engine with one read port per array row, so the same engine works with testbench memory models and with the on-chip buffers.

### Steps 7 and 10: host link, control unit and DDR2

![Figure 9](figures/arch_system_flow.png)

*Figure 9. How one image flows through the system: (1) the weights go to DDR2 once; then, for each of the 1,752 calls per image, (2) the input tile and bias arrive over Ethernet, (3) `D` copies the weights from DDR2, (4) `C` and `R` configure and run the array, (5) the 20-bit sums collect in the output buffer, and (6) `M` reads the results back over UART.*

- **Data path:** the PC broadcasts UDP to port 5005 from 192.168.10.1. Each payload (up to 1,472 B) has an 8-byte header: magic byte 0xE9, buffer id, 16-bit sequence number and 24-bit word address.
- **CRC-safe loader:** Lab 6's `udp_rx` streams the payload out before the CRC is known, so a bad packet could overwrite good data. Our `eth_loader` writes each payload into a FIFO tentatively and commits it only on `pkt_good`.
- **Control path:** UART at 921,600 baud 8N1 drives a coarse-grained instruction set. `tiler.py` on the host acts as the compiler and turns each layer into C, D, R and M instructions.

| Opcode | Operands | Does |
|---|---|---|
| `P` | – | ping, replies "E918" |
| `S` | – | 25-byte status: counters, checksum, cycle counter, DDR2 state |
| `Z` | – | clear counters |
| `C` | index, 16-bit value | write one of 16 layer-configuration registers |
| `R` | – | run the configured layer call |
| `M` | buffer, 24-bit address, 16-bit count | read a buffer back (outputs post-processed) |
| `D` | destination, 24-bit DDR2 address, 16-bit count | copy words from DDR2 into a buffer |

**DDR2 and tiling.** No AlexNet layer fits in the 4,096-word buffers (conv3 alone has 663,552 weights). All 2,468,544 weight words (4.9 MB) are written into DDR2 once. Each layer is split into calls (channel chunk × filter chunk × output tile). Channel chunks add into the 20-bit accumulator, and because the sum wraps modulo 2²⁰, the tiled result is still bit-exact.

### Reused modules and the changes we made (brief, Task 3.1)

| Module | Source | Change |
|---|---|---|
| Processing element | Lab 5 | None |
| `RMII.v`, `crc32_eth.v`, `udp_rx.v` | Lab 6 | None (active-high reset driven by `~rst_n`) |
| `ddr_if.v`, `ram2ddr`, MIG | Lab 7 | Setup-gap parameter GAP = 2 clocks at 50 MHz (the same 40 ns as Lab 7 at 100 MHz) |
| Control unit (`uart_rx`, `uart_tx`, `cmd_unit`) | Ours | No Lab 8 RTL was provided; built to the Lab 8 plan (commands over UART, data over Ethernet) |
| `conv_layer_engine`, `maxpool_engine`, `eth_loader`, `ddr_mover`, buffers, `accel_link_top` | Ours | New |

**Reset (Task 3.2):** all of our modules use a synchronous, active-low reset (`rst_n`).

<div class="pb"></div>

## 6. Task 4: bit-exact validation, from simulation to the board

Every test compares every output word with the Task 1 reference and counts the mismatches.

### Step 6: Level A, each real layer in simulation

![Figure 10](figures/levelA_verilator.png)

*Figure 10. Verilator, real AlexNet, 5 images × 5 layers: every layer reports LAYER PASS with 0 mismatches (`results_level_a.txt`).*

![Figure 11](figures/levelA_xsim_conv3.png)

*Figure 11. Vivado xsim 2020.1 on our PC, real conv3 (image 1): 0 mismatches of 64,896 outputs, 3,328,513 cycles, the same count as Verilator (`xsim.log`).*

![Figure 12](figures/xsim_stride4_pass.png)

*Figure 12. Screenshot: Vivado xsim, synthetic conv1-style layer (C = 3, M = 8, R = 11, stride 4): 0 of 392 conv and 0 of 72 pooled outputs wrong.*

| Layer | Conv cycles | Pool cycles | Outputs checked per image | Mismatches |
|---|---|---|---|---|
| conv1 | 2,149,673 | 513,217 | 193,600 | 0 |
| conv2 | 5,552,129 | 356,929 | 139,968 | 0 |
| conv3 | 3,328,513 | – | 64,896 | 0 |
| conv4 | 4,633,601 | – | 43,264 | 0 |
| conv5 | 3,106,817 | 101,377 | 43,264 | 0 |
| **Total** | **18,770,733** | **971,523** | **484,992** | **0** |

### Step 8: Level B, the whole link in simulation

`tb_accel_link.v` plays both the PC and the Ethernet PHY. It sends an ARP frame, a frame for another port, and one packet with a flipped bit that must be rejected and resent. Then it checks the counters, reads weights back over UART, runs the layer and compares every output.

![Figure 13](figures/levelB_link_pass.png)

*Figure 13. Vivado xsim, `run_link.bat stride4`: the CRC-error packet is rejected, the weights read back correctly, and all 392 outputs are bit-exact. LINK PASS (`level_b/sim/xsim.log`).*

| Synthetic layer | Packets | CRC errors rejected | Engine cycles | Outputs over UART | Result |
|---|---|---|---|---|---|
| stride 4 (conv1-style) | 9 | 1 | 5,991 | 392 | LINK PASS |
| stride 1 | 5 | 1 | 11,929 | 3,380 | LINK PASS |
| 5 × 5, p = 24 (conv2-style) | 6 | 1 | 14,689 | 2,904 | LINK PASS |

### Step 9: first run on the board

![Figure 14](figures/board_run_stride4.png)

*Figure 14. Screenshot: `host_run.py` on the Nexys 4 DDR (17 Dec). 9 packets, 0 CRC errors, checksum match, 5,991 cycles (the same as simulation), 392 outputs bit-exact. BOARD PASS.*

### Step 11: Level C, all AlexNet conv layers on the board

![Figure 15](figures/board_run_alexnet_start.png)

![Figure 16](figures/board_run_alexnet_pass.png)

*Figures 15 and 16. Screenshots: `board_run.py --images 5 --ddr` (17 Dec). The weights are written into DDR2 once (4.9 MB in 4.9 s, 0 resends). Then 5 images run through all five layers, each with 0 mismatches. BOARD PASS (all layers bit-exact).*

| Layer | Calls | Engine cycles | ms @ 50 MHz | Mismatches per image |
|---|---|---|---|---|
| conv1 | 192 | 3,148,992 | 63.0 | 0 of 193,600 |
| conv2 | 792 | 11,728,728 | 234.6 | 0 of 139,968 |
| conv3 | 176 | 4,262,768 | 85.3 | 0 of 64,896 |
| conv4 | 352 | 5,943,008 | 118.9 | 0 of 43,264 |
| conv5 | 240 | 3,979,760 | 79.6 | 0 of 43,264 |
| **Total** | **1,752** | **29,063,256** | **581.3** | **0 of 484,992** |

<p class="pair"><img src="figures/board_photo_pass.jpg" alt="board"> <img src="figures/board_photo_ddr_run.jpg" alt="board"></p>

*Figure 17. Photos: the Nexys 4 DDR running `accel_link_top`. LEDs show the clock locked (LD15), the PHY out of reset (LD14), packet activity (LD11) and layer done (LD3); the CRC-error LED (LD13) stays off.*

<div class="pb"></div>

## 7. Task 5: accuracy and hardware evaluation

### 7.1 Accuracy

| | Top-1 | Top-5 |
|---|---|---|
| Floating point (Python) | 59 % | 86 % |
| Quantized, bit-exact model (Python) | 57 % | 85 % |
| Board | same as the quantized model (bit-exact on every layer it ran) | |

The board computes the same integer arithmetic as the quantized model and matched it on every output of all five layers for 5 images, so its accuracy equals the model's 57 % / 85 %. `board_run.py --classify` runs all 100 images on the board, but takes about 4.7 hours over the PC link.

### 7.2 Resources and maximum clock (final build, 18 Dec)

![Figure 18](figures/vivado_util_final.png)

![Figure 19](figures/vivado_timing_final.png)

*Figures 18 and 19. Utilization and timing of the final routed design (`final_util.rpt`, `final_timing.rpt`): WNS +0.188 ns, WHS +0.046 ns, all constraints met. Fmax ≈ 1 / (20 ns − 0.188 ns) ≈ 50.5 MHz.*

![Figure 20](figures/vivado_design_runs.png)

*Figure 20. Screenshot: Vivado Design Runs for the first 64-PE + DDR2 build (17 Dec, WNS +0.035 ns). The final build (18 Dec), after the switch to a synchronous `rst_n`, has the same resources and +0.188 ns of slack.*

| Resource | Used | Available | % |
|---|---|---|---|
| Slice LUTs | 49,218 | 63,400 | 77.6 |
| – of which distributed RAM (PE scratchpads) | 14,052 | 19,000 | 74.0 |
| Flip-flops | 34,703 | 126,800 | 27.4 |
| Block RAM tiles | 37.5 | 135 | 27.8 |
| DSP48E1 | 83 | 240 | 34.6 |
| Clock | 50 MHz (Fmax ≈ 50.5 MHz) | | |

### 7.3 Power

![Figure 21](figures/vivado_power_final.png)

*Figure 21. Screenshot: Vivado Report Power for the final build: 1.432 W total (1.321 W dynamic, 0.111 W static), junction temperature 31.5 °C, confidence low (vectorless).*

![Figure 22](figures/chart_power_breakdown.png)

*Figure 22. Where the 1.432 W goes. The DDR2 interface (I/O pins at 300 MHz, the MIG's PLL and PHASERs, and part of the MMCM power) costs about 0.88 W. The PE array's logic, DSPs and BRAM together draw under 0.15 W.*

### 7.4 Latency against the Task 2 estimate

![Figure 23](figures/chart_latency_per_layer.png)

*Figure 23. Per-layer latency at 50 MHz: the Task 2 plan, the untiled RTL simulation and the tiled board run.*

| | Cycles per image | @ 100 MHz | @ 50 MHz (board) |
|---|---|---|---|
| Task 2 plan (PE compute only) | 16,954,012 | 169.5 ms | 339.1 ms |
| Measured, conv (untiled simulation) | 18,770,733 | 187.7 ms | 375.4 ms |
| Measured, conv + pooling (untiled) | 19,742,256 | 197.4 ms | 394.8 ms |
| **Board, tiled calls (DDR2 build)** | **29,063,256** | 290.6 ms | **581.3 ms** |

The untiled simulation is 11 % above the plan, because buffer loading and post-processing are not overlapped with compute. Tiling adds another 55 % on the board, because small tiles leave PEs idle and each call reloads its buffers (conv2 is the worst, at 2.1 times). The PC-side wall-clock time is about 168 s per image, but the FPGA is busy for only 0.58 s of it; the rest is Python waiting on Ethernet and UART.

### 7.5 Energy per input

**1.432 W × 0.581 s ≈ 0.83 J per image** (conv1–conv5, final build). AlexNet conv1–conv5 is 655.6 M MACs, so the board reaches 1.13 GMAC/s of a 3.2 GMAC/s peak (64 PEs × 50 MHz), or about 0.79 GMAC/s per W.

### 7.6 Second configuration: 32 PEs vs 64 PEs (both without DDR2)

| | 64 PEs (8 × 8) | 32 PEs (4 × 8) |
|---|---|---|
| Accuracy | 57 % / 85 % | identical (same arithmetic) |
| Slice LUTs | 47,254 (74.5 %, post-synthesis) | 26,717 (42.1 %) |
| Flip-flops / DSP / BRAM | 31,754 / 83 / 35.5 | 16,385 / 43 / 20 |
| WNS at 50 MHz | +0.267 ns | +1.275 ns |
| Power (vectorless) | 0.513 W | 0.402 W |
| Stride-4 test layer | 5,991 cycles = 0.120 ms | 11,075 cycles = 0.222 ms |
| Energy for that layer | **61.6 µJ** | 89.0 µJ |

Halving the array saves 43 % of LUTs and 22 % of power, but the layer takes 1.85 times as long, so **energy per layer rises by 45 %**. Fixed costs (MMCM, static power, link and buffers) do not shrink with the array, so the larger array is the more energy-efficient one.

### 7.7 Does the main claim of Eyeriss hold on this FPGA?

Mostly yes. Eyeriss claims that data movement, above all off-chip DRAM access, dominates energy, and that RS reuse reduces it. On our board the DDR2 interface alone draws about 0.88 W of the 1.43 W (more than 60 %) while moving only the weights, and the PE array draws under 0.15 W. So every access kept on chip by RS reuse saves far more than any change inside the array. The savings inside the array are weaker on an FPGA than on the ASIC: the scratchpads are LUT RAM rather than small SRAMs, and fixed costs such as the MMCMs and static power do not scale with reuse.

<div class="pb"></div>

## 8. Eyeriss vs our design

| | **Eyeriss (JSSC 2017 / ISSCC 2016)** | **Ours (ELCT918, Nexys 4 DDR)** |
|---|---|---|
| Implementation | Custom ASIC, 65 nm CMOS | FPGA, Artix-7 xc7a100t (28 nm) |
| PE array | 168 PEs (12 × 14) | 64 PEs (8 × 8) |
| Dataflow | Row stationary | Row stationary, flexible mapping |
| PE scratchpads | ifmap 12 × 16 b, filter 224 × 16 b, psum 24 × 16 b (SRAM + registers) | Same capacities (Lab 5 PE, p ≤ 24), in LUT RAM |
| Precision | 16-bit fixed point | 16-bit fixed point (same as Eyeriss): 16-bit weights and activations, 32-bit product, 16-bit PE psum, 20-bit column accumulator |
| Psum accumulation | Passed PE to PE up a column | Column adder tree (8 × 16 b → 19 b) + 20-bit wrapping accumulator |
| On-chip buffer | 108 kB global buffer | Three 4,096-word buffers (ifmap and weights copied 8 times for bandwidth; 20-bit output) |
| On-chip network | Multicast NoC with row/column ID tags, plus local PE-to-PE links | Fixed wiring: one buffer port per array row, filter broadcast along rows, adder tree per column |
| Stride > 1 | Supported directly: the PE slides its window by U and the NoC multicasts the matching ifmap rows | Polyphase decomposition (4 stride-1 phases) |
| Zeros | Zero-data gating (−45 % PE power) and RLC compression to DRAM | No compression; gating is the subject of our Task 6 proposal |
| Off-chip memory | DRAM over a 64-bit link (60 MHz link clock) | DDR2 through the Lab 7 MIG (16-bit, 300 MHz), one word per access; weights only |
| Host interface | 64-bit asynchronous link, integrated with Caffe | 100 Mb/s Ethernet (data) + 921,600-baud UART (commands) |
| Core clock | 200 MHz | 50 MHz |
| Peak throughput | 33.6 GMAC/s | 3.2 GMAC/s |
| AlexNet conv1–5 | 34.7 frames/s (batch 4), 23.1 GMAC/s | 1.72 frames/s of engine time (batch 1), 1.13 GMAC/s |
| Power | 278 mW (measured) | 1.432 W (Vivado estimate), about 0.88 W in DDR2 |
| Energy efficiency | 83.1 GMAC/s per W, ≈ 8 mJ per frame | ≈ 0.79 GMAC/s per W, ≈ 0.83 J per frame |

**Discussion.**

1. **The core idea carries over.** We use the same RS primitive, scratchpad sizes and reuse pattern, and the design is bit-exact on real AlexNet layers. Our three changes (the column adder tree, the wrapping 20-bit accumulators and the polyphase stride) let us keep the Lab 5 PE unchanged.
2. **The efficiency gap is about 100 times, and most of it comes from the platform, not the dataflow.** An FPGA is typically an order of magnitude less energy-efficient than an ASIC for the same logic. On top of that, our clock is 4 times slower, we run batch 1 instead of 4, and the DDR2 interface alone draws about 0.88 W.
3. **The comparison supports the paper's main claim:** off-chip memory dominates our power budget.
4. **On an FPGA, the array's size matters more than its gating.** Our 32- vs 64-PE experiment shows that the larger array, which finishes sooner, uses less energy. This motivates Task 6.

<div class="pb"></div>

## 9. Task 6: application proposal and first evidence

**Proposal: zero gating vs array density for battery-powered edge vision, built on our accelerator.**

**The application.** A camera node powered by a battery or a small solar panel, for example a farm or wildlife sensor, that classifies what it sees with AlexNet-style convolution layers. Speed is not critical; the binding limit is **energy per image**.

**Why our accelerator suits it.** We already have every piece the study needs, working and measured on the board:

- a 64-PE row-stationary array built from the Lab 5 PE, which has a zero-gating input (`cfg_gate_en`): when an ifmap value is zero, its zero flag stops the filter scratchpad read, holds the multiplier inputs and skips the psum write;
- a `ROWS` parameter that builds the same design with 32 or 64 PEs;
- all five AlexNet conv layers bit-exact on the board with DDR2, with a measured cost of **581 ms and about 0.83 J per image** at 1.432 W;
- the bit-exact Python model, which gives the real activations of 100 ImageNet images.

**What we would change.** Turn gating on and off in our 64-PE engine, sweep the array size with `ROWS`, and measure energy per image for each case with real switching activity.

**First evidence from our final design.**

| Evidence (from this project) | Result | What it tells us |
|---|---|---|
| Zeros in the real layer inputs (bit-exact model, 100 images) | conv2 20.5 %, conv3 48.6 %, conv4 82.6 %, conv5 79.3 % zeros; **46.2 %** of all 655.6 M MACs have a zero input | Gating could skip almost half of the multiplies |
| Power by block (final build, Vivado) | 64 PEs 0.205 W (14 %), DDR2 interface 0.920 W (64 %), total 1.432 W | The PEs are a small part of the total power |
| Upper bound of gating on the whole system | 0.46 × 0.205 W ≈ 0.09 W, about **6–7 %** of the total (≈ 0.05 J of 0.83 J per image) | On the full system, gating alone saves little |
| 32 vs 64 PEs (same layer, 50 MHz, no DDR2) | 11,075 cycles × 0.402 W = **89.0 µJ** vs 5,991 cycles × 0.513 W = **61.6 µJ** | More PEs finish sooner and use **30 % less energy** |

**Hypothesis.** On an FPGA, per-PE gating gives every PE its own clock-enable control set. Flip-flops of different control sets cannot share a slice, so gating limits how many PEs fit (in Lab 7, 104 PEs failed on slice packing with 3,227 control sets while DSP use was only 53 %). Our evidence shows that most of the power is paid for the whole time the system runs (DDR2, clocks, static), so **finishing sooner with more PEs saves more energy than gating zeros**, at least above some array size N.

**Planned experiment.** (1) Simulate real AlexNet layers and save a SAIF activity file. (2) Run Vivado power with gating on and off. (3) Repeat for 16, 32, 64 and the largest array that fits. (4) Plot energy per image against array size for both cases and find the crossover N. The vectorless estimates above are low-confidence, so the SAIF run is the key step.

**What would make it publishable.** A measured crossover N, explained by control sets and the split between always-paid and switching power, gives FPGA designers a simple rule: gate below N PEs, add PEs above N. Our real board results and the measured zero statistics make it a complete case study.

![Figure 24](figures/lab7_pe_sweep.png)

*Figure 24. Lab 7 sweep of the Eyeriss PE array on the xc7a100t: utilization of each resource and WNS at 100 MHz against the number of PEs.*

## 10. Lessons, limitations and future work

**Lessons.**

- **Model the hardware order, not just the math.** A float-style reference hid PE psum wraps that changed 693 outputs. The RTL became bit-exact only once the reference wrapped exactly where the hardware does.
- **Truncation bias adds up.** A 0.5-LSB rounding error per MAC cost 7 to 16 dB of SQNR per layer, and a bias correction recovered it.
- **Polyphase keeps the PE simple.** Stride 4 became four stride-1 jobs, 3.4 times faster than a direct sweep.
- **Lockstep beats a psum chain here.** A PE with data-independent timing let a column adder tree replace PE-to-PE psum passing without changing the PE.

**Limitations.** The clock is 50 MHz (the RMII clock), not the planned 100 MHz. DDR2 is accessed one word at a time and holds only the weights, so every input tile still crosses Ethernet. Results return over UART. Loads are not overlapped with compute. The power figures are vectorless estimates.

**Future work, in order of value.**

1. 8-word DDR2 bursts, with feature maps also kept in DDR2, so the PC only sends the image.
2. Larger tiles and double buffering, to get back toward the 18.8 M-cycle untiled count.
3. A separate 100 MHz engine clock, with a clock-domain crossing to the 50 MHz link.
4. The Task 6 gating experiment with SAIF-based power.
5. The FC layers on the FPGA as 1 × 1 convolutions (bonus).

## 11. Repository

**Repository:** [github.com/Mohameedamr/ELCT918](https://github.com/Mohameedamr/ELCT918), folder `project/`.

| Folder | Contents |
|---|---|
| `elct918_task1` | Task 1: quantization, calibration, bit-accurate reference, accuracy and SQNR scripts |
| `elct918_day2` | Task 2: architecture plan, `mapping_plan.py`, `check_hw_order.py` |
| `pe_p24_check` | Lab 5 PE checked at p = 24 |
| `elct918_day3` | `conv_layer_engine.v`, `maxpool_engine.v`, `tb_conv_layer.v`, `run_layer.bat` |
| `level_b` | Ethernet/UART link, DDR2 mover, `accel_link_top`, testbenches, host scripts, constraints |
| `report` | This report, Vivado reports (utilization, timing, power), screenshots, figures |
| `presentation` | Slides and animated figures |

<div class="pb"></div>

## Appendix: the project explained with one small example

**The idea in one sentence.** A convolution is many small "multiply and add" steps, and our chip does 64 of them at the same time while reading each number from memory as few times as possible.

**A tiny example.** Take a filter row **[1, 2, 1]** and an image row **[3, 1, 4, 1, 5, 9, 2]**:

- Position 1: 1·3 + 2·1 + 1·4 = **9**
- Position 2: 1·1 + 2·4 + 1·1 = **10**
- Position 3: 1·4 + 2·1 + 1·5 = **11**
- …giving [9, 10, 11, 20, 25].

This is exactly what one PE does (Fig. 1). The filter [1, 2, 1] is loaded once and stays in the PE ("row stationary") while the image values flow past it.

**From rows to a picture.** A 3 × 3 filter has 3 rows. Three PEs each do one row's 1-D convolution, and their results are added in their column to give one output row (Fig. 2). With 8 columns we compute 8 output rows at once, and with 8 rows of PEs, 8 filter rows work at once: 8 × 8 = 64 PEs.

**Why 20 bits?** Adding thousands of products such as 120 × 100 = 12,000 overflows a 16-bit number (maximum 32,767) after only a few additions. A 20-bit accumulator holds about ±524,000, and with the per-layer shift it never overflowed in our tests.

**How we know it is right.** We compared every number the board produced with the Python model. All 2,424,960 of them matched exactly.
