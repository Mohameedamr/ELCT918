# Lab 7 — Task 4.1: how much memory actually fits

## The question

"Sweep the BRAM size and find the maximum." Taken literally that is one number,
and a boring one. The useful version of the question is: **when you ask for
N bits of block RAM, how many bits does the FPGA actually spend?** The answer is
almost never N, and the gap is not random.

## Why there is a gap at all

The Artix-7 block RAM primitive is **18 kbit, not 16 kbit**:

| primitive | total bits | aspect ratios available |
|---|---|---|
| RAMB18E1 | 18 432 | 16K×1, 8K×2, 4K×4, 2K×9, 1K×18 |
| RAMB36E1 | 36 864 | 32K×1, 16K×2, 8K×4, 4K×9, 2K×18, 1K×36 |

Those two extra bits in every eighteen are there because the primitive was
designed with **parity** in mind — one spare bit per byte. If you instantiate a
16-bit memory, the hardware still allocates 18 bits per word and the two parity
bits sit unused. You pay for them whether or not you use them.

So the storage efficiency is

```
eta = (DATA_W x DEPTH) / (bits physically allocated)
```

and for any power-of-two width the arithmetic is forced: 16/18 = **88.9 %**,
with no way to recover the missing 11.1 %.

## Predicted results — check the sweep against these

These follow from the aspect-ratio table above. If Vivado disagrees, the
measurement wins and the interesting question becomes *why* it chose a
different configuration.

**DEPTH = 1024**

| DATA_W | primitive used | useful bits | allocated | η |
|---|---|---|---|---|
| 8 | 1 × RAMB18 (1K×18) | 8 192 | 18 432 | **44.4 %** |
| 16 | 1 × RAMB18 (1K×18) | 16 384 | 18 432 | **88.9 %** |
| 18 | 1 × RAMB18 (1K×18) | 18 432 | 18 432 | **100 %** |
| 32 | 1 × RAMB36 (1K×36) | 32 768 | 36 864 | **88.9 %** |
| 36 | 1 × RAMB36 (1K×36) | 36 864 | 36 864 | **100 %** |

**DEPTH = 4096**

| DATA_W | primitive used | useful bits | allocated | η |
|---|---|---|---|---|
| 8 | 1 × RAMB36 (4K×9) | 32 768 | 36 864 | **88.9 %** |
| 16 | 2 × RAMB36 (4K×9) | 65 536 | 73 728 | **88.9 %** |
| 18 | 2 × RAMB36 (4K×9) | 73 728 | 73 728 | **100 %** |
| 32 | 4 × RAMB36 (4K×9) | 131 072 | 147 456 | **88.9 %** |
| 36 | 4 × RAMB36 (4K×9) | 147 456 | 147 456 | **100 %** |

Two things to notice, and they are the whole point of the task:

1. **Widths that are multiples of 9 reach 100 %.** 18 and 36 are exactly two
   and four bytes-plus-parity. Nothing is wasted. Every power-of-two width
   lands on 88.9 % instead.
2. **The worst case is a narrow memory in a deep primitive.** 8 bits × 1024
   words wastes more than half the primitive, because at a depth of 1024 the
   narrowest configuration RAMB18 offers is ×18. Make it deeper and the
   efficiency *improves*, which is the opposite of what intuition suggests.

## The design conclusion for the project

This is not trivia — it changes how you size a datapath. If you are storing
8-bit activations or weights for the accelerator, **do not store them one per
word.** Pack two 8-bit values into a 16-bit word, or better, pack four into a
36-bit word and get 100 % efficiency instead of 44 %. The block RAM count on
the Artix-7 is 135 RAMB36 equivalents and it is the resource that will run out
first on an accelerator, long before the LUTs do.

For an 8-bit quantised network that is the difference between fitting the
weights on chip and going to DDR2 for them — which, from the Task 1 bandwidth
measurement, costs you roughly an order of magnitude.

## Cross-check against the tutorial

Tutorial 4, slide 23, gives three measured data points. The predictions above
agree with all three:

| memory | tutorial says | predicted here |
|---|---|---|
| 1024 × 16 | 1 × RAMB18 | 1 × RAMB18 ✓ |
| 2048 × 16 | 1 × RAMB36 | 1 × RAMB36 ✓ |
| 4096 × 16 | 2 × RAMB36 | 2 × RAMB36 ✓ |

**Why Vivado reports "0.5" and this script does not.** The utilisation report
counts *Block RAM Tiles*, and a 36 kbit tile can be split into two independent
18 kbit halves, so a single RAMB18 is reported as half a tile. This script
counts primitive instances instead (`get_cells` filtered on `REF_NAME`), which
gives whole numbers and is what the efficiency calculation needs. Expect the
two to differ by a factor of two on the RAMB18 rows — that is not an error.

**The trap slide 23 warns about cannot happen here.** The tutorial's build
declared `mem [0:4096]` with a 10-bit address, so only 1024 of the 4097 words
were reachable and Vivado trimmed the rest — reporting 0.5 tiles for what
looked like a 4096-word memory. `bram.v` derives the address width from the
depth:

```verilog
localparam integer ADDR_W = $clog2(DEPTH);
... reg [DATA_W-1:0] mem [0:DEPTH-1];
```

An inconsistent address/depth pair is unrepresentable, and `[0:DEPTH-1]` is
exactly DEPTH words rather than DEPTH+1. Worth one line in the report: the
parameterisation is not just convenience, it removes a class of silent bug.

## How to run it

The maximum total block RAM on the XC7A100T is **4 860 kbit** (135 × 36 kbit).
The sweep deliberately stays well under that, because the aim is to measure
efficiency per primitive, not to find the point where implementation fails.

From a command prompt in the `Lab7 assignment\sim` folder:

```
vivado -mode batch -source ../scripts/sweep_bram_size.tcl
```

Ten synthesis runs, each a few seconds — about two minutes in total. It writes:

- `bram_size_sweep.csv` — one row per design point, open it in Excel
- `util_bram_w<W>_d<D>.rpt` — the full utilisation report for each point

The console prints a line per point as it goes, so you can watch it.

### For the report

- the CSV, as a table
- a bar chart of η against DATA_W, with the two depths side by side — the
  100 % bars at 18 and 36 make the point better than any paragraph
- one `util_bram_*.rpt` screenshot showing the Block RAM Tile row, as evidence
  the numbers came from Vivado and not from arithmetic

### If you want the real maximum as well

Change the last depth in `scripts/sweep_bram_size.tcl` from `4096` to something
like `65536` and run again. At DATA_W=36 that asks for 2 304 kbit, roughly half
the device. Push it until synthesis reports it cannot allocate enough block RAM
— that failure message is a legitimate result and worth one line in the report,
because it tells you the real ceiling for the accelerator's on-chip weight
storage.

## One change to `bram.v`

`INIT_FILE` now defaults to `""` instead of `"init.mem"`. The sweep synthesises
`bram` on its own with no preload file present, and a `$readmemh` pointing at a
missing file produces a warning on every one of the ten runs. Nothing else is
affected: `tb_bram` passes its filename explicitly, and `bram_if` passes `""`.
