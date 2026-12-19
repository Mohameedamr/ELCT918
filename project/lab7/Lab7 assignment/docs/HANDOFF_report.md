# Handoff to the report chat — gaps filled (9 Dec)

Paste this file, then `docs/RESULTS_3.md` in full, then the new
"Steps 1, 2 and 4" section of `docs/RESULTS_4_1.md`. Together they close
both gaps: Task 3 power numbers and the Task 4.1 depth sweep.

## 1. Screenshots now in `screenshots\`

| file | for | shows |
|---|---|---|
| `task1_board_write_48000001.png` | Task 1.3/1.4 | board after the full 128 MiB run, SW8 down: `48000001`. LED0 off (finished), LED1–3 on (done, PASS, calibrated), LED4 off (no timeout) |
| `task1_board_read_8CF3CF31.png` | Task 1.3/1.4 | same run, SW8 up: read cycles `8CF3CF31` |
| `task1_clocking_wizard_summary.png` | Task 1 report item | MMCM D = 1, M = 10, clk_out1 ÷5 = 200 MHz, clk_out2 ÷10 = 100 MHz |
| `task1_mig_summary.pdf` | Task 1 report item | MIG summary: DDR2, native, 3333 ps, 2:1, input 4998 ps, CLKFBOUT_MULT 6, BL8, CL5, Rtt 75 Ω |
| `task1_timing_summary.png` | Task 1 report item | WNS +0.721 ns, WHS +0.019 ns, 0 failing endpoints |
| `task1_utilization_hierarchy.png` | Task 1 report item ("utilization of the MIG alone") | `u_ram` (ram2ddr + MIG) 2 938 LUTs / 2 795 FF = 93.6 % of the design's LUTs |

`summary.pdf` is the same file as `task1_mig_summary.pdf`. Task 2's Vivado
report screenshots are still not there; the numbers are tabulated in
`RESULTS_2.md`.

## 2. Task 3 — complete, numbers in `docs/RESULTS_3.md`

Changes from the plan the report currently describes:

1. **Five patterns, not six.** The brief lists zeros, ones, alternating,
   5555/AAAA and LFSR. Address-as-data was dropped from Task 3, so there are
   10 cases per memory.
2. **BRAM: the netlist SAIF flow ran.** 100 % of nets matched
   (349/349) and confidence is **High** in all ten reports. The fine-grained
   columns come from `report_power -xpe`, because the text summary rounds to
   1 mW and the pattern effect is a few hundred µW.
3. **BRAM: every case fills the RAM first.** It writes the pattern for
   260 µs, resets, then measures. Without this, read-only reads zeros, and
   write measures the first pass, where ones-over-zeros looked 2.5 % more
   expensive than zeros. That turned out to be cell flips seen on the
   read-first output port: 213 344 toggles against 0. The first-pass data is
   kept and discussed under Q3. It is a good point for the report.
4. **DDR2: `set_switching_activity` per pattern**, as the brief prescribes,
   on the routed Task 1 design. The settings are:
   - the user data bus and `ddr2_dq`;
   - rates from the measured 18 / 35.24 cycles per access;
   - DQ transitions: α per write access (ram2ddr replicates the word in
     the burst) and 8α per read access (the DRAM returns 8 consecutive
     words);
   - IOBUF T and termination duty cycles set per operation.

   Confidence is Medium; the reason is explained in the results file.
5. **Toggle-rate plot** for both memories (0/25/50/100 %).
6. **Bonus TN-47-04 DRAM power** with the real datasheet IDD values. Two
   die-revision columns are used because the chip's die revision is unknown.

Headline answers:

| | BRAM | DDR2 (FPGA side) |
|---|---|---|
| dynamic power | 18.2–19.2 mW | 1049–1077 mW |
| zeros vs ones (steady state) | identical (18.676 / 18.676 mW) | identical (1048.6 / 1048.6 mW) |
| most data-sensitive row | Block RAM (76 % of the change) | I/O (94 % of the change) |
| toggle slope 0→100 % | +1.2 mW | +110 mW (~90×) |
| more expensive operation | write (+3 %) | read (+2.2 %, own input termination) |
| E_bit | 35.5 pJ/bit write, 34.4 read | 11.8 nJ/bit write, 23.6 read |
| DDR2 / BRAM | | **333× write, 687× read** |
| DRAM chip (bonus) | | 54–60 mW (die H) … 126–137 mW (Rev T) + 23 mW write termination |

Figures: `sim/power_vs_pattern.png` and `sim/power_vs_toggle.png`.
Raw reports: `sim/reports/power_bram_*.rpt` and `power_ddr_*.rpt`, plus
`.xpe` for each.

One thing to check in the report: Q6 compares against the "MAC lab energy
table" using the standard Eyeriss factors (RF 1×, PE 2×, buffer 6×,
DRAM 200×). Replace them with the exact values from the Lab 5 handout if
they differ.

## 3. Task 4.1 steps 1, 2, 4 — complete, in `docs/RESULTS_4_1.md`

Paste the new section "Steps 1, 2 and 4" from `RESULTS_4_1.md`. It has 26
fully implemented points in two passes (`sim/bram_depth_sweep.csv`;
reports in `sim/reports/util_depth_*`, `timing_depth_*`,
`fail_depth_messages.txt`).

| DATA_W | max depth | RAMB36 | BRAM % | WNS | η |
|---|---|---|---|---|---|
| 8 | 524 288 | 128 | 94.8 | +2.527 | 88.9 % |
| 16 | 262 144 | 128 | 94.8 | +1.699 | 88.9 % |
| 18 | 229 376 | 126 | 93.3 | +3.298 | 88.9 % |
| 32 | 131 072 | 128 | 94.8 | +1.444 | 88.9 % |
| 36 | 98 304 | 108 | 80.0 | +1.160 | 88.9 % |

**Key finding, which changes the step-3 story:** Vivado builds deep inferred
RAMs from cascaded 32K × 1 tiles, so tiles = DATA_W × ceil(DEPTH / 32768).
That held on all 26 points. In x1 mode the parity bits are unusable, so the
18/36-bit 100 % efficiency from step 3 (shallow memories) drops to 88.9 % for
every width once the memory is deep. 36-bit is the *worst* width for a deep
RAM (108 tiles, 80 %).

**Step 4:** Vivado errors out rather than falling back to LUT RAM. Synthesis
warns `[Synth 8-7048] ... Used = 272, Available = 270`. Then the pre-placement
DRC `[DRC UTLZ-1] ... requires 136 ... only 135 compatible sites`, and
"Placer not run".

The plan's original "full = exactly 135 tiles" points were based on the
wide-aspect model, which turned out to be wrong. They are reported as
failures that support the rule, not hidden.
