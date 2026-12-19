# Lab 7 — Task 4.1 results

Step 3 (storage efficiency) comes first. Steps 1, 2 and 4 (maximum depth,
and what happens when it no longer fits) follow further down.

## Step 3 — storage efficiency

Ten out-of-context synthesis runs of `bram.v` on xc7a100tcsg324-1, Vivado
2020.1. Primitive counts read from the netlist with `get_cells`, not from the
utilisation report, so they are whole instances rather than tile fractions.

## Measured

| DATA_W | depth | useful bits | primitives | allocated bits | **η** |
|---|---|---|---|---|---|
| 8 | 1024 | 8 192 | 1 × RAMB18 | 18 432 | **44.4 %** |
| 16 | 1024 | 16 384 | 1 × RAMB18 | 18 432 | **88.9 %** |
| 18 | 1024 | 18 432 | 1 × RAMB18 | 18 432 | **100 %** |
| 32 | 1024 | 32 768 | 1 × RAMB36 | 36 864 | **88.9 %** |
| 36 | 1024 | 36 864 | 1 × RAMB36 | 36 864 | **100 %** |
| 8 | 4096 | 32 768 | 1 × RAMB36 | 36 864 | **88.9 %** |
| 16 | 4096 | 65 536 | 2 × RAMB36 | 73 728 | **88.9 %** |
| 18 | 4096 | 73 728 | 2 × RAMB36 | 73 728 | **100 %** |
| 32 | 4096 | 131 072 | 4 × RAMB36 | 147 456 | **88.9 %** |
| 36 | 4096 | 147 456 | 4 × RAMB36 | 147 456 | **100 %** |

![storage efficiency](../sim/bram_size_sweep.png)

*Figure: dotted lines mark η = 100 % and η = 16/18 = 88.9 %. Green bars are
the widths that waste nothing; hatching distinguishes the two depths.*

All ten points were predicted from the primitive aspect-ratio table before the
sweep was run, and all ten matched. The efficiency is not an empirical curve
to be discovered — it is arithmetic forced by the hardware, and the sweep
confirms the model rather than exploring an unknown.

## What the numbers say

**η is never between 88.9 % and 100 %.** Every width lands on one value or the
other, because the RAMB primitive is 18 kbit and the only question is whether
your width divides 18 evenly. 18 and 36 do; 8, 16 and 32 do not, and each
forfeits exactly 2 bits in every 18 — the parity bits the primitive was
designed to carry.

**The worst case is narrow and shallow, not large.** 8 bits × 1024 words
reaches only 44.4 %, because at a depth of 1024 the narrowest shape RAMB18
offers is 1K×18, so ten of the eighteen bit-lanes are simply unused. Make the
same memory four times deeper and η *rises* to 88.9 %, since 4K×9 becomes
available and only one lane in nine goes to waste. Deeper is more efficient,
which is the opposite of the intuition most people start with.

## Two things the synthesis log confirms

**Read-first is real, not just intended.** Every run reports the inferred mode
explicitly:

```
|bram | mem_reg | 4 K x 16(READ_FIRST) | W | R | ... | 0 | 2 |
```

That is Vivado stating that `data_out <= mem[addr]` placed *after* the write in
the same non-blocking block produced a READ_FIRST block RAM. The ordering is
load-bearing; swapping the two statements, or making the read blocking, gives
a different primitive configuration.

**The registered read costs zero flip-flops.** Every run reports `0 LUT, 0 reg`
— the entire design is one or more RAMB primitives and nothing else. Two
things follow. First, `(* ram_style = "block" *)` worked: not a single bit
leaked into distributed LUT RAM. Second, the output register was absorbed into
the primitive's own built-in output latch, so a one-cycle registered read is
free in fabric terms.

## The one optimisation the tool offered and we declined

Every run emits:

```
INFO: [Synth 8-7052] The timing for the instance mem_reg (implemented as a
Block RAM) might be sub-optimal as no optional output register could be
merged into the ram block.
```

Vivado is pointing at `DOREG`, a *second* optional register on the block RAM
output. Enabling it would shorten the clock-to-out path and raise the
achievable frequency, at the cost of making reads take **two** cycles instead
of one.

We did not take it, and the reason is specific rather than general: `bram_if`
derives its acknowledge as `ack <= req`, a one-cycle delay that matches a
one-cycle memory exactly. A two-cycle read would need `ack` delayed by two,
and the whole point of the shared controller is that it never assumes a
latency. The trade is available if Task 2.4 timing turns out tight — add
`DOREG` and deepen the acknowledge pipeline together — but at 100 MHz there is
no need to spend a cycle of latency buying frequency we are not short of.

## Steps 1, 2 and 4 — the largest initialised block RAM

`scripts/sweep_bram_depth.tcl` builds `bram.v` with `$readmemh` init files
from `scripts/gen_init_sweep.py`, then synthesises, places and routes each
depth out of context at 100 MHz. There were 26 points in two passes, all in
`sim/bram_depth_sweep.csv`:

- **Pass 1** (15 points): for each width, the largest power of two, the
  depth that would fill exactly 135 tiles at the widest aspect ratio, and
  twice the first.
- **Pass 2** (11 points): refinement after pass 1 showed the model behind
  the second depth was wrong.

### Results

| DATA_W | **max depth** | useful bits | RAMB36 | BRAM % | LUT | FF | WNS (ns) | η | next depth tried | needs |
|---|---|---|---|---|---|---|---|---|---|---|
| 8 | **524 288** | 4 194 304 | 128 | 94.8 | 144 | 11 | +2.527 | 88.9 % | 540 672 | 136 ✗ |
| 16 | **262 144** | 4 194 304 | 128 | 94.8 | 144 | 10 | +1.699 | 88.9 % | 270 336 | 144 ✗ |
| 18 | **229 376** | 4 128 768 | 126 | 93.3 | 149 | 9 | +3.298 | 88.9 % | 245 760 | 144 ✗ |
| 32 | **131 072** | 4 194 304 | 128 | 94.8 | 152 | 3 | +1.444 | 88.9 % | 135 168 | 160 ✗ |
| 36 | **98 304** | 3 538 944 | 108 | 80.0 | 117 | 3 | +1.160 | 88.9 % | 114 688 | 144 ✗ |

All five largest points meet 100 MHz, with no RAMB18 and no LUT RAM. The
LUTs are the output multiplexers that pick between cascaded tiles. Every
failing point's tile count is in `reports/fail_depth_messages.txt`.

### The rule the sweep found: deep memories are built from 32K × 1 tiles

The plan assumed Vivado would use the widest shape, for example 1K × 36 for
36-bit words, which would allow 135 × 1 024 = 138 240 words. It does not.
All 26 points, passing and failing, follow one formula exactly:

```
RAMB36 tiles = DATA_W × ceil(DEPTH / 32 768)
```

For deep memories, Vivado builds each bit as its own column of RAMB36 tiles
in **32K × 1** mode, cascaded in depth. A remainder smaller than 32K words
still costs a whole extra tile **per bit**. That is why the
"full = exactly 135 tiles" points all failed:

- 8 × 552 960 needed 136 tiles.
- 18 × 262 144 needed 144, not the 128 the 2K × 18 model predicts.
- 36 × 138 240 needed 180.

The rule has consequences:

- **The usable step is 32 768 words.** The largest depth is
  32 768 × floor(135 / DATA_W): 16 × 32K for 8 bits, 8 × for 16, 7 × for 18,
  4 × for 32 and 3 × for 36.
- **η at the maximum is 88.9 % for every width.** A 32K × 1 tile stores
  32 768 bits in a 36 864-bit tile and cannot use the parity bits. So the
  18- and 36-bit advantage measured in step 3 (100 % at depth 1K and 4K)
  **disappears in deep memories**. 36-bit is actually the worst choice for a
  deep RAM: 36 does not divide 135 well, so it stops at 108 tiles (80 %) and
  holds the fewest bits.
- **The largest initialisable memory is about 4.19 Mbit.** That is 128 tiles
  of 32 768 useful bits: 86 % of the device's 4 860 kbit. The rest is parity
  that 32K × 1 cannot use, plus the 7 tiles left over because 135 is not a
  multiple of the width.

Getting closer to 135 tiles or 100 % efficiency would need a different
decomposition, for example hand-instantiating 1K × 36 or 2K × 18 blocks with
an explicit address decoder. That was not tried; the table is what Vivado
does with the inferred RAM as written.

### Step 4 — what Vivado does when the memory no longer fits

**It stops with an error.** It does not fall back to LUT RAM: no point
produced a single `RAMD`/`RAMS` cell. The failure comes in two stages. For
example, 8 × 552 960:

```
CRITICAL WARNING: [Synth 8-7048] Resources of type BRAM have been overutilized
even after performing resource management. Used = 272, Available = 270.

ERROR: [DRC UTLZ-1] Resource utilization: RAMB36E1 over-utilized in Top Level
Design (This design requires more RAMB36E1 cells than are available in the
target device. This design requires 136 of such cell types but only 135
compatible sites are available in the target device. ... If so, please
consider targeting a larger device.)
ERROR: [Vivado_Tcl 4-23] Error(s) found during DRC. Placer not run.
```

1. **Synthesis completes** and only *warns*. It counts in RAMB18 units
   (272 > 270), meaning it knows the design does not fit, but it still writes
   a netlist.
2. **The placer refuses.** The pre-placement DRC `UTLZ-1` checks the RAMB36
   count against the 135 sites, and `place_design` never starts.

So the limit shows up as a hard error at placement, not as a silent change of
memory type. It is easy to miss if you only run synthesis, which is why every
point here was taken through implementation.

## Consequence for the accelerator

The XC7A100T has 135 RAMB36 equivalents, about 4 860 kbit. On a CNN or SNN
accelerator this is the resource that runs out first, well before the LUTs or
the DSPs.

For 8-bit quantised weights or activations, storing one value per word is the
44 % case. Packing four 8-bit values into a 36-bit word reaches 100 % and more
than doubles what fits on chip, as long as the memory is shallow enough to
stay in the wide aspect ratios. The depth sweep above shows that a single
deep inferred RAM ends up in 32K × 1 tiles at 88.9 % whatever the width. So
many small banks, which is what a PE-array scratchpad naturally is, are more
efficient than one big buffer. Given the Task 1 measurement that DDR2 runs an
order of magnitude slower than block RAM, that packing decision is often the
difference between a working set that stays on chip and one that does not.
