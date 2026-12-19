# ELCT918 Course Project — Handoff: full Eyeriss implementation

**Purpose of this file.** Everything built in Lab Assignments 5 and 7 that the
course project can reuse, every device limit measured on the actual board, and
the design decisions those limits force. Written so a fresh conversation can
start the full-accelerator work without re-deriving any of it.

**The project goal:** implement the Eyeriss accelerator from the paper, not
just one processing element.

---

## 1. Context

| | |
|---|---|
| Course | ELCT918 — Selected Topics in AI Accelerators Hardware Design, GUC |
| Instructor / TA | Dr. Eman Azab / MSc Eng. Nour ElShahawy |
| Students | Mohamed Amr, Amr Walid Elkamash (joint submissions) |
| Repository | `github.com/Mohameedamr/ELCT918` |
| Board | Nexys 4 DDR — Artix-7 **xc7a100tcsg324-1** |
| Tools | **Vivado 2020.1**, **ModelSim Altera Starter Edition 10.1d** |
| RTL language | **Verilog-2001 only** — the ModelSim edition has no SystemVerilog |

**Paper:** Chen, Krishna, Emer, Sze, *"Eyeriss: An Energy-Efficient
Reconfigurable Accelerator for Deep Convolutional Neural Networks"*,
IEEE JSSC vol. 52 no. 1, January 2017.

> Note: the normalized energy-cost figures often quoted (DRAM ≈ 200× a MAC,
> global buffer ≈ 6×, inter-PE ≈ 2×, RF ≈ 1×) are **not** in this JSSC paper.
> They come from the ISCA 2016 Eyeriss paper. Check the course handout before
> quoting them.

---

## 2. What "full Eyeriss" means — the target

From the paper, the core clock domain contains:

| Block | Paper spec | Status |
|---|---|---|
| **PE array** | **168 PEs** in a **12 × 14** rectangle | **one PE built** (Lab 5) |
| **Global buffer (GLB)** | **108 kB** | not built |
| **NoC** | GIN (multicast in), GON (out), local inter-PE network | not built |
| **RLC CODEC** | run-length compression to/from DRAM | not built |
| **ReLU module** | activation | not built |
| **DRAM interface** | 64-b bidirectional, async FIFO, two clock domains | **DDR2 path built** (Lab 7) |
| Config / control | per-layer reconfiguration | not built |

PE scratchpad sizes in the paper — **the Lab 5 PE already matches these exactly**:

```
ifmap spad   12 × 16 b
filter spad  224 × 16 b
psum spad    24 × 16 b
→ p up to 24, q up to 4 for AlexNet (minimum S = 3)
```

NoC bus widths from the paper: filter and psum GIN are **64 b** (4 × 16 b);
ifmap GIN is **16 b**. Filter GIN tags use 4 b for 14 columns; ifmap GIN uses
5 b to support up to 32 ifmap rows passing diagonally.

---

## 3. What exists — Lab 5: the processing element

**`rtl/eyeriss_rs_pe.v`** — a parameterised row-stationary PE, verified in
simulation and on hardware.

### Interface

```verilog
module eyeriss_rs_pe #(parameter DW = 16) (
    input  clk, rst_n,                    // synchronous, active low
    input  [4:0] cfg_s,                   // filter row length S
    input  [4:0] cfg_p,                   // filter interleaving p
    input  [7:0] cfg_e,                   // number of output windows E
    input  [4:0] cfg_shift,               // truncation: keep product[shift+15:shift]
    input        cfg_gate_en,             // zero gating on/off
    input        filt_we,                 // filter scratchpad write port
    input  [7:0] filt_waddr,
    input  signed [DW-1:0] filt_wdata,
    input        start,
    output       busy, done,
    output       ifmap_req,               // PE pulls ifmap values
    input        ifmap_valid,
    input  signed [DW-1:0] ifmap_data,
    output       psum_valid,
    output [4:0] psum_k,                  // which of the p filters
    output signed [DW-1:0] psum_out
);
```

### Internals

- **FSM**: `IDLE → FILL → COMP → FLUSH → DRAIN → NEXT → DONE`
- **Three scratchpads**: filter 224×16, ifmap 12×16 (circular buffer), psum 24×16
- **Two-stage pipeline**: operand registers → multiply/truncate/accumulate
- **Zero gating**: a `zero_buf` bit per ifmap entry; gates the multiply when set
- **Circular ifmap addressing** uses a conditional subtract, not a modulo
- **Strength reduction**: a `filt_base` adder replaces a `k × S` multiply

### Cycle count — exact, verified on all 7 test cases

```
cycles = S + E·(S·p + p + 2)
```

### Measured results (out-of-context, xc7a100t)

| Metric | Value |
|---|---|
| Functional | 7 of 7 cases bit-exact vs Python golden model |
| **External reads vs no-scratchpad baseline** | **80 vs 2880 — 36×** |
| Area | **544 LUTs, 471 FF, 1 DSP, 0 BRAM** |
| **Fmax** | **111 MHz** (swept, not extrapolated) |
| Critical path | truncate-and-accumulate chain (barrel shifter + carry), **not** the multiply |
| Gating effect | **−27.8 %** transitions on gated paths, matching 27.8 % of cycles gated |
| Power | 95 mW total, **88 % static leakage** |

### Things that matter for the project

- **The psum spad is 384 of 471 flip-flops — 82 %** of the PE's registers.
  It must be flip-flops because it is read and written at the same address in
  the same cycle, plus a one-cycle bulk clear.
- **The filter spad became distributed LUT RAM** (224 × 16 = 3584 bits is far
  too small for an 18 kbit BRAM tile). Vivado built it **256 deep, not 224**,
  because `filt_waddr` is 8 bits.
- **The DSP48E1 absorbed `x_r`, `w_r` and the multiply** — 32 flip-flops per
  PE disappear into the DSP, measured exactly in Lab 7 §4.2.
- **Gating saves power, not time.** Cycle count is data independent. Skipping
  cycles is Eyeriss **v2**; this is v1.

---

## 4. What exists — Lab 7: memories and device limits

### Memory bandwidth, both measured through the *same* controller

| | Cycles/access | Bandwidth | Notes |
|---|---|---|---|
| Block RAM, 32-bit | 6 | **66.7 MB/s** | handshake-limited; native peak is 400 MB/s |
| DDR2 write, 16-bit | **18.000** exactly | **11.11 MB/s** | MIG buffers writes; DRAM never blocks |
| DDR2 read, 16-bit | 35.24 | **5.68 MB/s** | array latency cannot be hidden |
| DDR2 theoretical | — | 1200 MB/s | 300 MHz × 2 × 2 B |

**The 211× read gap decomposes exactly**: 8× (one word used per 8-word burst)
× 13.5× (bus busy 13.3 ns of every 352 ns) = 212.

### Energy per bit — the number that drives the whole architecture

| | E_bit |
|---|---|
| Block RAM | **~35 pJ/bit** |
| DDR2 write | **11.8 nJ/bit** |
| DDR2 read | **23.6 nJ/bit** |

**DDR2 / BRAM = 333× (write), 687× (read).**

Toggle-rate sensitivity: **+1.2 mW** per unit activity for BRAM against
**+110 mW** for DDR2 — about **90×**, because the data leaves the die.

### Block RAM capacity rules — measured, 26 implemented points

```
RAMB36 tiles = DATA_W × ceil(DEPTH / 32768)
```

- **Shallow memories** (≤ 4 K deep): widths that are multiples of 9 (18, 36)
  reach **η = 100 %**; every power-of-two width is stuck at **16/18 = 88.9 %**
  because the primitive is **18 kbit, not 16** — the spare bits are parity.
- **Deep memories**: Vivado builds each bit as its own column of **32K × 1**
  tiles, which **cannot reach the parity bits at all** — so **η = 88.9 % for
  every width**, and **36 bits becomes the worst choice** (stops at 108 of 135
  tiles).
- **Worst case overall**: 8 bits × 1024 = **44.4 %**. Deeper is *more*
  efficient, which is counter-intuitive.
- **Maximum initialisable memory ≈ 4.19 Mbit** (128 tiles, 86 % of device).
- **Design rule that follows: many small banks beat one big buffer.**

### Device totals

| Resource | Available |
|---|---|
| Slice LUTs | 63,400 |
| — usable as memory (SLICEM) | 19,000 |
| Slices | 15,850 |
| Flip-flops | 126,800 |
| DSP48E1 | 240 |
| RAMB36 tiles | 135 (4,860 kbit) |

---

## 5. **The central constraint: 168 PEs does not fit**

This is the most important thing in this document.

Measured in Lab 7 §4.2, sweeping `pe_array` with N_PE copies of the Lab 5 PE:

| | Per PE |
|---|---|
| Slice LUTs | **565.5** |
| of which LUT-as-memory | **112.7** (the 224×16 filter spad) |
| Flip-flops | ~496 |
| DSP48E1 | 1 |
| Block RAM | **0** |

| Result | N_PE |
|---|---|
| Largest that **implements** | **96** (WNS −0.219 ns) |
| Largest that implements **and meets 100 MHz** | **64** (WNS +0.038 ns) |
| First failure | 104 — slice **packing**, 3227 control sets |
| Hard DRC failure | 128 — 72,297 Slice LUTs vs 63,400 |

**168 PEs would need 168 × 565.5 ≈ 95,000 Slice LUTs — 150 % of the device.**

### The limiting resource is slices, not LUTs, DSPs or BRAM

At the point of failure: DSP 53 %, flip-flops 50 %, LUT-as-memory 76 %,
**block RAM 0 %**. Only slices cross 100 %. And packing binds *before* the raw
LUT count, because a slice holds only one control set.

### Option analysis for the project

**A. Scale the array down (recommended starting point).**
An **8 × 8 = 64-PE** array fits with timing met at 100 MHz. A **12 × 8 = 96**
array fits but misses 100 MHz by 0.219 ns — possibly recoverable with a
different placer directive, or by dropping to ~90 MHz.

**B. Move the filter spad into block RAM.** Frees ~113 LUTs per PE
(565.5 → ~452), which would allow ~140 PEs on LUTs alone. **But check the BRAM
cost first:** 224 × 16 = 3584 bits in an 18,432-bit RAMB18 is **η ≈ 19 %**, so
168 PEs × half a tile = **84 of 135 tiles just for filter spads**, leaving
little for the GLB. Packing several PEs' filter spads into one tile would be
needed, which means an address decoder and arbitration.
*Untested. Also requires an FSM change, because BRAM reads are synchronous.*

**C. Reduce p.** Smaller `p` shrinks the filter and psum spads. The psum spad
is 82 % of the PE's flip-flops, so this is the biggest single lever on area —
at the cost of less reuse.

**D. Accept a smaller array and say so.** The paper's 168 PEs is a 65 nm ASIC.
Reporting *"an N-PE array is what this device holds, and here is the measured
reason"* is a legitimate and defensible result.

### The GLB, by contrast, is comfortable

108 kB = 864 kbit. At η = 88.9 % that is ~972 kbit = **27 RAMB36 tiles — 20 %
of the device.** The global buffer is **not** the problem; the PE array is.

---

## 6. Reusable assets

### Directly reusable as-is

| File | Location | What it gives you |
|---|---|---|
| `eyeriss_rs_pe.v` | `Lab5 assignment/rtl/` | the PE — verified, 111 MHz |
| `pe_array.v` | `Lab7 assignment/rtl/` | N_PE generate loop, LFSR drivers, XOR reduction |
| `eyeriss_rs_pe_lut.v` | `Lab7 assignment/rtl/` | the `use_dsp="no"` variant, generated by script |
| `ddr_if.v` + `ddr_sweep_top.v` | `Lab7 assignment/rtl/` | working DDR2 path incl. CDC and the calibration fix |
| `ram2ddr_fixed.vhd` | `Lab7 assignment/rtl/` | Digilent MIG wrapper |
| `bram.v`, `bram_if.v` | `Lab7 assignment/rtl/` | parameterised BRAM + handshake adapter |
| `mem_ctrl.v` | `Lab7 assignment/rtl/` | pattern generator / checker / cycle counter |
| `ref_model.py` | `Lab5 assignment/python/` | **golden model + vector generator** — extend this first |
| `model_mem_ctrl.py` | `Lab7 assignment/scripts/` | cycle-accurate model pattern worth copying |

### Scripts and methodology

| File | Purpose |
|---|---|
| `sweep_pe_array.tcl` | N_PE sweep, synth or impl, with correct utilisation parsing |
| `sweep_bram_size.tcl`, `sweep_bram_depth.tcl` | BRAM efficiency and capacity |
| `power_bram.tcl`, `power_ddr.tcl` | the full SAIF power flow |
| `parse_util_reports.py` | parses `report_utilization` properly |
| `fmax_sweep.tcl` | the period-tightening Fmax method |
| `build_bram_board.tcl` | non-project build + all reports + bitstream |

### MIG settings that work (do not re-derive these)

| Setting | Value |
|---|---|
| Module name | **`ddr`** (the VHDL wrapper instantiates it by this name) |
| Memory part | MT47H64M16HR-25E, ×16, data mask on |
| Memory clock period | 3333 ps (300 MHz) |
| PHY : controller ratio | 2:1 → `ui_clk` = 150 MHz |
| **Input clock period** | **5000 ps (200 MHz)** ← the slides contradict themselves; this is correct |
| System clock / ref clock | No Buffer / Use System Clock |
| Reset polarity | ACTIVE LOW |
| XADC | **Disabled** (`device_temp_i` tied to 0 in RTL) |
| Pin-out | `mig.prj` from `Digilent/vivado-boards` |
| Clocking wizard | `clk_wiz_0`: clk_out1 = **200 MHz**, clk_out2 = 100 MHz, locked enabled |

**`clk_out1` must be 200 MHz** or the MIG PLL cannot reach its 800 MHz minimum
VCO and implementation fails with an error that never mentions the clock.

---

## 7. What still has to be built

Rough order of dependency:

1. **Golden model extension.** `ref_model.py` models one PE. The project needs
   a full-layer model (AlexNet CONV1–CONV5 is the paper's benchmark) to
   generate vectors for everything else. **Do this first** — nothing else can
   be verified without it.
2. **PE set mapping / configuration.** How a layer's shape maps onto the array:
   PE sets, strip-mining when a set is wider than the array, and the `p`/`q`
   choice per layer.
3. **NoC.** Three networks: GIN (multicast, tag-matched), GON (psums out),
   and the local inter-PE network for psum accumulation between rows.
   *This is the biggest unbuilt piece and the one with no Lab 5/7 precedent.*
4. **Global buffer.** ~27 tiles. Lab 7's BRAM work covers how to build and
   size it; banking matters (see the "many small banks" rule).
5. **ReLU module.** Trivial by comparison.
6. **RLC CODEC.** Run-length compression on the DRAM path. Optional if scope
   has to be cut — say so explicitly rather than omitting it silently.
7. **Top-level control and the DRAM path.** Lab 7's `ddr_if` + `ram2ddr` is
   working; the paper uses a 64-b bidirectional bus with an async FIFO between
   two clock domains.

---

## 8. Methodology lessons — do not repeat these mistakes

These cost real time in Labs 5 and 7.

**`get_cells` is for finding things; `report_utilization` is for measuring
them.** A cell is not a site. Counting LUT cells over-states logic (two LUT5s
pack into one LUT6 site) and misses distributed RAM entirely. This error once
reported 98.4 % LUT where the truth was 114 %.

**SAIF must come from the post-implementation netlist, not RTL.** An RTL SAIF
annotated **13 %** of nets; the funcsim netlist annotated **97–100 %** and took
confidence from Low to High. Synthesis renames almost everything.

**A vectorless power estimate cannot see your data.** It assumes default toggle
rates, so it literally cannot distinguish all-zeros from an LFSR.

**Fmax cannot be computed by subtracting WNS from one relaxed run.**
Place-and-route is constraint-driven and stops when it meets the target. The
same path shrank from 9.260 ns to 8.998 ns between a 10.0 ns and a 9.0 ns
constraint. **Tighten the period until WNS goes negative.**

**A WNS near zero means "converged on the constraint", not "nearly failing".**

**Resource limits are invisible if you only run synthesis.** Over-utilisation
appears as a *warning* at synthesis and an *error* only at placement. Take
capacity experiments all the way through `place_design`.

**A status flag crossing from a clock domain that can stop is only trustworthy
once you have seen it change.** Two synchroniser flops make a value safe to
sample but cannot tell you it is current. This caused the DDR2 stale-calibration
bug: `CPU_RESETN` stopped the MIG's clock, `init_calib_complete` held its old
value, and the design started a write into an uncalibrated MIG.

**Fill memory before measuring its power.** Measuring the first write pass over
a zeroed RAM showed all-ones costing 2.5 % more than all-zeros — an artefact of
read-first output toggling, not a property of the data.

**Instrument reuse, don't assume it.** A one-line bug made the PE read its
ifmap scratchpad every cycle instead of once per filter group — 1440 reads
instead of 90. **Results stayed correct**; only the reuse was destroyed. Count
scratchpad accesses explicitly.

**Predict before measuring.** Across both labs: BRAM cycles/access predicted
exactly, Task 4.1 efficiency 10 of 10 correct, DDR2 writes predicted within
2 %. One prediction was wrong (PE array timing) and reporting it was more
valuable than the ones that were right.

---

## 9. Open decisions for the project

1. **Array size.** 64 PEs (8×8, timing met) or 96 (12×8, timing marginal)?
   Or slim the PE first and re-sweep?
2. **Filter spad in BRAM or LUTRAM?** Frees ~113 LUTs/PE but costs tiles at
   19 % efficiency unless several PEs share a tile.
3. **Which network to target.** AlexNet CONV1–CONV5 is the paper's benchmark
   and the mapping is published, which makes verification far easier.
4. **Scope of RLC.** Full codec, or document it as out of scope?
5. **Clock strategy.** One 100 MHz domain, or the paper's two-domain scheme
   with an async FIFO to the DRAM side?
6. **How much to verify on hardware** versus in simulation. Lab 5 and 7 both
   went to the board; a full accelerator may only be feasible in simulation
   plus a reduced hardware demo.

---

## 10. Repository layout

```
github.com/Mohameedamr/ELCT918/
├── Lab4 assignment/     reverse-engineered cipher chip (unrelated)
├── Lab5 assignment/
│   ├── rtl/             eyeriss_rs_pe.v, mac_pe_baseline.v, pe_nexys4_top.v
│   ├── tb/              PE testbench + baseline access counter
│   ├── python/          ref_model.py — golden model and vector generator
│   ├── vec/             generated test vectors, 7 cases
│   ├── sim/             ModelSim + Vivado scripts, SAIF flow
│   └── docs/            design_decisions.md, results.md, report/ (22 pp PDF)
└── Lab7 assignment/
    ├── rtl/             bram, bram_if, mem_ctrl, ddr_if, ram2ddr, pe_array
    ├── tb/              memory + power testbenches
    ├── scripts/         sweeps, power automation, parsers, plotting
    ├── constraints/     per-top XDC (no ddr2_* pins — MIG generates its own)
    ├── sim/reports/     every raw .rpt, including verbatim failure messages
    └── docs/            RESULTS_1/2/3/4_1/4_2.md, report/ (27 pp PDF)
```

**Both lab reports (PDF) are the best single source for measured numbers** —
Lab 5 §4 for the PE, Lab 7 §1–§4 for memories and device limits.
