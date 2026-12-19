# Day 3 — one conv layer on the 8 × 8 PE array (Level A)

**Result: all five AlexNet conv layers are bit-exact in simulation, for all
five reference images: 25 of 25 runs, 0 mismatches.** Real IMAGENET1K_V1
weights, references from `elct918_task1/elct918/build`.

| Layer | outputs checked | mismatches | cycles (measured) | plan (PE compute only) | pooled, mismatches | pool cycles |
|---|---|---|---|---|---|---|
| conv1 | 193,600 | **0** | 2,149,673 | 1,729,308 | 46,656, **0** | 513,217 |
| conv2 | 139,968 | **0** | 5,552,129 | 5,052,160 | 32,448, **0** | 356,929 |
| conv3 | 64,896 | **0** | 3,328,513 | 2,942,208 | — | — |
| conv4 | 43,264 | **0** | 4,633,601 | 3,967,488 | — | — |
| conv5 | 43,264 | **0** | 3,106,817 | 2,644,992 | 9,216, **0** | 101,377 |
| **total** | | **0** | **18.77 M** conv + 0.97 M pool = **197 ms** at 100 MHz | 16.3 M (163 ms) | | |

Cycle counts are identical for every image (the Lab 5 PE is data-independent).
The gap to the plan (+15 % on conv) is the load and post-processing phases,
which this first version runs *between* PE jobs instead of overlapping them.
Double-buffering the ifmap buffers and the filter spads is the known fix.

Simulated with Verilator 5.020 (and Icarus Verilog for the small tests) on
Linux. Run it in Vivado xsim for the report with `sim/run_layer.bat`.

## Files

| File | What it is |
|---|---|
| `rtl/conv_layer_engine.v` | 64 Lab 5 PEs (unchanged), per-PE ifmap buffers, column adder trees, 20-bit accumulators, ReLU + requantize, layer controller |
| `rtl/maxpool_engine.v` | 3×3 stride-2 max pooling |
| `tb/tb_conv_layer.v` | self-checking testbench: loads hex, runs the layer, compares every output, prints mismatches and cycles |
| `python/prep_layer_tb.py` | writes the testbench inputs for one real layer or a small synthetic one |
| `sim/run_layer.bat` | Windows / Vivado xsim runner |

## How the engine works (one paragraph per block)

**Row units and columns.** Array row *i* gets one row unit (channel *c*, filter
row *r*, phase *φ*). Its p filter rows are written into all 8 PEs of the row.
Array column *j* computes output row *e0 + j*. All 64 PEs start together with the
same configuration, so they run in lockstep and share one ifmap pointer and one
psum timing.

**Ifmap buffers.** Before each job, every PE's whole ifmap row (E + Su − 1 ≤ 57
values) is copied into its own 64-word buffer, so `ifmap_valid` is always 1 and
no PE can fall out of step. Padding and the stride-4 phases are handled in the
address generator: zeros are written for padded positions.

**Column accumulation.** When the PEs drain, the 8 psums of a column are summed
(19 bits) and added to that column's 20-bit accumulator at address `k·E + x`.
The first unit-group starts from the bias instead of the old value. 20-bit
wrap-around, so the order of the unit-groups cannot matter.

**Post-processing.** After the last unit-group of an (m-group, e-group):
ReLU → `>> out_shift` → saturate to 16 bits → write. Max pooling runs as a
separate pass over the layer output.

## Run it on your PC

1. Small test first (seconds): `run_layer.bat synthetic stride4`
2. A real layer: `run_layer.bat conv3 ILSVRC2012_val_00000001`
   conv3 is about 3.3 M clock cycles. xsim speed on your PC is unknown. Expect minutes to tens of minutes per layer.
3. Expect `LAYER PASS (bit-exact)`.

If you re-run `task1_prepare_model.py` (the Day 3 bias correction changes the
biases and references), re-run these too. The RTL does not change.
