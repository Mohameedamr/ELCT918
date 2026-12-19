# Lab 7 — Task 3 results: power vs data

Two test designs, one per memory, each with a traffic generator that loops
forever over every address. The operation and the data pattern are chosen
with the slide switches, so all ten cases of a memory run on **one netlist**:

| memory | design | switches |
|---|---|---|
| BRAM, 32-bit × 16 384 | `bram_power_top` (no display, so nothing but the memory path toggles) | SW[2:0] pattern, SW[3] write, SW[4] read, loop tied on |
| DDR2, 16-bit × 2^26 | `ddr_sweep_top` from Task 1 | SW[2:0] pattern, SW[3] write, SW[4] read, SW[5] loop |

Same controller (`mem_ctrl`) and the same five patterns in both: all zeros,
all ones, 0s/1s alternating every word, 0x5555/0xAAAA, LFSR.

## How each memory was measured

### BRAM: post-implementation SAIF, confidence High

`scripts/power_bram.tcl` implements `bram_power_top` once, writes its
post-implementation functional netlist, simulates that netlist once per case
(`tb/tb_power_bram.v`, 200 µs SAIF window), reads each SAIF back onto the
routed design and runs `report_power`.

- **Design nets matched: 100 % (349/349). Confidence level: High** in all ten
  reports. Annotating the netlist rather than the RTL is what makes this
  possible: Lab 5's RTL SAIF matched only 13 %.
- **Every case fills the RAM first.** The netlist's BRAM powers up as zeros,
  so the testbench writes the pattern for 260 µs, resets the controller
  (which does not clear the RAM), and only then starts the measured mode.
  Without this, a read-only run reads zeros for every pattern, and a write
  run measures the *first* pass, in which cells change. See the finding
  under Q3.
- `report_power`'s summary rounds to 1 mW, and the BRAM pattern effect is a
  few hundred µW. The clocks, logic + signals and BRAM columns below come from
  the same runs' `.xpe` export, which carries 1 µW resolution.

### DDR2: `set_switching_activity` per pattern, as Task 3 prescribes

`scripts/power_ddr.tcl` opens the routed Task 1 design, the exact bitstream
that passed 128 MiB on the board. For each case it sets the static
probability and the transition rate of the user data bus (`mem_wdata`,
`app_wdf_data`, `app_rd_data`, `ram_dq_o`) and of the `ddr2_dq` pins. The
rates are derived from the controller's measured timing:

| quantity | write only | read only |
|---|---|---|
| access period (measured, Task 1) | 18 cycles = 180.0 ns | 35.24 cycles = 352.4 ns |
| DQ transitions per access | **α**: ram2ddr replicates the word into all four lanes and masks three, so the BL8 burst carries the same word 8 times | **8 α**: the DRAM returns the aligned 8-word burst, which in a sequential sweep holds 8 consecutive pattern words |
| FPGA drives DQ (IOBUF T) | ≈ 6 of 54 tCK = 11 % | never |
| FPGA input termination on (INTERMDISABLE) | never | ≈ 8 of 106 tCK = 7.6 % (IO Power Reduction ON) |

α = probability that a data bit changes from one word to the next:
0 for zeros and ones, 1 for alternating and 5555/AAAA, 0.5 for the LFSR.
Static probability: 0, 1, then 0.5 for the rest. The idle direction's data
nets are set quiet. Rates are given with `-signal_rate` (transitions/s),
which is unambiguous across the 100, 150 and 300 MHz domains.

Confidence is **Medium**: the nets named above are user-specified, and every
other net keeps Vivado's default activity, which is identical in all ten
cases. So the *differences* between cases are the data, but the absolute
dynamic power carries vectorless defaults for the MIG's internals. A
SAIF-based DDR2 run (the bonus) would need the MIG calibrated in a
gate-level simulation, which was not done.

## 1. Results table

Total, static and dynamic are in W, from `report_power`. The breakdown is in
mW. "Dyn. (fine)" is the high-resolution dynamic total.

### BRAM (`sim/power_bram.csv`, `sim/power_task3.csv`, `sim/reports/power_bram_*.rpt`)

| op | pattern | total W | static W | dynamic W | dyn. (fine) mW | clocks | signals + logic | BRAM | I/O | MMCM/PLL |
|---|---|---|---|---|---|---|---|---|---|---|
| write | all 0s | 0.104 | 0.085 | 0.020 | **18.676** | 2.045 | 0.407 | 16.224 | 0 | — |
| write | all 1s | 0.104 | 0.085 | 0.020 | **18.676** | 2.045 | 0.407 | 16.224 | 0 | — |
| write | 0s/1s alt. | 0.105 | 0.085 | 0.020 | **19.173** | 2.045 | 0.527 | 16.601 | 0 | — |
| write | 5555/AAAA | 0.105 | 0.085 | 0.020 | **19.173** | 2.045 | 0.527 | 16.601 | 0 | — |
| write | LFSR | 0.105 | 0.085 | 0.020 | **18.930** | 2.045 | 0.474 | 16.411 | 0 | — |
| read | all 0s | 0.103 | 0.085 | 0.019 | **18.210** | 1.977 | 0.378 | 15.855 | 0 | — |
| read | all 1s | 0.103 | 0.085 | 0.019 | **18.210** | 1.977 | 0.378 | 15.855 | 0 | — |
| read | 0s/1s alt. | 0.104 | 0.085 | 0.019 | **18.502** | 1.977 | 0.486 | 16.039 | 0 | — |
| read | 5555/AAAA | 0.104 | 0.085 | 0.019 | **18.502** | 1.977 | 0.486 | 16.039 | 0 | — |
| read | LFSR | 0.104 | 0.085 | 0.019 | **18.362** | 1.977 | 0.439 | 15.946 | 0 | — |

The design has no MMCM or PLL. Its I/O are 16 LEDs and switches that do not
toggle. `report_power` itself lists signals at 0–1 mW and logic at 0 mW, so
the two are merged here at full resolution.

### DDR2 (`sim/power_ddr.csv`, `sim/reports/power_ddr_*.rpt`)

| op | pattern | total W | static W | dynamic W | dyn. (fine) mW | clocks | signals | logic | I/O | MMCM | PLL | PHASER |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| write | all 0s | 1.165 | 0.108 | 1.057 | 1048.6 | 27 | 8 | 7 | **583** | 215 | 111 | 106 |
| write | all 1s | 1.165 | 0.108 | 1.057 | 1048.6 | 27 | 8 | 7 | **583** | 215 | 111 | 106 |
| write | 0s/1s alt. | 1.167 | 0.108 | 1.059 | 1050.7 | 27 | 8 | 7 | **585** | 215 | 111 | 106 |
| write | 5555/AAAA | 1.167 | 0.108 | 1.059 | 1050.7 | 27 | 8 | 7 | **585** | 215 | 111 | 106 |
| write | LFSR | 1.166 | 0.108 | 1.058 | 1049.6 | 27 | 8 | 7 | **584** | 215 | 111 | 106 |
| read | all 0s | 1.185 | 0.108 | 1.077 | 1068.6 | 27 | 8 | 7 | **603** | 215 | 111 | 106 |
| read | all 1s | 1.185 | 0.108 | 1.077 | 1068.6 | 27 | 8 | 7 | **603** | 215 | 111 | 106 |
| read | 0s/1s alt. | 1.194 | 0.108 | 1.086 | 1077.1 | 27 | 9 | 7 | **611** | 215 | 111 | 106 |
| read | 5555/AAAA | 1.194 | 0.108 | 1.086 | 1077.1 | 27 | 9 | 7 | **611** | 215 | 111 | 106 |
| read | LFSR | 1.190 | 0.108 | 1.082 | 1073.0 | 27 | 9 | 7 | **607** | 215 | 111 | 106 |

The DDR2 design has no block RAM. "MMCM" is two MMCMs: `clk_wiz_0` and the
MIG's own.

## 2. Plots

`sim/power_vs_pattern.png`: dynamic power vs data pattern, per memory.

![power vs pattern](../sim/power_vs_pattern.png)

`sim/power_vs_toggle.png`: dynamic power vs the toggle rate of the data
nets, write-only, static probability 0.5. For BRAM, the SAIF covers every
control net and the 32 write-data nets are forced. For DDR2, the 0/25/50/100 %
is of each net's own clock: 100 MHz for `mem_wdata`, 150 MHz for
`app_wdf_data`, and 300 MHz for `ddr2_dq`.

![power vs toggle](../sim/power_vs_toggle.png)

| toggle rate | BRAM dynamic (mW) | DDR2 dynamic (mW) |
|---|---|---|
| 0 % | 18.83 | 1048.6 |
| 25 % | 19.13 | 1075.8 |
| 50 % | 19.43 | 1103.0 |
| 100 % | 20.01 | 1158.5 |
| slope | **+1.2 mW per 100 %** | **+110 mW per 100 %** |

Both are straight lines, which is what P = α·C·V²·f predicts when only α
changes. The slope is the capacitance being switched. On DDR2 it is ~90×
larger, because the data leaves the chip: each `ddr2_dq` pin drives a
package, a PCB trace and the DRAM's input. On BRAM, the data stays on a few
millimetres of on-die wire. Note that this controller cannot reach the upper
end of either axis. It changes data at most once per access, which is 16.7 %
of the clock on BRAM and 1.9 % of the DQ clock on DDR2 writes. The sweep
measures sensitivity, not an operating point.

## 3. Does writing all zeros cost a different amount than writing all ones?

**No, in both memories, in the steady state.** BRAM: 18.676 mW for both,
identical to the microwatt. DDR2: 1048.6 mW for both.

What actually switches:

- **Inside the BRAM.** A write drives the cell through a *complementary*
  bit-line pair: one line of the pair is pulled down whether the bit is 0
  or 1. Storing a 0 and storing a 1 cost the same charge. What costs energy
  is *change*: a data input that toggles, a cell that flips, a read-first
  output port that shows a different word from the last one.
- **On the DDR2 pins.** DQ lines are terminated to VTT = VDDQ/2 (ODT
  75 Ω in the DRAM on writes, the FPGA's 50 Ω on reads). A line held high
  pushes current *into* the terminator, and a line held low pulls the same
  current *out*. The magnitude is identical, so a constant 0 and a constant 1
  dissipate the same DC power. Only a transition adds the dynamic C·V²
  term. Vivado's SSTL18 I/O model shows exactly this: changing the static
  probability from 0 to 1 moves the result by 6 µW.

**But the first pass is different.** Before filling the RAM first, the write
cases were measured on the first pass over a RAM that powered up as zeros
(`sim/power_bram_firstpass.csv`):

| write, first pass | all 0s | all 1s |
|---|---|---|
| dynamic (fine) | 18.674 mW | **19.145 mW** (+0.47 mW, +2.5 %) |
| read-first output toggles in the window | 0 | 213 344 |

Writing ones over zeros flips every cell. Because the BRAM is read-first, the
output port shows each cell's old value, then its new one. That is 32 bits ×
2 transitions per word, which accounts for the whole difference. Writing
zeros over zeros flips nothing. So zeros and ones are not inherently
different. Overwriting a value with a *different* one costs extra, and
overwriting it with the same value does not. This is exactly the
"switching costs energy" rule from the assignment hint, and it would have
been easy to misread as "ones are more expensive".

## 4. Which component changes most with the data, and why? Is it different for DDR2 and BRAM?

**Yes, it differs between the two memories.**

| | BRAM (write: all 0s → alt.) | DDR2 (read: all 0s → alt.) |
|---|---|---|
| change in dynamic | +0.497 mW (+2.7 %) | +8.5 mW (+0.8 %) |
| largest mover | **Block RAM: +0.377 mW** (76 %) | **I/O: +8 mW** (94 %) |
| next | signals + logic: +0.120 mW | signals: +0.5 mW |
| unchanged | clocks | clocks, MMCM, PLL, PHASER, logic |

- **BRAM: the Block RAM row.** The data never leaves the die, so the only
  data-carrying capacitances are the RAM's own input pins and internal
  bit-lines, and the short routes to them. Clocks do not care about data.
- **DDR2: the I/O row.** The biggest capacitance the data ever sees is the
  external pin, pad and trace, at 1.8 V SSTL. Internal signals barely move.

In relative terms both memories are dominated by things that do *not*
depend on data. For DDR2, about 1 W of the dynamic power is clocks, two
MMCMs, a PLL, the PHASERs and the standing current of 89 SSTL I/Os, and the
data adds less than 1 %. For BRAM, the 16 tiles' clocked enable power
dominates.

## 5. Which is more expensive: reading or writing?

| | write | read | which is more expensive |
|---|---|---|---|
| BRAM (LFSR) | 18.93 mW | 18.36 mW | **writing**, by 0.57 mW (3 %) |
| DDR2 FPGA side (LFSR) | 1049.6 mW | 1073.0 mW | **reading**, by 23.4 mW (2.2 %) |

- **BRAM:** a write drives both bit-lines of every written column hard, and
  the controller's write-data registers and LFSR toggle. A read only
  precharges and senses, and its clock row is also 0.07 mW lower because
  fewer registers are enabled.
- **DDR2 (FPGA side):** reading costs more, and the difference is in the I/O
  row: +20 mW for every pattern, zeros included, so it is not about data.
  On a read the FPGA *receives*, so its on-die input termination is switched
  on and burns DC current through 16 DQ (+ DQS) terminators. On a write the
  termination is the DRAM's ODT, so that power is spent in the DRAM, which
  Vivado does not see. On top of that, a read moves 8 words of data across
  the pins per access against one changing word on a write. That is why
  reads are also more pattern-sensitive (+8.5 mW vs +2 mW).
- **Per word**, reading DDR2 is about 2× worse again, because a read takes
  35.24 cycles against 18 for a write (Q6).

## 6. Energy per bit

E_bit = P_dyn / BW. P_dyn is the dynamic power of the memory path (whole
design dynamic, LFSR pattern), and BW is the measured bandwidth from
Tasks 1 and 2.

| | P_dyn | BW (measured) | **E_bit** |
|---|---|---|---|
| BRAM write | 18.93 mW | 32 bit / 60 ns = 533.3 Mbit/s | **35.5 pJ/bit** |
| BRAM read | 18.36 mW | 533.3 Mbit/s | **34.4 pJ/bit** |
| DDR2 write, FPGA only | 1049.6 mW | 16 bit / 180 ns = 88.9 Mbit/s | **11.8 nJ/bit** |
| DDR2 read, FPGA only | 1073.0 mW | 16 bit / 352.4 ns = 45.4 Mbit/s | **23.6 nJ/bit** |
| DDR2 write, + DRAM chip (bonus, die H) | 1133 mW | 88.9 Mbit/s | 12.7 nJ/bit |
| DDR2 read, + DRAM chip (bonus, die H) | 1127 mW | 45.4 Mbit/s | 24.8 nJ/bit |

(The DRAM rows add the bonus estimate: core power plus write termination,
which is in the DRAM's ODT. Read termination is in the FPGA and already
counted.)

**DDR2 / BRAM = 333× for writes and 687× for reads** (FPGA side only).

The MAC-lab energy table puts one access, relative to one MAC, at about 1×
for a register file, 2× for a neighbouring PE, 6× for an on-chip global
buffer and **200× for DRAM**. The DRAM-to-buffer gap in that table is
200 / 6 ≈ 33×. *Check these four factors against the exact table in your
Lab 5 handout before submitting; they are the standard Eyeriss values.*
The measured gap here is 10–20× larger than that, and the reasons are the
two things this lab measured:

1. **Fixed overhead divided by a starved bandwidth.** About 1 W of DDR2-path
   power is clocking and PHY that runs whether or not data moves. Spread
   over 89 Mbit/s it is enormous per bit. At the theoretical 1200 MB/s the
   same power would be at least 110 pJ/bit. Task 1 showed the bandwidth gap
   is the controller (one word per handshake), not the DRAM.
2. **The off-chip pins.** Even the *incremental* cost of DDR2 data, the toggle
   slope, is about 90× BRAM's per unit of activity, because data that leaves
   the die drives package and board capacitance and terminated lines.

**What it means for accelerator dataflows.** Every bit fetched from DDR2
costs hundreds of on-chip accesses, so the dataflow has to maximise reuse
per DRAM fetch. This is the case for Eyeriss's row-stationary dataflow and
Lab 5's PE scratchpads: bring a weight or input row on chip once, then reuse
it from BRAM and registers as many times as possible. The second lesson is
specific to this lab. DDR2's cost per bit falls as bandwidth rises, because
most of its power is fixed. So when DRAM *must* be used, it should be used in
long bursts with requests kept in flight, rather than word by word the way
this controller does. Both levers matter: fewer DRAM bits through reuse, and
cheaper DRAM bits through bandwidth.

## Bonus: DDR2 chip power (Micron TN-47-04)

`scripts/ddr2_dram_power.py`. The DRAM power is built from the datasheet
currents and weighted by what the controller actually does. It is derated
from the datasheet test point (VDD 1.9 V, 400 MHz) to the board (1.8 V,
300 MHz): ×(1.8/1.9)² on every term, and ×300/400 on the background and
burst terms.

Datasheet currents, MT47H64M16, x16, -25E (Micron 1Gb DDR2 datasheet,
Table 10). The board chip's die revision is not known, so two sets are
used:

| IDD (mA) | IDD0 | IDD2N | IDD3N | IDD4W | IDD4R | IDD5 |
|---|---|---|---|---|---|---|
| die H, Rev. Y 02/14 | 80 | 30 | 35 | 160 | 150 | 150 |
| dies E/G/H, Rev. T 02/10 | 150 | 80 | 85 | 315 | 320 | 280 |

Usage, from Task 1:
- **Bus busy:** one BL8 burst (4 tCK) per access. That is 7.4 % of the time
  on writes and 3.8 % on reads.
- **Refresh:** tRFC/tREFI = 127.5 ns / 7.8 µs = 1.6 %.
- **Row activations:** one per refresh interval, because a refresh closes the
  row the sequential sweep had open.

| DRAM core power (mW) | background (IDD3N) | activate | read/write bursts | refresh | **total** |
|---|---|---|---|---|---|
| die H, write | 44.8 | 0.6 | 11.8 | 3.2 | **60.4** |
| die H, read | 44.8 | 0.6 | 5.6 | 3.2 | **54.1** |
| Rev. T, write | 108.7 | 0.8 | 21.8 | 5.4 | **136.7** |
| Rev. T, read | 108.7 | 0.8 | 11.4 | 5.4 | **126.3** |

Termination on the 18 data-bus pins (16 DQ + 2 DM), ODT 75 Ω, driver ≈ 18 Ω:
about 17 mW per pin while a burst is on, the same for a 0 or a 1. That is
**23 mW on writes** (dissipated in the DRAM's ODT) and **12 mW on reads**
(in the FPGA's termination, already inside Vivado's I/O row). This is a
first-order resistor calculation, not TN-47-04's full I/O table.

**Does the DRAM side agree with the FPGA side?** Yes, on all three
counts:

- **All zeros vs all ones: no difference on either side.** The IDD currents
  are specified with a fixed mixed pattern and have no data-value term. The
  termination argument above makes 0 and 1 dissipate equally, and Vivado's
  I/O model gives the same 6 µW answer.
- **Switching data is what costs energy.** That holds on both sides, but the
  DRAM's data-dependent part is small: the burst term is 6–12 mW, and only
  part of it is data toggling. Most of the DRAM's ~55–60 mW is background
  standby power, because the controller keeps the bus busy less than 8 % of
  the time. The FPGA side is the same story at a larger scale.
- **Read vs write: the sides differ, and the termination explains why.**
  The DRAM pays more for writes (IDD4W burst plus its own ODT), and the FPGA
  pays more for reads (its own input termination). Each device pays for
  terminating the data it *receives*.

The total system cost (FPGA + DRAM) is still dominated by the FPGA's fixed
DDR2 PHY power, about 1.05 W against ~0.06–0.14 W for the chip.

## Files

| file | what |
|---|---|
| `rtl/bram_power_top.v` | BRAM test design |
| `tb/tb_power_bram.v` | netlist testbench; the case comes from `power_case.txt`; fills the RAM first |
| `scripts/power_bram.tcl` | implement once, 10 netlist SAIFs, `report_power` per case, BRAM toggle sweep |
| `scripts/power_ddr.tcl` | 10 DDR2 cases + toggle sweep on the routed Task 1 design |
| `scripts/analyze_power.py` | merges `.rpt` and `.xpe`, writes `power_task3.csv` and the two plots |
| `scripts/ddr2_dram_power.py` | TN-47-04 DRAM power (bonus) |
| `sim/power_bram.csv`, `sim/power_bram_firstpass.csv`, `sim/power_ddr.csv`, `sim/power_*_toggle.csv`, `sim/power_task3.csv` | results |
| `sim/reports/power_bram_*.rpt`, `sim/reports/power_ddr_*.rpt` (+ `.xpe`) | raw `report_power` output for every run |
| `sim/saif/bram_*.saif` | the ten SAIFs (and the five first-pass ones) |

To reproduce, from `sim/`:

```
vivado -mode batch -source ../scripts/power_bram.tcl
vivado -mode batch -source ../scripts/power_ddr.tcl
python -I ../scripts/analyze_power.py
python -I ../scripts/ddr2_dram_power.py
```
