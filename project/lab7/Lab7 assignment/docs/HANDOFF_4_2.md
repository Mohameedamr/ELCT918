# Handoff — ELCT918 Lab 7, Task 4.2 (PE-array sweep): status and what's next

## Context
- Course ELCT918, Lab 7, Task 4.2: "How many Eyeriss row-stationary PEs fit on one FPGA, and what limits it?"
- Device: Artix-7 **xc7a100tcsg324-1** (63 400 LUTs, 15 850 slices, 240 DSP48E1, 135 BRAM tiles). Vivado 2020.1. Clock 100 MHz.
- `rtl/pe_array.v` instantiates N_PE copies of the Lab 5 PE. Each PE has its own LFSR, and an XOR reduction feeds the LEDs, so Vivado can't trim or merge PEs. Utilisation scales linearly, which confirms this.
- Three variants:
  - **dsp**: multiply in a DSP48E1.
  - **lut**: multiply forced into LUTs (`use_dsp="no"`).
  - **spad**: the dsp variant plus a private 1 Ki × 16 BRAM per PE (task step 5).
- Driver: `scripts/sweep_pe_array.tcl <synth|impl> <variant> {N list}`, run from `sim/`. It writes `sim/pe_sweep_<variant>_<mode>.csv` and `sim/reports/*.rpt`.
- Full write-up: `docs/RESULTS_4_2.md`. Figure: `sim/pe_sweep.png`.

## Results (all runs done)

**DSP variant, implemented (place and route):**

| N_PE | Slice LUT % | WNS (ns) | Power (W) | Result |
|---|---|---|---|---|
| 1–64 | ≤ 57 | +0.57 → +0.04 | 0.134 → 0.690 | timing met |
| 80 | 69.9 | −0.021 | 0.825 | fits, misses timing by 21 ps |
| 96 | 83.7 | −0.219 | 0.995 | fits, misses timing |
| 104, 112 | 94.8, 101.8 (placer's combined count) | — | — | **placer failed: slice packing** (N = 104 needs 12 464 slices, 12 027 available; full text in `sim/reports/fail_dsp_N104_placer.txt`) |
| 128 | 114 | — | — | DRC rejected (LUT over 100 %) |

**LUT variant, implemented:**

| N_PE | Slice LUT % | WNS (ns) | ≈Fmax | Power (W) |
|---|---|---|---|---|
| 1 | 1.4 | −3.167 | 76 MHz | 0.135 |
| 8 | 10.9 | −3.461 | 74 MHz | 0.212 |
| 32 | 43.5 | −4.135 | 71 MHz | 0.471 |
| 48 | 65.9 | −4.150 | 71 MHz | 0.640 |
| 56 | 76.7 | −4.317 | 70 MHz | 0.738 |
| 64 | 87.4 | −4.857 | 67 MHz | 0.851 |
| 71 | 96.1 | −8.700 | 54 MHz | 1.042 (fully routed) |

**Spad variant, synthesis only:** linear at 0.5 BRAM tile per PE. LUT-as-memory per PE is **unchanged** (113). Slice LUT is 86 % at 96 PEs and 100.6 % at 112, which doesn't fit. BRAM reaches 41 % at most.

## Key findings
1. **The area limit is slices, not raw LUTs.** The DSP array fails in placement at 94.8 % combined LUT (60 098 of 63 400, with 3 227 control sets), because LUTs pack 4 per slice under clock/reset/enable compatibility rules and the LUTRAM has to go in SLICEM slices. Maximum that fits: **96** (fails at 104). The synthesis extrapolation of ~112 was optimistic.
2. **For the DSP variant, timing at 100 MHz runs out before area.** Timing is met up to 64. 80 misses by 21 ps (placement noise, might close with another seed or directive), and 96 is a real miss.
3. **The LUT-multiplier PE can't meet 100 MHz at any N. This is measured: a single PE (N = 1) misses by 3.167 ns, ≈76 MHz.** Critical path: `x_r_reg` → 16×16 fabric multiply → accumulate → `psum_spad`. That's 12.8 ns over 16 logic levels (9 of them CARRY4). It is the same path at every N. Logic delay stays at 5.1–5.4 ns throughout, and all of the degradation is routing: 7.4 ns at N = 1, 8.8 at 32, and 12.8 at 71 (router congestion level 5).
4. **What a DSP is worth:** about 319 LUTs per multiplier. Keep the two maxima apart:
   - *Area* (largest N that routes, timing ignored): 96 vs ≥ 71 PEs, ≈1.35×.
   - *Throughput* (best N × f; N = 64 for both): DSP 64 × 100 MHz, LUT 64 × ≈67.3 MHz. Peak 6.40 vs 4.31 G MAC/s. **Sustained 5.61 vs 3.78 G MAC/s, ≈1.49×.** Sustained = peak × 87.7 %, the PE duty cycle for S = 12, p = 4, E = 16: the measured Lab 5 count S + E·(S·p + p + 2) = 876 cycles for 768 MACs.
   - Power: +23 % for the LUT variant at N = 64 (≈2.5 mW per PE extra).
5. **Step 5 didn't relieve the LUT ceiling.** In `pe_array.v` the BRAM is *added next to* the PE. The PE's internal 224 × 16 filter scratchpad (`FI_DEPTH = 224`, too shallow for Vivado to infer BRAM) still sits in distributed RAM. So step 5 adds storage and moves nothing. The ceiling slips slightly, from ~112 to ~111 in synthesis.
6. **Earlier measurement errors, now fixed:**
   - `get_cells` under-reported LUT use (98 % vs a true 114 % at N = 128). Everything now comes from `report_utilization`.
   - The sweep script's report pattern (`\d+`) dropped half-tile BRAM values like 0.5 to 0. It's fixed to `[\d.]+`, and the N_PE = 1 spad row was corrected from its report.
   - The stale CSVs with the old wrong counts were moved to `sim/stale/`. `python ..\scripts\plot_pe_sweep.py` with no arguments now picks up only correct data.
   - The `[Place 30-487]` detail was only on the console. It's now saved in `sim/reports/fail_dsp_N10{4,12}_placer.txt`, copied from the Vivado GUI log.
   - Lab 5's `docs/design_decisions.md` gives the cycle formula with an extra `+1` (1984), but every Lab 5 run measured 1983. The formula without the +1 matches all seven cases.

## Open items / what's next
1. **The real version of step 5 (design change).** Make a copy of the PE with the filter scratchpad forced into BRAM (`(* ram_style = "block" *)`, or a `bram` instance). BRAM reads are synchronous, so the PE's FSM read timing has to be adjusted, then re-verified in simulation (ModelSim, `sim/run_modelsim_lab7.do`). Then re-run `synth` and `impl` on it. That tests whether moving about 113 LUTs per PE into BRAM raises the ceiling past 96.
2. **Pin down the DSP timing limit (optional).** Re-run N = 80 with a different placer directive or seed to see whether the −21 ps closes, and try N = 72 and 88.
3. **Find the true Fmax (optional).** Tighten the clock period in `constraints/pe_array.xdc` until WNS goes negative. A WNS measured against a 10 ns target says nothing about headroom.
4. **LUT variant ceiling (optional).** 71 fit at 96.1 %. Try 72–76 to find where it fails.
5. **The report.**
   - Tables from the CSVs and the figure `sim/pe_sweep.png`.
   - Quote the Vivado failure messages: the `[Place 30-487]` slice-packing message at N = 104, and the `[DRC UTLZ-1]` message at N = 128.
   - Name the limiting resource: slices/LUTs for area, timing for 100 MHz operation.
   - The DSP-vs-LUT comparison and the step-5 conclusion.

## Suggested question for the chat
> "Using these results, help me write the Task 4.2 section of my lab report," or
> "Help me design the BRAM-backed filter scratchpad for the PE (open item 1), including the FSM latency change."
