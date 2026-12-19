# Lab 7 — Task 4.2: how many PEs fit on one chip

## The question, and the trap inside it

"Instantiate N_PE copies of your Lab 5 PE and sweep until it fails." The trap
is that **a synthesis tool will happily delete most of your array** and report
a wonderfully small resource count. Three separate mechanisms would do it:

1. *Resource sharing.* Identical instances driven by identical inputs get
   merged into one. The sweep would then measure one PE, no matter what N_PE
   says.
2. *Dead-code elimination.* A PE whose outputs reach no top-level port is
   unobservable, and unobservable logic is removed.
3. *Constant propagation.* A PE whose inputs are tied to constants gets
   folded into those constants.

`pe_array.v` closes all three:

- every PE has its **own LFSR**, seeded from the generate index, so no two
  PEs ever see the same data stream;
- every PE's `psum_out`, `psum_k`, `psum_valid`, `busy` and `done` feed an
  **XOR reduction** that drives the LEDs, so the whole array is observable;
- the LFSRs are free-running, so nothing is constant.

The first thing to check when the sweep finishes is that resource usage scales
roughly linearly with N_PE. If doubling N_PE does not roughly double the LUT
count, PEs are being deleted and the numbers are worthless.

## The two variants, and why the Lab 5 file was not touched

`rtl/eyeriss_rs_pe_lut.v` is a generated copy of the Lab 5 PE with exactly two
changes: the module is renamed, and `(* use_dsp = "no" *)` is attached to the
product wire. Nothing else differs, so the DSP and LUT variants are the same
circuit built from different primitives — which is the only way the comparison
means anything.

The Lab 5 source is left alone on purpose. It is already verified and
submitted; a sweep in Lab 7 is not a reason to edit it. `scripts/make_lut_pe.py`
regenerates the copy if Lab 5 ever changes.

## How to run it

All of this goes in the Vivado Tcl Console (welcome screen, no project open)
or a Vivado Tcl Shell, with the working directory set to `sim`:

```
cd {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/sim}
```

### Pass 1 — synthesis only, to find the ceiling fast (~10 minutes each)

```
set argv {synth dsp} ; source ../scripts/sweep_pe_array.tcl
set argv {synth lut} ; source ../scripts/sweep_pe_array.tcl
```

Synthesis gives LUT, FF, DSP and BRAM counts, which is enough to see which
resource runs out first and roughly where. It does **not** give a trustworthy
WNS or power number, because nothing has been placed or routed yet.

### Pass 2 — full implementation, only where it matters

```
set argv {impl dsp} ; source ../scripts/sweep_pe_array.tcl
set argv {impl lut} ; source ../scripts/sweep_pe_array.tcl
```

This runs `opt_design`, `place_design` and `route_design` at every point, and
that is the only way to get a real WNS and a real power figure. It is slow —
minutes at small N_PE, potentially tens of minutes near the ceiling.

**If it is taking too long,** edit `n_list` near the top of the script down to
three or four points: one small, one near the ceiling, one past it. The report
needs the shape of the curve and the maximum, not every power of two.

### Pass 3 — step 5, a private scratchpad per PE

```
set argv {synth spad} ; source ../scripts/sweep_pe_array.tcl
```

Each PE gets a 1 Ki × 16 block RAM. From Task 4.1 you already know what one
of those costs: 16 384 useful bits in an 18 432-bit RAMB18, so **η = 88.9 %**
and half a tile each. With 135 tiles on the device, that alone caps the array
at 270 PEs — so the interesting question is whether BRAM becomes the limit
before LUTs do, or stays behind them.

### The figures

```
python ..\scripts\plot_pe_sweep.py
```

Picks up every `pe_sweep_*.csv` in `sim\` and writes `pe_sweep.png`: six
panels, one per resource plus WNS, with the 100 % ceiling marked. The panel
whose line crosses the ceiling first names the limiting resource, which is
exactly what step 4 of the task asks for.

## What to expect, and what would be surprising

Worth writing your prediction down *before* you run it — the Task 4.1 sweep
matched its prediction ten times out of ten, and a prediction that fails is
more informative than one that succeeds.

**DSP will probably not be the limit.** Each PE has one 16×16 signed multiply,
which fits in a single DSP48E1, and the device has 240 of them. If DSP were
the only constraint the array would reach 240 PEs.

**LUTs almost certainly will be.** The filter scratchpad is `FI_DEPTH = 224`
entries of 16 bits. At 224 deep it is too small for Vivado to bother putting in
a block RAM, so it becomes distributed RAM in SLICEM LUTs — roughly 56 LUTs
per PE for the array alone, plus the FSM, the counters, the barrel shifter and
the accumulator. Watch the **LUT as memory** panel especially: only about
19 000 of the 63 400 LUTs can be used as memory, so that ceiling arrives
earlier than the plain LUT ceiling.

**Timing may fail before resources do.** Lab 5 measured Fmax at 111 MHz for a
single PE, which is only 11 % of margin at 100 MHz. Packing hundreds of PEs
onto one die lengthens routing, and routing delay is what eats that margin.
If WNS goes negative while LUT utilisation is still at 60 %, the honest answer
to "what limits the design" is *timing*, not area — and that is a more
interesting result than running out of LUTs.

**The LUT variant will hit the wall much sooner.** A 16×16 multiplier in
fabric costs on the order of 250–300 LUTs, against one DSP48E1 slice. Expect
the LUT-multiplier curve to be several times steeper. The ratio between the
two maximum N_PE values is the real answer to "what is a DSP worth", and it is
a number you can quote in the thesis.

## For the report

- the two CSVs, as a table
- `pe_sweep.png`
- maximum N_PE for each variant, with the WNS and power at that point
- the name of the limiting resource, and the evidence (which panel hit 100 %
  first, or which WNS went negative)
- the failure message Vivado produced at the first N_PE that did not fit —
  step 4 of Task 4.1 asks for exactly this kind of evidence, and the same
  applies here: *show* the failure rather than describing it
- the answer to step 5: how many PEs fit once each needs a private scratchpad,
  and whether that changed which resource is the bottleneck
