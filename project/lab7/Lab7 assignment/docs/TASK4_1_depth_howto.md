# Lab 7 — Task 4.1 (steps 1, 2, 4): the block RAM ceiling

The efficiency study in `RESULTS_4_1.md` answered step 3. This covers the rest:
**how deep can the memory go before it stops fitting, and what does Vivado do
when it doesn't?**

## Why this needs a different sweep

Three things make it a separate experiment rather than more rows in the same
table.

**It has to be implemented, not just synthesised.** Step 2 asks for WNS at
100 MHz, and slack only means something after place and route. More
importantly, "does it fit" is a *placement* question — synthesis will happily
infer 256 block RAMs on a device that has 135, because it isn't checking the
device inventory yet.

**It has to be out of context.** At DATA_W = 36 the memory has `data_in`,
`data_out` and a 19-bit address: about 93 ports. The CSG324 package offers 210
usable I/O, so a top level with real pins would survive — but it would be
measuring the pinout, not the memory. `-mode out_of_context` takes I/O out of
the question entirely.

**The init file is part of the experiment.** Step 1 says the largest memory
that can be *initialised with `$readmemh`* and implemented. So the depths are
not round numbers chosen for neatness; they come from the device's real
geometry.

## Where the depths come from

A RAMB36E1 is 36 kbit and can be configured 32K×1, 16K×2, 8K×4, 4K×9, 2K×18
or 1K×36. The widest mode that still covers your data width fixes how many
words one tile holds:

| DATA_W | mode used | words / tile | 135 tiles |
|---|---|---|---|
| 8 | 4K × 9 | 4096 | 552 960 |
| 16 | 2K × 18 | 2048 | 276 480 |
| 18 | 2K × 18 | 2048 | 276 480 |
| 32 | 1K × 36 | 1024 | 138 240 |
| 36 | 1K × 36 | 1024 | 138 240 |

Three points per width:

| label | depth | tiles | BRAM |
|---|---|---|---|
| **fit** | largest power of two ≤ 135 tiles | 128 | 94.8 % |
| **full** | exactly 135 tiles | 135 | 100.0 % |
| **over** | 2 × fit | 256 | 189.6 % |

Fifteen points. The `over` points are *supposed* to fail — that is what step 4
is asking about — so every point is wrapped in `catch` and the failure text is
kept.

## How to run it

**1. Generate the init files** (about a minute, ~27 MB):

```
cd /d "C:\Users\alsaad\Documents\GitHub\ELCT918\Lab7 assignment"
python scripts\gen_init_sweep.py --list
python scripts\gen_init_sweep.py
```

Run `--list` first to see the plan. **Do not commit these files** — keep the
generator and one small sample in git and run `--clean` when you're done. The
brief asks for the init-file *generator* among the deliverables, not 27 MB of
hex.

**2. Run the sweep.** Vivado Tcl Console, welcome screen, no project open:

```
cd {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/sim}
source ../scripts/sweep_bram_depth.tcl
```

Each point is synthesised, optimised, placed and routed. Expect a few minutes
per point and roughly **an hour and a half in total** — start it and go and do
something else. Output goes to `bram_depth_sweep.csv` as it runs, flushed after
every point, so you can watch progress in the file and nothing is lost if you
stop it early.

One implementation detail worth knowing, in case you are ever puzzled by it:
the script writes a small `bram_point.v` wrapper per point with the init
filename as a **literal string**, rather than passing it through
`synth_design -generic`. String generics behave inconsistently across Vivado
releases; a literal in a generated wrapper always works, and the wrapper is
itself a record of exactly what was built.

## What I expect to happen

Write your own prediction down first. The efficiency sweep matched its
prediction ten times out of ten, so the interesting outcome here is a *miss*.

**`fit` (94.8 %) should pass.** 128 of 135 tiles, with routing resources to
spare. WNS should be comfortably positive, though probably tighter than the
small memories in the efficiency sweep: a 128-tile memory is physically spread
across the die, and the address and data nets have to reach all of it.

**`full` (100.0 %) may well fail, and that is a real result.** Using every
block RAM on the device leaves the placer nothing to work with — no spare tile
to relieve a congested region. If it fails, the lesson is that the *usable*
ceiling is below the datasheet ceiling, which is worth more than a number.

**`over` (189.6 %) must fail, and the question is where.** My prediction: not
at synthesis but at **`place_design`**, with a message of the form

```
ERROR: [Place 30-640] Place Check : This design requires more
RAMB36/FIFO36E1 cells than are available in the target device.
```

The reasoning: synthesis infers memories without consulting the device
inventory, so it will build all 256 tiles quite happily. The placer is the
first stage that knows there are only 135.

**And it should *not* silently fall back to LUT RAM** — because `bram.v`
carries `(* ram_style = "block" *)`, which forbids that. The sweep checks for
exactly this: if any `RAMD*`/`RAMS*` primitives appear, the CSV note column
says `fell back to LUT RAM` and my prediction was wrong.

## The variant that makes step 4 a complete answer

Step 4 asks: *"error, LUT RAM, or something else?"* The sweep above answers one
half. To get the other half, delete one line from `rtl/bram.v`:

```verilog
(* ram_style = "block" *) reg [DATA_W-1:0] mem [0:DEPTH-1];
```

Without the attribute, Vivado is free to choose, and at `over` depth it should
spill into distributed LUT RAM instead of erroring — slower, far more LUTs,
but it builds. Run one `over` point each way and you can show both branches of
the question with evidence.

Do it on a copy rather than in place, and put the attribute back afterwards:
every other build in this lab depends on it.

## For the report

- `bram_depth_sweep.csv` as a table: depth, tiles, BRAM %, LUT, WNS, status
- the largest working depth per width, as the answer to step 1
- **a screenshot of the actual failure message**, not a description of it —
  step 4 says *show* the message, and `reports/fail_depth_*.txt` has the full
  text of each one
- which stage failed (synthesis, opt, place or route), because that is the
  substance of the answer
- whether `full` at 100 % placed, and if not, what that says about the gap
  between the datasheet limit and the usable limit
- the `ram_style` comparison, if you run it
