# Lab 7 — Task 4.2 results (synthesis pass)

Sixteen out-of-the-box synthesis runs of `pe_array` on xc7a100tcsg324-1,
Vivado 2020.1: N_PE = 1 … 128, with the multiply in a DSP48E1 and again
forced into LUTs.

## A correction to how this was measured

The first version of `sweep_pe_array.tcl` counted primitives with `get_cells`
and reported **98.4 % LUT at N_PE = 128**. That number is wrong. The true
figure from `report_utilization` is **114.0 %** — a design that does not fit,
reported as one that comfortably does.

Two independent errors, pulling in opposite directions:

- **Two LUT5s pack into one LUT6 site.** Counting LUT *cells* over-states
  logic LUTs: 62 395 cells against 57 866 sites at N_PE = 128.
- **Distributed RAM lives in LUT sites too.** Counting `RAMD*`/`RAMS*` cells
  both mis-scales (two RAMD32 share one LUT6) and, worse, those sites were
  left out of the LUT total altogether.

The lesson is worth a line in the report: **`get_cells` is for finding things,
`report_utilization` is for measuring them.** A cell is not a site, and
utilisation is counted in sites. Everything below comes from the utilisation
reports, parsed by `scripts/parse_util_reports.py`; the synthesis runs
themselves did not need repeating.

## Measured

| variant | N_PE | Slice LUT | % | LUT logic | LUT mem | % | FF | % | DSP | % | BRAM |
|---|---|---|---|---|---|---|---|---|---|---|---|
| dsp | 1 | 585 | 0.92 | 472 | 113 | 0.59 | 526 | 0.41 | 1 | 0.42 | 0 |
| dsp | 2 | 1 156 | 1.82 | 931 | 225 | 1.18 | 1 023 | 0.81 | 2 | 0.83 | 0 |
| dsp | 4 | 2 244 | 3.54 | 1 791 | 453 | 2.38 | 2 015 | 1.59 | 4 | 1.67 | 0 |
| dsp | 8 | 4 462 | 7.04 | 3 559 | 903 | 4.75 | 4 005 | 3.16 | 8 | 3.33 | 0 |
| dsp | 16 | 8 914 | 14.06 | 7 106 | 1 808 | 9.52 | 7 967 | 6.28 | 16 | 6.67 | 0 |
| dsp | 32 | 18 015 | 28.41 | 14 402 | 3 613 | 19.02 | 15 908 | 12.55 | 32 | 13.33 | 0 |
| dsp | 64 | 36 104 | 56.95 | 28 883 | 7 221 | 38.01 | 31 781 | 25.06 | 64 | 26.67 | 0 |
| dsp | 128 | 72 297 | **114.03** | 57 866 | 14 431 | 75.95 | 63 546 | 50.12 | 128 | 53.33 | 0 |
| lut | 1 | 880 | 1.39 | 767 | 113 | 0.59 | 558 | 0.44 | 0 | 0 | 0 |
| lut | 2 | 1 747 | 2.76 | 1 522 | 225 | 1.18 | 1 087 | 0.86 | 0 | 0 | 0 |
| lut | 4 | 3 430 | 5.41 | 2 977 | 453 | 2.38 | 2 143 | 1.69 | 0 | 0 | 0 |
| lut | 8 | 6 836 | 10.78 | 5 933 | 903 | 4.75 | 4 261 | 3.36 | 0 | 0 | 0 |
| lut | 16 | 13 818 | 21.79 | 12 010 | 1 808 | 9.52 | 8 484 | 6.69 | 0 | 0 | 0 |
| lut | 32 | 27 598 | 43.53 | 23 985 | 3 613 | 19.02 | 16 933 | 13.35 | 0 | 0 | 0 |
| lut | 64 | 56 639 | 89.34 | 49 418 | 7 221 | 38.01 | 33 781 | 26.64 | 0 | 0 | 0 |
| lut | 128 | 113 246 | **178.62** | 98 815 | 14 431 | 75.95 | 67 542 | 53.27 | 0 | 0 | 0 |

![utilisation against N_PE](../sim/pe_sweep.png)

## The array was not optimised away

Doubling N_PE doubles Slice LUTs across the whole range — 585 → 1 156 →
2 244 → 4 462 → 8 914 → 18 015 → 36 104 → 72 297, every step within 2 % of
exactly 2×. The per-PE slope is flat at **565.5 Slice LUTs** with about 20
LUTs of fixed overhead for the shared load counter and the XOR reduction.

That linearity is the evidence that the per-PE LFSRs and the XOR reduction
did their job. Had resource sharing merged the instances, or dead-code
elimination trimmed the unobserved ones, the curve would have flattened and
every number in this table would be meaningless.

## The limiting resource is Slice LUTs

Nothing else is close at the point where LUTs run out:

| at N_PE = 128 | DSP variant |
|---|---|
| Slice LUT | **114.0 %** |
| LUT as Memory | 76.0 % |
| Flip-flop | 50.1 % |
| DSP48E1 | 53.3 % |
| Block RAM | 0 % |

Extrapolating the slopes to the ceiling:

| variant | Slice LUT / PE | caps at | LUT mem / PE | caps at |
|---|---|---|---|---|
| dsp | 565.5 | **N_PE ≈ 112** | 112.7 | N_PE ≈ 168 |
| lut | 884.5 | **N_PE ≈ 71** | 112.7 | N_PE ≈ 168 |

So the prediction held: DSPs do not run out (only 53 % at N_PE = 128, and the
array dies of LUT starvation long before 240), and LUT-as-memory — the one I
thought might bite first — stays comfortably behind the plain LUT ceiling.

## What a DSP48E1 is actually worth

The two variants differ only in where the multiply goes, so subtracting them
isolates the cost of a 16×16 signed multiplier in fabric:

```
884.5 − 565.5 = 319 Slice LUTs per multiplier
```

**One DSP48E1 replaces about 319 Slice LUTs.** On this device that is the
difference between roughly 112 PEs and roughly 71 — a factor of **1.6× more
compute for the same silicon**, bought with a hardened block.

## The flip-flops the DSP swallowed

A second, smaller effect falls out of the same subtraction. Per PE:

```
LUT variant   527.5 flip-flops
DSP variant   496.3 flip-flops
difference     31.2
```

At N_PE = 1 the figures are 558 and 526 — a difference of exactly **32**.

That is not a rounding artefact. The PE pipelines both operands before the
multiply:

```verilog
wire signed [2*DW-1:0] product = x_r * w_r;
```

`x_r` and `w_r` are 16 bits each. The DSP48E1 has its own A and B input
registers, and Vivado folds both of them inside the block, so 16 + 16 = 32
fabric flip-flops disappear per PE. This is the same register-absorption
behaviour the Lab 5 power work ran into; here it is quantified exactly.

## Why Block RAM stayed at zero

Not one tile, at any N_PE, in either variant. The PE's scratchpads went to
distributed RAM instead: **112.7 LUT-as-memory sites per PE**.

The filter scratchpad is 224 entries of 16 bits. 224 ÷ 32 = 7, so each bit
needs seven 32-deep distributed-RAM primitives, and 7 × 16 = **112** — the
measurement to within a fraction. The remaining scratchpads (ifmap, 12 deep;
psum, 24 deep) are small enough to become ordinary flip-flops, which is part
of why the per-PE register count is as high as ~500.

Worth stating plainly in the report: a 224-deep memory is *below* the depth at
which Vivado will reach for a block RAM, so the PE as written spends LUTs on
storage while 135 block RAM tiles sit untouched. Step 5 of the task — giving
each PE a private BRAM scratchpad — is the experiment that tests whether
moving that storage into BRAM relieves the LUT ceiling.

## Implementation pass — DSP variant

Full `opt_design` + `place_design` + `route_design` at each point.

| N_PE | WNS (ns) | total on-chip power (W) | result |
|---|---|---|---|
| 1 | 0.570 | 0.134 | routed |
| 2 | 0.464 | 0.142 | routed |
| 4 | 0.385 | 0.161 | routed |
| 8 | 0.302 | 0.195 | routed |
| 16 | 0.008 | 0.265 | routed |
| 32 | 0.135 | 0.404 | routed |
| 64 | 0.038 | 0.690 | routed |
| 80 | **−0.021** | 0.825 | routed, timing **not met** |
| 96 | **−0.219** | 0.995 | routed, timing **not met** (Slice LUT 83.7 %) |
| 104 | — | — | **placer failed: slices, not LUTs** |
| 112 | — | — | **placer failed: slices, not LUTs** |
| 128 | — | — | **DRC rejected, placer never ran** |

### The real area ceiling is slices, and it arrives before the LUT count says

At N_PE = 104 the placer itself counts 60 098 LUTs after combining, which is
**94.8 %** of 63 400 and under the limit. It still gave up. Verbatim, from
`sim/reports/fail_dsp_N104_placer.txt`:

```
ERROR: [Place 30-487] The packing of instances into the device could not be
obeyed. There are a total of 15850 slices in the device, of which 12027 slices
are available, however, the unplaced instances require 12464 slices. Please
analyze your design to determine if the number of LUTs, FFs, and/or control
sets can be reduced.

Number of control sets and instances constrained to the design
	Control sets: 3227
	Luts: 60098 (combined) 64918 (total), available capacity: 63400
	Flip flops: 51629, available capacity: 126800
	NOTE: each slice can only accommodate 1 unique control set so FFs cannot
	be packed to fully fill every slice

ERROR: [Place 30-99] Placer failed with error: 'Detail Placement failed
please check previous errors for details.'
```

N_PE = 112 fails the same way (`fail_dsp_N112_placer.txt`): it needs 13 444
slices against 11 730 available, with 64 558 combined LUTs and 3 475 control
sets.

Vivado's own numbers show the mechanism. Before combining, the design has
64 918 LUTs, which is more than the device holds. Packing pairs of small
LUTs into shared LUT6 sites brings that down to 60 098, which would fit. But
those LUTs then have to sit in slices, and every slice takes exactly one
control set. That is where the space runs out.

The sweep script's `catch` keeps only the final wrapper line
(`[Common 17-69] Placer could not place all instances`, in
`fail_dsp_N104.txt`). The detail above was printed only to the console. It
was copied out of the Vivado GUI log for this report.

LUTs are not placed one at a time. Four of them share a slice, and a slice
can only hold LUTs whose clock, reset and clock-enable are compatible. The
distributed-RAM scratchpads add a second restriction: they can only go into
SLICEM slices. Both force slices to be closed with LUTs still empty in them,
so the device runs out of *slices* while the LUT count still shows headroom.

This is a different failure from N_PE = 128. There the DRC refused the design
before placement because the LUT count alone was over 100 %. Here the LUT
count passes the DRC and the design fails later, inside detail placement. So
the extrapolated ceiling of ≈ 112 was optimistic. **The DSP array fits at 96
and fails at 104.**

### The failure, in Vivado's own words

```
ERROR: [DRC UTLZ-1] Resource utilization: Slice LUTs over-utilized in
Top Level Design (This design requires more Slice LUTs cells than are
available in the target device. This design requires 72297 of such cell
types but only 63400 compatible sites are available in the target device.
...)
ERROR: [Vivado_Tcl 4-23] Error(s) found during DRC. Placer not run.
```

Three things worth drawing out of that message:

1. **72 297 against 63 400** — exactly the `report_utilization` figure, and
   proof that the cell count of 62 395 which the first version of the script
   reported was the wrong quantity. Vivado's own DRC arbitrates.
2. The design is rejected by a **design-rule check**, not by the placer. The
   placer never ran; there is no partial result and no slow failure. That is
   the direct answer to step 4's "error, LUT RAM, or something else?" for
   this design — a clean DRC error, and no silent fallback.
3. The message names the escape hatch: `drc.disableLUTOverUtilError`. Setting
   it turns the error into a warning and lets the placer try anyway. Not
   useful here, but worth knowing it exists.

### Timing: my prediction was wrong, and the reason is instructive

From the first four points I extrapolated a steady decline of about 0.09 ns
per doubling and predicted WNS would cross zero around N_PE ≈ 70–80, making
timing the limiting factor rather than area.

The prediction was wrong in shape and right in conclusion. The full
sequence is

```
N_PE   1      2      4      8      16     32     64     80      96
WNS    0.570  0.464  0.385  0.302  0.008  0.135  0.038  −0.021  −0.219
```

It does not decline steadily. It collapses towards zero at N_PE = 16, then
**hovers just above it, non-monotonically**, out to 64, and then goes
negative. The array still fits at 80 and 96 but no longer meets 100 MHz.

The reason is that place-and-route is **constraint-driven, not
optimisation-driven**. The tools work towards the 10 ns target and stop once
they reach it; they do not keep squeezing for margin nobody asked for. So a
WNS of +0.008 ns does not mean "nearly failing" — it means "converged on the
constraint". The value is an artefact of where the tool decided to stop, and
the small rise from 0.008 at N_PE = 16 to 0.135 at N_PE = 32 is placement
noise, not an improvement in the circuit.

This is the same lesson Lab 5 produced when a single relaxed run was mistaken
for Fmax, arriving from the other direction: **you cannot read headroom off a
WNS that the tool was told to hit.** To find the real frequency ceiling you
have to tighten the period until WNS goes negative. At 100 MHz the honest
statement is that every array up to 64 PEs meets timing, and nothing in the
data says how much faster any of them could run.

The same caution applies from the other side at N_PE = 80. A miss of 21 ps
is within the run-to-run noise of placement, and a different seed or
`-directive Explore` could well close it. N_PE = 96, at −0.219 ns, is a real
miss. So **at 100 MHz the DSP array is timing-limited somewhere between 64 and
96 PEs, before it is area-limited at 96–104.** The prediction that timing
might bite first was right, even though the curve did not get there the way I
expected.

### Power

```
P(N) ≈ 0.125 W  +  8.8 mW per PE
```

0.134 W at one PE and 0.690 W at sixty-four, fitted across the whole range.
The fit also predicts the two later points: 0.829 W against 0.825 W measured
at N_PE = 80, and 0.970 W against 0.995 W at 96.
The 0.125 W intercept is static leakage — unchanged whatever the array does,
and the same floor that dominated the Lab 5 power measurements. Dynamic power
only overtakes leakage at around N_PE = 14.

## Implementation pass — LUT variant

| N_PE | Slice LUT % | WNS (ns) | ≈ Fmax (MHz) | total on-chip power (W) | result |
|---|---|---|---|---|---|
| 1 | 1.4 | **−3.167** | 76 | 0.135 | routed, timing not met |
| 8 | 10.9 | −3.461 | 74 | 0.212 | routed, timing not met |
| 32 | 43.5 | −4.135 | 71 | 0.471 | routed, timing not met |
| 48 | 65.9 | −4.150 | 71 | 0.640 | routed, timing not met |
| 56 | 76.7 | −4.317 | 70 | 0.738 | routed, timing not met |
| 64 | 87.4 | −4.857 | 67 | 0.851 | routed, timing not met |
| 71 | 96.1 | **−8.700** | 54 | 1.042 | routed (0 unrouted nets), timing not met |

Fmax here is the rough estimate 1 / (10 ns − WNS). It is good enough to
compare points, not to quote as a measured frequency.

### This PE cannot run at 100 MHz at any array size

This was first argued from the WNS staying flat between 32 and 48 PEs. It is
now measured directly. **A single PE, with no array around it, misses
100 MHz by 3.167 ns:**

```
N_PE = 1
Slack (VIOLATED): -3.167ns
Source:       g_pe[0].g_lut.u_pe/x_r_reg[4]/C
Destination:  g_pe[0].g_lut.u_pe/psum_spad_reg[5][13]/D
Data Path Delay: 12.780 ns  (logic 5.338 ns, route 7.442 ns)
Logic Levels: 16  (CARRY4=9 LUT3=2 LUT4=1 LUT5=1 LUT6=3)
```

That path is the operand register, a 16 × 16 multiply built from LUTs and
carry chains, the accumulate, and then the psum scratchpad. The PE
expects all of it in one 10 ns cycle. A DSP48E1 does the multiply as a
hardened block. Built in fabric, it is a 16-level carry chain. **The
LUT-multiplier PE tops out near 76 MHz on its own.** That is a property of
the PE, not of the array.

The same path is the worst one at every N_PE. Following it shows which part
grows:

```
N_PE    WNS      data path   logic    route    levels
   1   -3.167    12.780      5.338    7.442    16
   8   -3.461    13.107      5.288    7.819    17
  32   -4.135    13.837      5.058    8.779    14
  71   -8.700    18.260      5.416   12.844    16
```

The logic delay stays at 5.1–5.4 ns throughout. All of the degradation is
routing. It grows slowly up to 32 (+1.3 ns), stays roughly level from 32
to 48, and then grows fast near the ceiling (next section). The earlier
reading of the 32–48 plateau as "the single-PE floor" was the right
conclusion for slightly the wrong reason. The floor is −3.2 ns, not
−4.1 ns. The other 0.9 ns at 32 is placement spread.

### Congestion is what kills the last point

From 56 PEs the slack starts to grow worse, and at 71 it nearly doubles:

```
N_PE = 32:  data path 13.837 ns = logic 5.058 + route  8.779   (14 levels)
N_PE = 71:  data path 18.260 ns = logic 5.416 + route 12.844   (16 levels)
```

The logic delay hardly changes. The routing delay goes up by 4 ns. At 96 %
Slice LUT the router reported congestion level 5, so the nets have to take
detours around full regions. This is the timing-collapse-near-the-ceiling
effect I originally predicted for the DSP array. It shows up clearly here
because there is no slack to absorb it.

71 PEs still placed and fully routed, so the LUT variant's area ceiling is
**at least 71**. 72 and above were not tried.

### Power

LUT variant against DSP variant, at N_PE = 64: 0.851 W against 0.690 W.
That is **+23 %, about 2.5 mW more per PE**, which is the dynamic cost of
toggling a fabric multiplier instead of a DSP48E1.

## Step 5 — a private 1 Ki × 16 block RAM per PE (synthesis)

| N_PE | Slice LUT | % | LUT as memory | BRAM tiles | % | fits? |
|---|---|---|---|---|---|---|
| 1 | 589 | 0.93 | 113 | 0.5 | 0.37 | yes |
| 16 | 9 162 | 14.45 | 1 808 | 8 | 5.93 | yes |
| 64 | 36 444 | 57.48 | 7 221 | 32 | 23.70 | yes |
| 96 | 54 636 | 86.18 | 10 826 | 48 | 35.56 | yes |
| 112 | 63 799 | **100.63** | 12 629 | 56 | 41.48 | **no** |

Every point is exactly **0.5 tile per PE**, one RAMB18E1 each, which matches
the Task 4.1 measurement for a 1 Ki × 16 RAM at η = 88.9 %. The RAM's address
comes from the PE's own LFSR and its data input from the PE's psum, so it
cannot be shared or trimmed. The linear tile count confirms it was not.

(The sweep's CSV first recorded 0 tiles at N_PE = 1. That was a parsing bug,
not a result. The script read utilisation rows with `\d+`, so the half-tile
value `0.5` failed to match and fell back to 0. `util_spad_N1.rpt` shows
`RAMB18 = 1, Block RAM Tile = 0.5`. The pattern is now `[\d.]+`, and the
row above is taken from the report.)

**BRAM does not become the bottleneck.** It reaches 41 % at the point where
LUTs run out. Its own ceiling, 270 PEs, is far away.

**And the scratchpad did not save a single LUT.** LUT-as-memory is 113 per
PE, identical to the plain DSP variant: 1 808 at 16 PEs and 7 221 at 64 in
both. Slice LUTs per PE actually rose slightly, from 565.5 to about 569.5,
because the new RAM's output also feeds the XOR reduction.

The reason is in `pe_array.v`. The BRAM scratchpad is *added alongside* the
PE. The 224-entry filter scratchpad inside `eyeriss_rs_pe` is untouched, so
it is still built from distributed RAM. Step 5 as built adds storage. It does
not move storage, so it cannot relieve the LUT ceiling. The synthesis
ceiling slips from ≈ 112 to **≈ 111** (Slice LUT 100.6 % at 112), and given
the slice-packing failure the DSP variant hit at 104, the implemented ceiling
would be lower still.

To test the idea the task is really after, `FI_DEPTH` storage inside the PE
has to be re-targeted to BRAM (e.g. `(* ram_style = "block" *)` on the
filter scratchpad in a copy of the PE). That would also change the read
latency the PE's FSM assumes. That is a design change, not a sweep, and it is
left for a separate step.

## The answer

**What limits the array depends on what you hold fixed.**

| | DSP multiplier | LUT multiplier | DSP + private spad |
|---|---|---|---|
| Largest N_PE that meets 100 MHz | **64** (80 misses by 21 ps) | **none**: even N = 1 misses (≈ 76 MHz) | not implemented |
| Largest N_PE that fits (routed) | **96** | **≥ 71** | ≈ 111 (synthesis) |
| First failure | 104: placer, slice packing | — | 112: Slice LUT 100.6 % |
| Limiting resource | Slice packing, after timing | the multiplier's own delay, then congestion | Slice LUT |
| Power at the largest timing-clean point | 0.690 W (N = 64) | — | — |

- **Area:** Slice LUTs are the resource that runs out. DSPs, FFs and BRAM
  never get above about 53 %. In practice the wall is *slices*. Packing
  rules stop placement at 94.8 % combined LUT, before the DSP-variant LUT
  count reaches 100 %.
- **Timing:** for the DSP variant, timing at 100 MHz runs out first
  (64–96 PEs), before area does (96–104). For the LUT variant, timing never
  works at all. A single PE already misses by 3.2 ns, measured at N_PE = 1.
- **What a DSP48E1 is worth:** about 319 Slice LUTs per multiplier. Two
  different maxima answer two different questions, so each is stated with
  its N:

  *Area (largest N that places and routes, ignoring timing):* 96 PEs (DSP)
  against at least 71 (LUT), about 1.35×. The synthesis estimate of 1.6× was
  optimistic for both variants. The DSP array is not timing-clean at 96, so
  this is a density comparison, not a throughput one.

  *Throughput (the N that gives the most N_PE × f):*

  | | N_PE | clock | peak (N·f) | sustained (× 87.7 %) |
  |---|---|---|---|---|
  | DSP | 64 | 100 MHz (timing met) | 6.40 G MAC/s | **5.61 G MAC/s** |
  | LUT | 64 | ≈ 67.3 MHz (1 / 14.857 ns) | 4.31 G MAC/s | **3.78 G MAC/s** |
  | ratio | | | 1.49× | **1.49×** |

  For the LUT variant, 64 is the best point: at 71 the congestion drops f
  to about 53.5 MHz, so 71 × 53.5 = 3.80 G peak, which is less than at 64.
  "Sustained" applies the PE's measured duty cycle for the 1-D convolution
  `pe_array.v` runs (S = 12, p = 4, E = 16). The Lab 5 cycle count is
  S + E·(S·p + p + 2) = 876 cycles for E·S·p = 768 MACs, i.e. 87.7 %. That
  formula matches all seven measured Lab 5 cases, for example 711 cycles at
  S = 11, p = 4, E = 14.

  Two caveats keep these honest. The LUT clock is estimated from WNS against
  a 10 ns target, not from a run constrained at 67 MHz. And both figures
  assume every PE is kept fed, which a real memory system would have to
  earn. The ratio holds either way, because the duty cycle is the same for
  both variants.
