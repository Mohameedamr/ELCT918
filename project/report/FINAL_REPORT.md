# An Eyeriss-Style Row-Stationary CNN Accelerator on the Nexys 4 DDR

**ELCT918 Final Project Report** · German University in Cairo · 19 December 2026

**Team 1:** Mohamed Amr, Amr Walid Elkamash  
**Supervision:** Dr. Eman Azab, Eng. Nour ElShahawy  
**Reference paper:** Y.-H. Chen, T. Krishna, J. Emer, V. Sze, "Eyeriss: An Energy-Efficient Reconfigurable Accelerator for Deep Convolutional Neural Networks," *IEEE JSSC* 52(1), 2017 (ISSCC 2016).  
**Repository:** [github.com/Mohameedamr/ELCT918](https://github.com/Mohameedamr/ELCT918), folder `project/`

---

## Abstract

We built a 64-PE (8 × 8) row-stationary convolution accelerator, in the style of Eyeriss, from our unchanged Lab 5 processing element. It runs all five AlexNet convolution layers on a Digilent Nexys 4 DDR board (Artix-7 xc7a100t) at 50 MHz. AlexNet weights are stored in the board's DDR2 memory. Input tiles arrive from the PC over 100 Mb/s Ethernet, and commands and results travel over UART. On the real board, every output of conv1 to conv5 matched our bit-accurate Python model for 5 ImageNet images: **0 mismatches in 2,424,960 outputs**. One image takes **29.1 M engine cycles (581.3 ms at 50 MHz)**, and the final build uses **49,218 LUTs (78 %), 83 DSPs and 37.5 BRAM tiles**. It meets timing with **+0.188 ns of slack** and draws an estimated **1.432 W**, which is **about 0.83 J per image**. The 8-bit model reaches **57 % top-1 and 85 % top-5** on 100 ImageNet validation images, compared with 59 % and 86 % in floating point.

### Key results at a glance

| Metric | Result |
|---|---|
| Array | 8 × 8 = 64 Lab 5 PEs, row-stationary, 20-bit column accumulators |
| Board | Nexys 4 DDR, xc7a100tcsg324-1, 50 MHz |
| Correctness on board | conv1–conv5, 5 images, 0 of 2,424,960 outputs wrong (bit-exact) |
| Latency | 29,063,256 cycles per image = 581.3 ms at 50 MHz |
| Resources (final, routed) | 49,218 LUTs (77.6 %), 34,703 FFs, 37.5 BRAM, 83 DSP48E1 |
| Timing | WNS +0.188 ns, WHS +0.046 ns, all constraints met (Fmax about 50.5 MHz) |
| Power (Vivado, vectorless) | 1.432 W (1.321 W dynamic, 0.111 W static) |
| Energy per image | 1.432 W × 0.581 s ≈ 0.83 J |
| Accuracy (100 ImageNet images) | quantized 57 % / 85 %, float 59 % / 86 % (top-1 / top-5) |
| Layer SQNR (conv1…conv5) | 50.9 / 21.9 / 19.8 / 17.6 / 17.0 dB |

---

## 1. Project goal and levels reached

The brief asks for an Eyeriss-like accelerator built from the course labs, graded in four levels. We reached Levels A, B and C in full. For Level D, everything is complete except classifying all 100 images on the board itself (section 6.6 explains why the result is already known).

| Level | Requirement (brief) | Status | Evidence |
|---|---|---|---|
| A (40 %) | Task 1 model and all conv layers bit-exact in simulation | Done | Verilator: 5 images × 5 layers, 25/25 bit-exact. Vivado xsim: real conv3, 0 of 64,896 mismatches |
| B (20 %) | Full system with control unit, DDR2 and host link, bit-exact in simulation | Done | `tb_accel_link`: LINK PASS for 3 synthetic layers, with and without DDR2 |
| C (15 %) | Real layers bit-exact on the board, at least 5 images | Done | Board: conv1–conv5 on 5 ImageNet images, 0 mismatches (17 Dec) |
| D (15 %) | 100-image accuracy and hardware evaluation | Done except the 100-image board run | Resources, timing, power, latency and energy for 3 builds, plus a 32-PE configuration |

---

## 2. Background: what Eyeriss does

A convolution layer multiplies the same weights by many input pixels and adds many products into each output. The arithmetic is cheap. Moving the data is expensive: in the Eyeriss paper, a DRAM access costs far more energy than a multiply-accumulate (MAC). Eyeriss therefore keeps data in small scratchpads inside each processing element (PE) and reuses it as much as possible. Its **row-stationary (RS)** dataflow does this.

**The primitive.** One PE runs a 1-D convolution: one filter row stays in the PE ("stationary"), one input-feature-map (ifmap) row streams past it, and a row of partial sums (psums) comes out.

![One PE computes a 1-D convolution](figures/gif1_pe_1d_conv.gif)

*Figure 1. Inside one PE. The filter row [1, 2, 1] stays in the PE while the ifmap row streams through. Each position gives one partial sum.*

**The array.** A 2-D convolution is a sum of 1-D convolutions. Eyeriss places them on a 2-D PE array so that all three data types are reused:

- **Filter rows** are reused horizontally: every PE in an array row holds the same filter row.
- **Ifmap rows** are reused diagonally: ifmap row *i + j* goes to PE (*i*, *j*), so one ifmap row feeds several PEs.
- **Partial sums** are reused vertically: the PEs in one column add their psums to form one output row.

![Row-stationary dataflow on a 3 × 3 array](figures/gif2_row_stationary.gif)

*Figure 2. Row-stationary dataflow on a 3 × 3 example (filter 3 rows, ifmap 5 rows, output 3 rows). The last frame shows our variant: a column adder tree instead of PE-to-PE psum passing.*

---

## 3. Our architecture

### 3.1 System overview

![Block diagram](figures/block_diagram.png)

*Figure 3. `accel_link_top` on the Nexys 4 DDR. Data arrives over Ethernet, commands over UART, and the weights live in DDR2. All of our logic runs at 50 MHz.*

| Block | Source | Role |
|---|---|---|
| `conv_layer_engine` | ours (Day 3) | 64 Lab 5 PEs in lockstep, plus a layer controller (ASSIGN → LOAD → RUN → POST) |
| Lab 5 PE | Lab 5, unchanged | 8-bit × 8-bit MAC; filter spad 224 words, psum spad 24 words; up to p = 24 filters per PE |
| Column adder trees | ours | 8 × 16 b → 19 b per column, into a 20-bit wrapping accumulator |
| ifmap / weight buffers | ours | 4,096 × 16 b each, copied 8 times so the 8 array rows can read 8 addresses per clock |
| Output buffer | ours | 4,096 × 20 b raw sums. ReLU, `>> out_shift` and 16-bit saturation are applied on read |
| `RMII`, `crc32_eth`, `udp_rx` | Lab 6, unchanged | 100 Mb/s Ethernet receiver, UDP port 5005 |
| `eth_loader` | ours | CRC-safe packet FIFO: a packet is committed only after its CRC passes |
| `ddr_if`, `ram2ddr`, MIG | Lab 7 (one parameter changed) | DDR2 at 300 MHz, 150 MHz user clock |
| `ddr_mover` | ours | Writes Ethernet weight packets into DDR2; the `D` command copies DDR2 blocks into the weight buffer |
| `uart_rx`, `uart_tx`, `cmd_unit` | ours (no Lab 8 RTL was given) | 921,600-baud command interface: the accelerator's instruction set |

All of our modules use a synchronous active-low reset (`rst_n`), as the brief requires. The reused Lab 6 modules keep their active-high reset, driven by `~rst_n`.

### 3.2 Mapping AlexNet onto the 8 × 8 array

We use **flexible row-stationary** mapping:

- **Array row *i*** holds one *row unit*, a pair (channel *c*, filter row *r*), or (*c*, *r*, phase) for conv1. Its filter rows are broadcast across the whole array row. This is the filter reuse of RS.
- **Array column *j*** computes output row *e₀ + j*. Its 8 PEs hold 8 different row units for the same output row.
- **A column adder tree** sums the 8 PE outputs into one 20-bit accumulator per column. The Lab 5 PE has no psum input, so this tree replaces the paper's PE-to-PE psum chain. Because the Lab 5 PE's cycle count does not depend on the data, all 64 PEs start and finish together and the columns stay in lockstep.
- **The 20-bit accumulator wraps modulo 2²⁰**, so any 8 row units can share a column, in any order. Array rows stay busy even when the filter has only R = 3 or 5 rows.
- **p filters per PE** are chosen per layer for the fewest cycles, with p · S ≤ 224 (filter spad) and p ≤ 24 (psum spad).

One PE job takes S + E·(S·p + p + 2) cycles (from Lab 5).

| Layer | C → M | R × S, stride | E | p | Row units | Planned cycles | PE use | ms at 100 MHz |
|---|---|---|---|---|---|---|---|---|
| conv1 | 3 → 64 | 11 × 11, stride 4 (polyphase S = 3) | 55 | 16 | 132 | 1,735,836 | 63.3 % | 17.4 |
| conv2 | 64 → 192 | 5 × 5 | 27 | 24 | 320 | 5,128,960 | 68.2 % | 51.3 |
| conv3 | 192 → 384 | 3 × 3 | 13 | 24 | 576 | 3,108,096 | 56.4 % | 31.1 |
| conv4 | 384 → 256 | 3 × 3 | 13 | 16 | 1,152 | 4,188,672 | 55.8 % | 41.9 |
| conv5 | 256 → 256 | 3 × 3 | 13 | 16 | 768 | 2,792,448 | 55.8 % | 27.9 |
| **Total** | | | | | | **16,954,012** | **60.4 %** | **169.5** |

### 3.3 Stride 4 without changing the PE: polyphase decomposition

The Lab 5 PE only supports stride 1, but conv1 has stride 4. We split each 11-tap filter row into 4 phases by tap index modulo 4. Each phase is a 3-tap, stride-1 convolution over every 4th ifmap column. The 12th tap is an exact zero. The four phase results add into the same accumulator, so the result is exactly the stride-4 convolution. A direct S = 11 sweep would need 5.93 M cycles at 18.5 % PE use. Polyphase needs 1.74 M cycles at 63.3 %, which is 3.4 times fewer. (Eyeriss solves stride differently: its NoC skips rows when it delivers ifmaps.)

![Polyphase split of a stride-4 filter row](figures/gif4_polyphase_stride4.gif)

*Figure 4. Polyphase decomposition turns one stride-4, 11-tap filter row into four stride-1, 3-tap row units.*

### 3.4 Why the accumulators are 20 bits wide

Our Day 1 bit-accurate model showed that 16-bit accumulation across PEs collapses AlexNet accuracy, because the sums of up to thousands of 16-bit products overflow. With **16-bit PE psums → 19-bit adder tree → 20-bit wrapping accumulator**, and a calibrated right shift per layer, there were **0 accumulator overflows** over 100 images. The Python reference follows the hardware's exact order of operations, including where each wrap happens. This is why the RTL can be bit-exact.

### 3.5 Host link: Ethernet for data, UART for commands

- **Data (PC → FPGA):** the PC broadcasts UDP to port 5005 from 192.168.10.1, so no ARP is needed. Each payload (up to 1,472 bytes) starts with an 8-byte header: magic byte 0xE9, buffer id (ifmap, weights, bias or DDR2), a 16-bit sequence number and a 24-bit word address. Measured: 9 packets of 11,678 B in 2.1 ms, 0 CRC errors.
- **Fixing a Lab 6 problem:** `udp_rx` streams the payload out before the CRC is known, so a corrupted packet would overwrite good data. Our `eth_loader` writes each payload into a FIFO *tentatively* and moves the commit pointer only on `pkt_good`. The testbench injects a packet with a flipped bit and checks that it is rejected and then resent.
- **Commands (UART, 921,600 baud 8N1):** a small coarse-grained instruction set. One instruction does a large job, like the command queue of a GPU or TPU.

| Opcode | Operands | Does |
|---|---|---|
| `P` | – | ping, replies "E918" |
| `S` | – | 25-byte status: busy/done, packet and error counters, checksum, cycle counter, DDR2 state |
| `Z` | – | clear counters |
| `C` | index, 16-bit value | write one of 16 layer-configuration registers (C, M, R, U, phases, pad, H, E, p, Su, L, shift, out_shift, pool, Eo, continue) |
| `R` | – | run the configured layer call |
| `M` | buffer, 24-bit address, 16-bit count | read a buffer back (outputs are post-processed) |
| `D` | destination, 24-bit DDR2 address, 16-bit count | copy words from DDR2 into the ifmap or weight buffer |

The host script `tiler.py` acts as the compiler. It turns each AlexNet layer into a program of `C`, `D`, `R` and `M` instructions: **1,752 runs per image**.

### 3.6 DDR2 and tiling

No AlexNet layer fits in the 4,096-word buffers (conv3 alone has 663,552 weights), so all 2,468,544 weight words (4.9 MB) are written into DDR2 once, in 4.9 s with no resends. Each layer is then split into calls of (channel chunk × filter chunk × output tile). For every call, the PC sends the input tile over Ethernet, the `D` command copies that call's weights from DDR2, `R` runs the array, and channel chunks of the same tile add into the 20-bit accumulator (config bit *continue*). Since the sum wraps modulo 2²⁰, the tiled result is still bit-exact.

![How one image flows through the system](figures/gif3_system_flow.gif)

*Figure 5. The flow for one image: weights go to DDR2 once; then, for each call, the PC sends the ifmap tile, `D` copies the weights, `C`/`R` configure and run the array, and `M` reads the results back over UART.*

---

## 4. Task 1: quantized model and accuracy

The model is torchvision AlexNet, evaluated on 100 ImageNet validation images. Activations and weights are 8-bit, products are 16-bit in the PE, and sums accumulate in 20 bits.

| Version | Top-1 | Top-5 | Accumulator overflows |
|---|---|---|---|
| Floating point | 59 % | 86 % | – |
| 8-bit, first calibration | 59 % | 84 % | 0 |
| **8-bit, final (hardware-ordered, bias-corrected)** | **57 %** | **85 %** | **0** |

The 2-point top-1 drop is 2 images out of 100. With n = 100 the standard error of a top-1 score is about 5 points, so the drop is inside the noise, and top-5 moved the other way.

**Two problems we found and fixed:**

1. **PE psum wrap (Day 2).** The first calibration let the PE's 16-bit psum wrap inside a row for conv2–conv5. Calibration now raises the shift until no row-unit partial sum exceeds 16 bits.
2. **Truncation bias (Day 3).** Every right shift rounds down, which loses about 0.5 LSB on average. Over thousands of MACs this became an offset of −180 to −571 LSB per output. A per-channel correction folded into the bias recovered 7 to 16 dB of SQNR per layer.

| Layer | Shift | Out shift | Bias corr. (LSB) | SQNR before (dB) | SQNR after (dB) | Max PE psum (limit 32,767) |
|---|---|---|---|---|---|---|
| conv1 | 15 | 2 | +180 | 35.1 | **50.9** | 21,711 |
| conv2 | 15 | 0 | +583 | 11.4 | **21.9** | 26,378 |
| conv3 | 15 | 0 | +393 | 12.5 | **19.8** | 33,848 (2 wraps in 100 images, reproduced by the reference) |
| conv4 | 14 | 0 | +273 | 9.6 | **17.6** | 28,065 |
| conv5 | 14 | 0 | +204 | 9.2 | **17.0** | 29,762 |

---

## 5. Verification: from simulation to the board

Every test compares every output word with the hardware-ordered Python reference.

### 5.1 Level A: RTL simulation

- **Verilator, real AlexNet, 5 images × 5 layers: 25/25 bit-exact.** The cycle count is identical for every image because the PE's timing does not depend on the data.
- **Vivado xsim, real conv3** (image ILSVRC2012_val_00000001): **0 mismatches of 64,896 outputs**, 3,328,513 cycles, exactly the Verilator count.
- **Vivado xsim, synthetic conv1-style layer** (C = 3, M = 8, R = 11, stride 4): 0 of 392 conv outputs and 0 of 72 pooled outputs wrong.

![xsim pass](figures/xsim_stride4_pass.png)

*Figure 6. Vivado xsim 2020.1: the stride-4 layer passes bit-exact.*

| Layer | Conv cycles | Pool cycles | Outputs checked per image |
|---|---|---|---|
| conv1 | 2,149,673 | 513,217 | 193,600 |
| conv2 | 5,552,129 | 356,929 | 139,968 |
| conv3 | 3,328,513 | – | 64,896 |
| conv4 | 4,633,601 | – | 43,264 |
| conv5 | 3,106,817 | 101,377 | 43,264 |
| **Total** | **18,770,733** | **971,523** | **484,992** |

### 5.2 Level B: the whole link in simulation

`tb_accel_link.v` plays both the PC and the Ethernet PHY. It sends an ARP frame, a frame for another port, and one packet with a flipped bit that must be rejected and resent. Then it checks every counter, reads the weights back, runs the layer and compares all outputs.

| Synthetic layer | Data packets | CRC errors rejected | Engine cycles | Outputs read over UART | Result |
|---|---|---|---|---|---|
| stride 4 (conv1-style) | 9 | 1 | 5,991 | 392 | LINK PASS |
| stride 1 | 5 | 1 | 11,929 | 3,380 | LINK PASS |
| 5 × 5, p = 24 (conv2-style) | 6 | 1 | 14,689 | 2,904 | LINK PASS |

The DDR2 path was also simulated with an asynchronous 150 MHz MIG model, and a tiled real conv3 gave 0 mismatches.

### 5.3 Level C: on the real board

**First hardware result (17 Dec):** one synthetic stride-4 layer, PC → Ethernet → 64-PE array → UART → PC. It was bit-exact, in exactly the simulated cycle count (5,991 cycles = 0.120 ms).

![Board run of the stride-4 layer](figures/board_run_stride4.png)

*Figure 7. `host_run.py` on the board: 9 packets, 0 CRC errors, checksum match, 392 outputs bit-exact.*

**Real AlexNet, all five layers, weights in DDR2 (17 Dec):** `board_run.py --images 5 --ddr`.

![AlexNet board run, start](figures/board_run_alexnet_start.png)

![AlexNet board run, BOARD PASS](figures/board_run_alexnet_pass.png)

*Figure 8. All conv1–conv5 weights written to DDR2 once (4.9 MB in 4.9 s), then 5 images, every layer 0 mismatches: BOARD PASS.*

| Layer | Calls | Engine cycles | ms at 50 MHz | Mismatches per image |
|---|---|---|---|---|
| conv1 | 192 | 3,148,992 | 63.0 | 0 of 193,600 |
| conv2 | 792 | 11,728,728 | 234.6 | 0 of 139,968 |
| conv3 | 176 | 4,262,768 | 85.3 | 0 of 64,896 |
| conv4 | 352 | 5,943,008 | 118.9 | 0 of 43,264 |
| conv5 | 240 | 3,979,760 | 79.6 | 0 of 43,264 |
| **Total** | **1,752** | **29,063,256** | **581.3** | **0 of 484,992** |

<p align="center"><img src="figures/board_photo_pass.jpg" width="45%"> <img src="figures/board_photo_ddr_run.jpg" width="50%"></p>

*Figure 9. The Nexys 4 DDR running `accel_link_top`. Status LEDs: clock locked (LD15), PHY out of reset (LD14), packet toggle (LD11), layer done (LD3); the CRC-error LED (LD13) stays off.*

---

## 6. Evaluation (Level D)

All numbers are from Vivado 2020.1 on xc7a100tcsg324-1. Power figures are vectorless estimates (confidence: low).

### 6.1 Resources and timing

| Metric | 64 PEs, no DDR2 | 32 PEs, no DDR2 | **64 PEs + DDR2 (final, 18 Dec)** |
|---|---|---|---|
| Slice LUTs (of 63,400) | 47,254 (74.5 %, synth.) | 26,717 (42.1 %) | **49,218 (77.6 %)** |
| – of which distributed RAM (PE spads) | 13,696 | 9,432 | 14,052 |
| Flip-flops (of 126,800) | 31,754 | 16,385 | **34,703 (27.4 %)** |
| Block RAM tiles (of 135) | 35.5 | 20 | **37.5 (27.8 %)** |
| DSP48E1 (of 240) | 83 | 43 | **83 (34.6 %)** |
| WNS at 20 ns | +0.267 ns | +1.275 ns | **+0.188 ns** (WHS +0.046 ns) |
| Fmax ≈ 1 / (20 ns − WNS) | 50.7 MHz | 53.4 MHz | **50.5 MHz** |
| On-chip power | 0.513 W | 0.402 W | **1.432 W** |

![Vivado design runs](figures/vivado_design_runs.png)

*Figure 10. Vivado Design Runs for the first 64-PE + DDR2 build (17 Dec, WNS +0.035 ns). The final 18 Dec build, after the switch to a synchronous `rst_n`, improved this to +0.188 ns; its reports are `final_util.rpt`, `final_timing.rpt` and `final_power.rpt`.*

The PE scratchpads are the largest single consumer of LUTs: they are built as distributed LUT RAM (14,052 LUTs), where the Eyeriss ASIC uses small SRAMs and registers.

### 6.2 Power

![Power breakdown](figures/chart_power_breakdown.png)

*Figure 11. Final build, 1.432 W total. The DDR2 interface (I/O pins at 300 MHz, the MIG's PLL and PHASERs, plus part of the MMCM power) costs about 0.88 W. The PE array's logic, DSPs and BRAM draw under 0.15 W together.*

![Vivado power report](figures/vivado_power_final.png)

*Figure 12. Vivado Report Power for the final build: 1.432 W total, 1.321 W dynamic, 0.111 W static, junction 31.5 °C.*

### 6.3 Latency: plan vs simulation vs board

![Latency per layer](figures/chart_latency_per_layer.png)

*Figure 13. Per-layer latency at 50 MHz: Task 2 plan (339 ms), untiled RTL simulation (375 ms), and the tiled board run with DDR2 (581 ms).*

| | Cycles per image | At 100 MHz | At 50 MHz (board) |
|---|---|---|---|
| Task 2 plan (PE compute only) | 16,954,012 | 169.5 ms | 339.1 ms |
| Measured, conv (untiled simulation) | 18,770,733 | 187.7 ms | 375.4 ms |
| Measured, conv + pooling (untiled) | 19,742,256 | 197.4 ms | 394.8 ms |
| **Board, tiled calls (DDR2 build)** | **29,063,256** | 290.6 ms | **581.3 ms** |

- The untiled simulation is 11 % above the plan. Filter and ifmap loading and post-processing are not yet overlapped with compute; double buffering would close most of this gap.
- Tiling adds 55 % on the board. Small output tiles leave PEs idle, and every call reloads its buffers. conv2 is the worst case (9 × 9 tiles, 2.1 times its untiled time).
- The wall-clock time is about 168 s per image, because each of the 1,752 calls waits for Ethernet and UART round trips from Python. The FPGA itself is busy for only 0.58 s of that.

### 6.4 Energy

- **Final design: 1.432 W × 0.581 s ≈ 0.83 J per image** (conv1–conv5, engine time).
- Without DDR2, if all data fitted on chip: 0.513 W × 0.395 s ≈ 0.20 J. DDR2 power and tiling overhead account for the difference.
- Throughput: AlexNet (torchvision) conv1–conv5 is 655.6 M MACs, so we achieve 655.6 M / 0.581 s ≈ **1.13 GMAC/s** of a 3.2 GMAC/s peak (64 PEs × 50 MHz), and about **0.79 GMAC/s per W**.

### 6.5 A second configuration: 32 PEs vs 64 PEs

On the stride-4 test layer, 32 PEs use 0.402 W × 0.222 ms = 89.0 µJ, while 64 PEs use 0.513 W × 0.120 ms = 61.6 µJ. Halving the array saves 43 % of LUTs, 48 % of flip-flops and DSPs and 22 % of power, but the layer takes 1.85 times longer, so **the energy per layer rises by 45 %**. The fixed costs (MMCM, static power, link and buffers) do not shrink with the array, so the larger array is the more energy-efficient one.

### 6.6 Accuracy on the board

The board runs the same integer arithmetic as the quantized model and matched it bit for bit on every output of all five layers for 5 images. Its accuracy is therefore the quantized model's **57 % top-1 / 85 % top-5**. The script `board_run.py --classify` can repeat this on the board for all 100 images. At about 2.8 minutes per image over the PC link, that takes about 4.7 hours, and a design that is already bit-exact cannot give a different answer.

---

## 7. Eyeriss vs our design

| | **Eyeriss (JSSC 2017 / ISSCC 2016)** | **Ours (ELCT918, Nexys 4 DDR)** |
|---|---|---|
| Implementation | Custom ASIC, 65 nm CMOS | FPGA, Artix-7 xc7a100t (28 nm) |
| PE array | 168 PEs (12 × 14) | 64 PEs (8 × 8) |
| Dataflow | Row stationary | Row stationary (flexible mapping) |
| PE scratchpads | ifmap 12 × 16 b, filter 224 × 16 b, psum 24 × 16 b (SRAM + registers) | Same capacities (Lab 5 PE, p ≤ 24), built as LUT RAM |
| Data precision | 16-bit fixed point | 8-bit weights and activations, 16-bit PE psum, 20-bit accumulator |
| Psum accumulation | Psums passed PE to PE up a column | Column adder tree (8 × 16 b → 19 b) + 20-bit wrapping accumulator |
| On-chip buffer | 108 kB global buffer (GLB) | 3 buffers of 4,096 words (ifmap and weights copied 8 ×; output 20 b) |
| On-chip network | Custom NoC: multicast GIN with row/column ID tags, GON, local PE-to-PE links | Fixed wiring: one buffer port per array row, filter broadcast along rows, adder tree per column |
| Stride > 1 | NoC skips ifmap rows | Polyphase decomposition (4 stride-1 phases) |
| Zero handling | Zero data gating (saves 45 % PE power) + RLC compression of fmaps in DRAM | No compression. The Lab 5 PE has a gating option; its FPGA trade-off is our Task 6 proposal |
| Off-chip memory | DRAM over a 64-bit link (60 MHz link clock) | DDR2 via Lab 7 MIG (16-bit, 300 MHz), one word per access; weights only |
| Host interface | 64-bit asynchronous link, integrated with Caffe | 100 Mb/s Ethernet (data) + 921,600-baud UART (commands) |
| Clock | 200 MHz core | 50 MHz |
| Peak throughput | 33.6 GMAC/s | 3.2 GMAC/s |
| AlexNet conv1–5 | 34.7 frames/s (batch 4), 23.1 GMAC/s | 1.72 frames/s of engine time (batch 1), 1.13 GMAC/s |
| Power | 278 mW measured on chip | 1.432 W estimated (vectorless), about 0.88 W of it in the DDR2 interface |
| Energy efficiency | 83.1 GMAC/s per W, ≈ 8 mJ per frame | ≈ 0.79 GMAC/s per W, ≈ 0.83 J per frame |
| DRAM traffic | 0.0029 accesses per MAC (15.4 MB per batch of 4) | 4.9 MB of weights written once; ifmap tiles from the PC per call |

**What the comparison shows.**

1. **The core idea carries over.** Our array uses the same RS primitive, the same scratchpad sizes and the same reuse pattern, and it is bit-exact on real AlexNet layers. The changes we made (column adder tree, wrapping 20-bit accumulators and polyphase stride) let us keep the Lab 5 PE unchanged.
2. **The efficiency gap is about 100 times, and most of it is explained by the platform rather than the dataflow.** An FPGA is typically an order of magnitude less energy-efficient than an ASIC for the same logic. Our clock is 4 times slower, we run batch 1 instead of 4, and the DDR2 interface alone takes about 0.88 W of our 1.43 W.
3. **Our data support the paper's main claim that off-chip memory dominates.** The DDR2 interface uses more than 60 % of the chip power while moving only the weights, one word at a time. Every access that RS reuse keeps on chip avoids that cost.
4. **The FPGA weakens the savings inside the array.** The scratchpads are LUT RAM rather than SRAM, and fixed costs such as the MMCMs and static power do not scale with reuse. Our 32- vs 64-PE experiment shows the consequence: on an FPGA, a larger array that finishes sooner saves more energy than a smaller one.

---

## 8. Lessons, limitations and future work

**Lessons.**

- **Model the hardware order, not just the math.** A float-style reference hid PE psum wraps that changed 693 outputs. Bit-exactness came only once the reference wrapped exactly where the RTL does.
- **Truncation bias adds up.** A 0.5-LSB rounding error per MAC cost 7 to 16 dB of SQNR per layer, and a one-line bias correction recovered it.
- **Polyphase keeps the PE simple.** Stride 4 became four stride-1 problems, with 3.4 times fewer cycles than a direct sweep.
- **Lockstep beats a psum chain here.** A PE with data-independent timing let a column adder tree replace PE-to-PE psum passing without any change to the PE.

**Limitations.** The clock is 50 MHz (the RMII clock), not the planned 100 MHz, and the slack is small (+0.188 ns). DDR2 is accessed one 16-bit word at a time, and only the weights live there; every input tile still crosses Ethernet from the PC. Results return over UART only. Loads are not overlapped with compute. The power numbers are vectorless estimates.

**Future work, in order of value.**

1. 8-word DDR2 bursts, and feature maps kept in DDR2 too, so the PC only sends the image. This removes most of the 168 s wall-clock time.
2. Larger output tiles and double buffering of ifmap and filter loads, to get back toward the 18.8 M-cycle untiled count.
3. A separate 100 MHz engine clock with a clock-domain crossing to the 50 MHz link, plus pipelining of the critical path.
4. The Task 6 experiment (zero gating vs array density) with SAIF-based power from real switching activity.
5. The fully connected layers through the same engine, as 1 × 1 convolutions.

---

## 9. Repository and how to reproduce

| Folder | Contents |
|---|---|
| `elct918_task1` | Task 1: quantization, calibration, bit-accurate reference, accuracy and SQNR scripts |
| `elct918_day2` | Task 2: architecture plan, `mapping_plan.py`, `check_hw_order.py` |
| `pe_p24_check` | Lab 5 PE checked at p = 24 |
| `elct918_day3` | `conv_layer_engine.v`, `maxpool_engine.v`, `tb_conv_layer.v`, `prep_layer_tb.py`, `run_layer.bat` |
| `level_b` | Ethernet/UART link, DDR2 mover, `accel_link_top`, testbenches, host scripts (`host_run.py`, `board_run.py`, `tiler.py`), `add_ddr2.tcl`, constraints |
| `report` | This report, results log, Vivado reports, screenshots, figures and GIFs (`report/figures`, with the Python scripts that draw them) |

- One layer in simulation: `elct918_day3/run_layer.bat`
- Whole link in simulation: `level_b/sim/run_link.bat stride4` (add `ddr` to route weights through DDR2)
- Board: `python board_run.py --com COM4 --images 5 --ddr` in `level_b/python`

---

## Appendix: the project explained with one small example

**The idea in one sentence.** A convolution is many small "multiply and add" steps, and our chip does 64 of them at the same time while reading each number from memory as few times as possible.

**A tiny example.** Take a filter row **[1, 2, 1]** and an image row **[3, 1, 4, 1, 5, 9, 2]**.

- Position 1: 1·3 + 2·1 + 1·4 = **9**
- Position 2: 1·1 + 2·4 + 1·1 = **10**
- Position 3: 1·4 + 2·1 + 1·5 = **11**
- …and so on, giving [9, 10, 11, 20, 25].

That is exactly what **one PE** does (Figure 1). The filter [1, 2, 1] is loaded **once** and stays in the PE ("row stationary"), while the image values flow past it.

**From rows to a picture.** A 3 × 3 filter has 3 rows. To get one output row, three PEs each do one row's 1-D convolution, and their results are **added together** in that column (Figure 2). With 8 columns, 8 output rows are computed at once; with 8 rows of PEs, 8 filter rows work at once. That is our 8 × 8 = 64-PE array.

**Why 20 bits?** If you add thousands of products like 120 × 100 = 12,000, a 16-bit number (maximum 32,767) overflows after only a few additions. A 20-bit accumulator holds about ±524,000, and with a per-layer right shift it never overflowed in our tests.

**How the board gets its data** (Figure 5): the PC sends the weights once over Ethernet into the DDR2 memory. Then, for each small piece of the image, it sends the pixels over Ethernet, tells the board over UART "copy these weights, run", and reads the answers back over UART. We repeat this 1,752 times per image.

**How we know it is right.** For every output number, we compare the board's answer with the Python model. Out of 2,424,960 numbers across five layers and five images, **all 2,424,960 matched exactly**.
