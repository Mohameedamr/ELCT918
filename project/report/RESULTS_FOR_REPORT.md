# ELCT918 Eyeriss project: results log for the report
Team: Mohamed Amr, Amr Walid Elkamash. Board: Nexys 4 DDR (xc7a100t). Network: AlexNet conv1-conv5, 100 ImageNet val images.
Last updated: 18 Dec 2026.

## 1. Task 1: quantized model (Python, bit-accurate)

| Version | Float top-1 / top-5 | 8-bit fixed top-1 / top-5 | Accumulator overflows |
|---|---|---|---|
| Day 1 shifts (before the PE-wrap fix) | 59 / 86 % | 59 / 84 % | 0 |
| Day 3 final (hw-ordered + bias correction) | 59 / 86 % | **57 / 85 %** | 0 |

Final per-layer settings (from task1_prepare_model.py):

| Layer | shift | out_shift | bias correction (LSB) | PE peak psum (limit 32767) |
|---|---|---|---|---|
| conv1 | 15 | 2 | +180 | 20765 |
| conv2 | 15 | 0 | +583 | 21434 |
| conv3 | 15 | 0 | +393 | 17575 |
| conv4 | 14 | 0 | +273 | 17325 |
| conv5 | 14 | 0 | +204 | 29762 |

Final re-run on 18 Dec (`task1_prepare_model.py --refs 100`): float 59.0 / 86.0 %, quantized 57.0 / 85.0 % (drop 2.0 / 1.0 points), 0 accumulator overflows, and golden references (14 tensors per image) regenerated for all 100 images in build\ref. The numbers are identical to the 15 Dec run, so the board-verified layers and these references agree.

Notes for the discussion section:
- The 59 -> 57 % top-1 change is 2 images out of 100. With n = 100, the standard error of a top-1 score is about sqrt(0.58*0.42/100) = 4.9 points, so a 2-point move is well inside noise. Top-5 moved the other way (84 -> 85 %).
- The bias correction is justified by layer SQNR, not by top-1: before it, conv2-conv5 SQNR was only 9-12 dB because each truncation (floor) loses about 0.5 LSB on average, and over thousands of MACs that becomes a large negative offset (mean -180 to -571 LSB per output). Measured on test data: conv1 35 -> 52 dB, conv2 11 -> 22 dB, chained conv5 9.5 -> 16 dB. Real weights, 100 images (layer_sqnr.py, 16 Dec):

| Layer | shift | SQNR before fix (dB) | SQNR after fix (dB) | Gain | PE wraps | max psum | 16b sat |
|---|---|---|---|---|---|---|---|
| conv1 | 15 | 35.1 | 50.9 | +15.8 | 0 | 21711 | 3600 |
| conv2 | 15 | 11.4 | 21.9 | +10.5 | 0 | 26378 | 3 |
| conv3 | 15 | 12.5 | 19.8 | +7.3 | 2 | 33848 | 1 |
| conv4 | 14 | 9.6 | 17.6 | +8.0 | 0 | 28065 | 29 |
| conv5 | 14 | 9.2 | 17.0 | +7.8 | 0 | 29762 | 797 |

The PE wraps in conv3 (2 events over 100 images) are reproduced exactly by the hardware-ordered reference, so they do not break bit-exactness. They cost a little accuracy only.
- Bug found and fixed on Day 2: the Day 1 shift let the PE's 16-bit psum wrap inside a row (conv2-5). calibrate() now raises the shift until no row-unit partial exceeds 16 bits. The reference model is now hardware-ordered (16-bit PE wrap, 19-bit column adder tree, 20-bit wrapping accumulator).

## 2. Task 2: architecture and performance plan

- 8x8 PE array (Lab 5 row-stationary PE, unchanged). Row of the array = one row unit (channel, filter row[, phase]); column = one output row. Column adder tree + 20-bit accumulator per column.
- conv1 stride 4 handled by polyphase decomposition (4 phases, taps phi, phi+4, phi+8; S_u = 3), so the stride-1 PE needs no change.
- p per layer: conv1 16, conv2 24, conv3 24, conv4 16, conv5 16 (p*S <= 224 filter spad). Lab 5 PE checked at p = 24 in Icarus: 6/6 PASS.
- Planned compute: 169.5 ms per image, utilisation 60.4 %. Ideal-packing lower bound: 132 ms at 77.3 %.
- Memory: with the Lab 7 DDR2 path (single-word accesses) the design is memory-bound at about 1 s per image; full 8-word bursts bring it near 128 ms; batching images reuses weights further.

## 3. Day 3: RTL layer engine (Level A)

RTL: conv_layer_engine.v (64 PEs in lockstep, ASSIGN/LOAD/RUN/POST states, ReLU + out_shift + saturation), maxpool_engine.v (3x3, stride 2). Testbench tb_conv_layer.v compares every output with the Python reference.

### 3a. Synthetic test, Vivado xsim 2020.1 on our PC
conv: C=3 M=8 R=11 stride 4 (4 phases) pad 2 H=31 E=7 p=8 Su=3 L=9 shift 12 out_shift 3, pool on.
- conv output: **0 mismatches of 392** (5991 cycles, plan estimate about 4 k)
- max pooling: **0 mismatches of 72** (793 cycles)
- Result: **LAYER PASS (bit-exact)**. Screenshot: report/xsim_stride4_pass.png

### 3b. Real AlexNet layers, 5 images x 5 layers (Verilator, pre-bias-fix build)
**25 / 25 bit-exact.** Cycles per image (same for every image, because the PE is data-independent):

| Layer | Conv cycles | Pool cycles | Time at 100 MHz |
|---|---|---|---|
| conv1 | 2,149,673 | 513,217 | 26.6 ms |
| conv2 | 5,552,129 | 356,929 | 59.1 ms |
| conv3 | 3,328,513 | - | 33.3 ms |
| conv4 | 4,633,601 | - | 46.3 ms |
| conv5 | 3,106,817 | 101,377 | 32.1 ms |
| **Total** | **18,770,733** | **971,523** | **197.4 ms** |

197 ms measured vs 163 ms PE-compute plan: the gap is buffer loading and post-processing that are not yet overlapped with compute (fix: double buffering).

### 3c. Real layer in Vivado xsim on our PC (bias-corrected build, 15 Dec)
conv3, image ILSVRC2012_val_00000001 (C=192 M=384 R=3 E=13 p=24 shift 15):
**0 mismatches of 64,896 outputs, LAYER PASS (bit-exact)**. 3,328,513 cycles (same as Verilator; plan estimate 2,942 k). xsim run time 3 min 16 s.

Level A status: Task 1 done, all 5 conv layers bit-exact in simulation (Verilator 25/25, xsim conv3 + synthetic stride4).

## 4. Level B (next): host link
- Data path: Lab 6 Ethernet (LAN8720A, RMII, 100 Mb/s), UDP to port 5005 by broadcast from PC 192.168.10.1, MY_MAC 02:00:00:00:09:18, receive-only, up to 1472 payload bytes per packet. Files: RMII.v, crc32_eth.v, udp_rx.v, eth_demo_core.v.
- Payload rate about 12.5 MB/s x 1472/1538 = 12.0 MB/s. One 224x224x3 image = 150.5 kB -> about 12.5 ms. All conv weights (torchvision AlexNet, 2,468,544 bytes at 8 bit) -> about 0.21 s, sent once.
- Control path: Lab 8 control unit (UART commands, read-back of status). Not yet found in the repo.
- Known issue from the Lab 6 slides: the payload is written to BRAM before the CRC verdict, so a bad packet overwrites data. Fix: write into a spare buffer and swap on pkt_good.

### 4a. Level B link, simulated (15 Dec)
Built in project\level_b: Lab 6 Ethernet RX (unchanged) + eth_loader (CRC-safe tentative-commit FIFO) + UART command unit (P/S/Z/C/R/M) + on-chip buffers + the Day 3 engine, all at 50 MHz.
Self-checking testbench tb_accel_link plays the PC and the PHY. It covers an ARP frame, one CRC-error packet that gets resent, and one other-port frame.

| Synthetic layer | Data packets | CRC errors rejected | Engine cycles | Outputs read back over UART | Result |
|---|---|---|---|---|---|
| stride4 (conv1-style) | 9 | 1 | 5,991 | 392 | LINK PASS |
| stride1 | 5 | 1 | 11,929 | 3,380 | LINK PASS |
| k5p24 (conv2-style) | 6 | 1 | 14,689 | 2,904 | LINK PASS |

Confirmed on our PC in Vivado xsim 2020.1 (16 Dec): stride4 LINK PASS: ping E918, 9 packets, 1 CRC error rejected, checksum 000f9d1c, 64 weights read back, 5,991 cycles, 392 outputs bit-exact (6 s run time).

### 4b. Level B on the FPGA: Vivado 2020.1, xc7a100t (16 Dec)
accel_link_top: 64-PE engine, link and buffers, all at 50 MHz.

| Resource | Used | Available | % |
|---|---|---|---|
| Slice LUTs | 47,254 | 63,400 | 74.5 |
| of which LUT as distributed RAM (PE scratchpads) | 13,696 | 19,000 | 72.1 |
| Flip-flops | 31,754 | 126,800 | 25.0 |
| Block RAM tiles | 35.5 | 135 | 26.3 |
| DSP48E1 | 83 | 240 | 34.6 |

The LUT counts are after synthesis. Timing is after implementation: WNS +0.267 ns at 20 ns (50 MHz), TNS 0, 0 failing endpoints out of 216,126. Timing is met, but with a small margin.
At 50 MHz the Day 3 cycle counts take twice as long as the 100 MHz plan (197 ms becomes about 395 ms of compute per image). Reaching 100 MHz needs pipelining on the critical path.

### 4b-2. Second configuration: 32 PEs (ROWS = 4), implemented (17 Dec)
Same accel_link_top (pre-DDR2 build), engine with 4 x 8 = 32 PEs. Vivado 2020.1, after routing (64-PE LUTs/FFs are post-synthesis):

| | 64 PEs | 32 PEs |
|---|---|---|
| Slice LUTs | 47,254 (74.5 %) | 26,717 (42.1 %) |
| of which distributed RAM | 13,696 | 9,432 |
| Flip-flops | 31,754 | 16,385 |
| Block RAM tiles | 35.5 | 20 |
| DSP48E1 | 83 | 43 |
| WNS at 50 MHz | +0.267 ns | +1.275 ns |
| Fmax (1 / (20 ns - WNS)) | about 50.7 MHz | about 53.4 MHz |
| Total power (vectorless) | 0.513 W | 0.402 W |
| Dynamic / static | 0.413 / 0.100 W | 0.303 / 0.099 W |
| Engine (u_eng) power | | 0.168 W |
| stride4 test layer latency | 5,991 cycles (0.120 ms) | 11,075 cycles (0.222 ms) |
| Energy for that layer | 61.6 uJ | 89.0 uJ |

Halving the PEs saves 43 % of LUTs, 48 % of FFs and DSPs, and 22 % of power, but the layer takes 1.85x longer, so energy per layer goes UP by 45 %. The fixed costs (MMCM 0.106 W, static 0.1 W, link, buffers) do not shrink with the array, so the bigger array is the more energy-efficient one. This supports the Task 6 proposal's "array density" side.

### 4b-3. Build 2: 64 PEs + DDR2 (Lab 7 MIG), implemented (17 Dec)
accel_link_top with ddr_mover, Lab 7 ddr_if + ram2ddr + MIG "ddr" (DDR2 at 300 MHz, ui_clk 150 MHz), MMCM 200 MHz output for the MIG. Vivado 2020.1, Design Runs row after write_bitstream:

| | 64 PEs, no DDR2 | 64 PEs + DDR2 |
|---|---|---|
| Slice LUTs (post-route) | 47,254 (synth) | 49,226 (77.6 %) |
| Flip-flops | 31,754 | 34,699 |
| Block RAM tiles | 35.5 | 37.5 |
| DSP48E1 | 83 | 83 |
| WNS / WHS | +0.267 ns | +0.035 ns / +0.032 ns, 0 failed routes |
| Total power (vectorless) | 0.513 W | 1.438 W |

The DDR2 interface costs about 2,000 LUTs, 2,900 FFs and 2 BRAM tiles, and about 0.9 W: the MIG's PHY (I/O at 300 MHz, phasers, IDELAYCTRL) and its PLL dominate the added power. Timing still closes, now with very little margin (+0.035 ns).

### 4b-4. FINAL build: 64 PEs + DDR2, synchronous active-low rst_n (18 Dec)
Same design as 4b-3 after switching all our modules to a synchronous active-low reset (brief Task 3.2). Reports saved in report/: final_util.rpt, final_timing.rpt, final_power.rpt, "power report.png".

| Metric | Build 2 (17 Dec) | FINAL (18 Dec) |
|---|---|---|
| Slice LUTs (routed) | 49,226 | 49,218 (77.6 %), 14,052 as distributed RAM |
| Flip-flops | 34,699 | 34,703 (27.4 %) |
| Block RAM tiles | 37.5 | 37.5 (27.8 %) |
| DSP48E1 | 83 | 83 (34.6 %) |
| WNS / WHS / WPWS | +0.035 / +0.032 ns | +0.188 / +0.046 / +0.264 ns, TNS 0, all constraints met |
| Fmax of clk50 | ~50.1 MHz | 1/(20 - 0.188 ns) ~ 50.5 MHz |
| Total on-chip power | 1.438 W | 1.432 W (1.321 dynamic + 0.111 static), Tj 31.5 C, confidence Low |

Per-clock slack: clk50 +0.188 ns, MIG clk_pll_i +0.383 ns, clk200 +3.587 ns. 225,732 endpoints, 0 unconstrained.
Power breakdown: I/O 0.554 W (DDR2 pins), MMCM 0.215 W (ours + MIG's), Signals 0.134, PLL 0.111, PHASER 0.106, Slice logic 0.075, Clocks 0.057, DSP 0.035, BRAM 0.034. The DDR2 interface (I/O + PLL + PHASER + MIG MMCM ~0.11) is about 0.88 W of the 1.43 W.
Energy per image: 1.432 W x 0.5813 s ~ 0.83 J.
The reset change cost nothing in area or power, and timing margin improved (Vivado placement varies run to run; both builds meet 50 MHz).

### 4c. Board run on the Nexys 4 DDR (17 Dec): BOARD PASS
host_run.py with the synthetic stride4 layer. Ethernet adapter "Ethernet 4" at 192.168.10.1/24, UART on COM4.

    ping: b'E918'
    try 1: sent 9 packets (11678 B) in 2.1 ms; board got 9 packets, CRC errors 0, dropped 0,
           checksum 000F9D1C (expected 000F9D1C)
    layer done: 5991 cycles = 0.120 ms at 50 MHz
    read 392 outputs in 0.08 s over UART
    BOARD PASS (bit-exact)

This is the first end-to-end hardware result: PC -> Ethernet -> 64-PE Eyeriss array on the FPGA -> UART -> PC, matching the Python model bit for bit. The cycle count matches simulation exactly (5,991).

Next: run AlexNet layers on the board. They need DDR2 (Lab 7) for the ifmaps and weights, or on-chip tiling of conv3-5 (13x13 ifmaps fit, but the weights must be streamed per m-group). Buffers are 4096 words each, so real AlexNet layers need DDR2.

### 4d. LEVEL C: real AlexNet conv1-conv5 on the board, weights in DDR2 (17 Dec, 14:14 Cairo): BOARD PASS
Build 2 (64 PEs + DDR2). `python board_run.py --com COM4 --images 5 --ddr`.
All conv1-conv5 weights (2,468,544 words, 4.9 MB) written into DDR2 once: 4.9 s, 0 resends.
5 images (ILSVRC2012_val_00000001..05), every layer 0 mismatches (484,992 outputs per image, 2,424,960 total). Identical cycles for every image:

| Layer | Calls | Engine cycles | ms at 50 MHz | Wall time (s) | Untiled sim cycles |
|---|---|---|---|---|---|
| conv1 | 192 | 3,148,992 | 63.0 | 23.5 | 2,149,673 |
| conv2 | 792 | 11,728,728 | 234.6 | 72.4 | 5,552,129 |
| conv3 | 176 | 4,262,768 | 85.3 | 17.7 | 3,328,513 |
| conv4 | 352 | 5,943,008 | 118.9 | 32.0 | 4,633,601 |
| conv5 | 240 | 3,979,760 | 79.6 | 22.3 | 3,106,817 |
| Total | 1,752 | 29,063,256 | 581.3 | ~168 | 18,770,733 |

Tiling costs +55 % cycles (small tiles, per-call reloads; conv2 worst at 2.1x). Wall time is dominated by the PC link (Python, UART round trips): FPGA busy 0.58 s of ~168 s.
Energy (final build, vectorless): 1.438 W x 0.581 s = 0.84 J per image.
Full conv3 tiled simulation (pre-DDR core, Icarus): 165 of 176 calls, 60,840 outputs, 0 mismatches before the run was interrupted.

## 5. Power and energy (Level D, first numbers)
Vivado Report Power, implemented accel_link_top, 50 MHz, vectorless (confidence: Low). Screenshot: report/power_summary.png

| Part | W | Share |
|---|---|---|
| Total on-chip | 0.513 | 100 % |
| Device static | 0.100 | 20 % |
| Dynamic | 0.413 | 80 % |
| - Signals | 0.135 | |
| - MMCM | 0.106 | |
| - Logic | 0.070 | |
| - BRAM | 0.035 | |
| - Clocks | 0.034 | |
| - DSP | 0.027 | |
| - I/O | 0.007 | |

Energy for the board-tested stride4 layer: 0.513 W x 0.120 ms = 61.6 uJ.
Estimate for one AlexNet image (conv1-5, 19.7 M cycles at 50 MHz = 395 ms): about 0.20 J per image, compute only. To be re-measured with DDR2 in the design.
To raise confidence: run a post-implementation simulation that writes a SAIF file, then feed it to Report Power.

## 6. Task 6 proposal (approved topic): zero gating vs array density
File: Project_Proposal_G4 (zero gating vs array density on FPGAs).
Claim: on an FPGA, Eyeriss-style per-PE clock-enable gating creates thousands of control sets that limit how many PEs can be placed (Lab 7: 96 PEs max, failed at 104 with 3,227 control sets). Since static power dominates on FPGA, more PEs may save more energy than gating does.
Note from this project's power report: for the full design, Vivado's vectorless estimate gives dynamic power as 80 % of the total (only 20 % static). That differs from the Lab 7 single-PE figure (88 % static). The proposal's experiment must measure this with real switching activity (SAIF) before the crossover can be located.
