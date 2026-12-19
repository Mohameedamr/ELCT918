# Lab 7 — Task 1: bringing up the DDR2

The riskiest task in the lab, and almost all of the risk is in two IP wizards
rather than in any RTL. Get the settings right and it works; get one wrong and
you get a design that builds and then sits there never calibrating, with no
message telling you why.

## The design

```
mem_ctrl  ->  ddr_if  ->  ram2ddr  ->  MIG "ddr"  ->  DDR2 chip
mem_ctrl  ->  bram_if ->  bram                              (Task 2)
```

The same `mem_ctrl` drives both memories, with the same six data patterns and
the same cycle counters. Only the adapter differs. That is what makes the
bandwidth comparison in Task 1.4 a measurement of the two memories rather than
of two different controllers.

`ddr_if.v` does two things `bram_if.v` did not have to:

**It crosses clock domains.** `ram2ddr` runs its state machine in the MIG's
`ui_clk` domain — 150 MHz for a 300 MHz memory clock at a 2:1 PHY ratio — not
in our 100 MHz domain. Its own header says `ram_ack_o` must pass through two
flops before use, and `calib_o` likewise. `ddr_if` does that. The signals
going the other way are already synchronised inside the wrapper, as one bus,
so address, data and enables cannot skew against each other.

**It speaks the wrapper's protocol.** `ram2ddr` does not want a plain
handshake. It wants the address and data presented with every enable
*inactive* for a setup period, and only then the enables asserted:

```
setup   drive ram_a / ram_dq_i, CEN = OEN = WEN = 1, wait GAP cycles and
        until ack is low
access  assert CEN and (WEN to write | OEN to read), hold until ack rises;
        for a read, sample ram_dq_o now
release enables back to 1
```

`ddr_if` runs that internally and shows `mem_ctrl` the same four-phase port
`bram_if` does, so the controller needs no knowledge of either memory.

There is also a timeout. If an access never acknowledges, the bus is released
and `LED[4]` lights. A hung DDR2 is the most common failure in this lab, and a
design that freezes silently tells you nothing about why.

---

## Step 1 — the Clocking Wizard

**Scripted.** `scripts/create_ddr_project.tcl` creates the project
(`vivado_ddr/ddr_sweep.xpr`), adds the sources from Step 3, and generates
`clk_wiz_0` with exactly the settings below. Run it once from the Tcl
Console with no project open, then go straight to Step 2:

```
source {C:/Users/alsaad/Documents/GitHub/ELCT918/Lab7 assignment/scripts/create_ddr_project.tcl}
```

By hand instead: IP Catalog → **Clocking Wizard**. Component name must be **`clk_wiz_0`**.

| setting | value |
|---|---|
| Primary input clock | 100.000 MHz |
| `clk_out1` | **200.000 MHz** → feeds ram2ddr / MIG |
| `clk_out2` | 100.000 MHz → everything else |
| Reset type | Active High |
| `locked` output | **enabled** |

**`clk_out1` must be 200 MHz.** The MIG's internal PLL multiplies up from
`sys_clk_i`, and from 100 MHz it cannot reach the 800 MHz minimum VCO
frequency — implementation fails with a PLL error that never mentions the
clock. 200 MHz is also what IDELAYCTRL needs, because the MIG is configured to
take its reference clock from the system clock.

## Step 2 — the MIG

First get the pin-out file. The DDR2 wiring on the Nexys 4 DDR is fixed, and
entering ~60 pins by hand is both tedious and a reliable source of a board
that never calibrates. Digilent publish it: **`mig.prj`** from the
**vivado-boards** repository, at `new/board_files/nexys4_ddr/<rev>/mig.prj`.
You may already have it from the tutorial.

IP Catalog → **Memory Interface Generator (MIG 7 Series)**. Component name
must be **`ddr`** — `ram2ddr_fixed.vhd` declares `component ddr` and
instantiates it by that name, so anything else fails to elaborate.

| page | setting | value |
|---|---|---|
| | Create Design, AXI4 interface | **unticked** (native interface) |
| Memory | Memory Type | DDR2 SDRAM |
| | **Clock Period** | **3333 ps** (300 MHz memory clock) |
| | PHY to Controller Clock Ratio | **2:1** |
| | Memory Part | **MT47H64M16HR-25E** |
| | Data Width | **16** |
| | Data Mask | **enabled** |
| | Ordering | **Strict** |
| Memory Options | **Input Clock Period** | **5000 ps (200 MHz)** |
| FPGA Options | System Clock | **No Buffer** |
| | Reference Clock | **Use System Clock** |
| | System Reset Polarity | **ACTIVE LOW** |
| | Internal Vref | **on** |
| | XADC Instantiation | **Disabled** |
| IO Planning | Pin planning | **Fixed Pin Out** |
| Pin Selection | | **Read XDC/UCF** → `mig_pinout/nexys4ddr_ddr2_pins_FOR_MIG_WIZARD_ONLY.xdc` → **Validate** |
| System Signals | | all **No connect** |

**The pin page reads an XDC or UCF file, not a `.prj`.** A `.prj` holds the
*entire* MIG configuration: clock periods, ratio, options, and pins. It is
loaded differently, and it brings Digilent's settings with it. If the
tutorial gave you only `mig.prj`, its pin list can be converted to an XDC
that the Read XDC/UCF button accepts. Do not load it whole, because its
clock settings may not match this design. No Nexys 4 DDR pin file ships with
Vivado 2020.1. Only Xilinx's own boards are in `data/boards`.

The page names above are those of MIG 7 Series in Vivado 2020.1. The input
clock period is on the **Memory Options** page, and the system clock,
reference clock, reset, Vref and XADC are on **FPGA Options**.

### The one that catches people

**Input Clock Period is 5000 ps, not 3333 ps.** The tutorial slides
contradict themselves here: slide 7 says 5000 ps and slides 11 and 13 say
3333/3332 ps. Slide 7 is correct, and the starter README agrees.

The reasoning, so you can defend it rather than quote it: **3333 ps is the
*memory* clock period** (300 MHz), which belongs in the Memory page. The
System page asks what you are feeding into `sys_clk_i`, and that is
`clk_out1` from the Clocking Wizard, which is 200 MHz — 5000 ps. Setting
`Reference Clock = Use System Clock` pins it further, because IDELAYCTRL
requires 200 MHz ±10 MHz. The 3333 ps figure has simply leaked into the
wrong row of the slide.

Two settings that must agree with the RTL: **XADC Disabled**, because
`ddr_sweep_top` ties `device_temp_i` to zero; and **System Reset ACTIVE LOW**,
because `ram2ddr` takes an active-high `rst_i` and inverts it internally for
the MIG.

## Step 3 — the project

Already done if you ran `create_ddr_project.tcl`: only the MIG needs adding.
Sources to add by hand otherwise:

```
rtl/ram2ddr_fixed.vhd      (VHDL -- from the tutorial starter files)
rtl/ddr_if.v
rtl/mem_ctrl.v
rtl/ddr_sweep_top.v
constraints/nexys4ddr_ddr.xdc
```

Plus the two IP you just generated. Set **`ddr_sweep_top`** as top.

Do **not** add `top.v`, `ddr_test_top.v`, `BRAM_top.v`, `bram_sweep_top.v` or
`pe_array.v` — several of them are alternative top levels with the same port
names, and Vivado will cheerfully pick the wrong one.

**Do not constrain the `ddr2_*` pins.** `nexys4ddr_ddr.xdc` deliberately has
none: the MIG generates its own, including byte-group placement and DQS
termination. Duplicates produce conflicting-constraint errors, and if they
differ at all you get a design that calibrates on one board and not another.

## Step 4 — run it, short range first

Program the board, then:

| switch | set to | meaning |
|---|---|---|
| SW[2:0] | `101` (SW0, SW2 up) | pattern 5 = address-as-data |
| SW[3] | up | write pass |
| SW[4] | up | read pass |
| SW[5] | down | run once |
| SW[8] | down | show write cycles |
| **SW[9]** | **down** | **short range: 2^20 words (2 MiB)** |

Press CPU RESET. Watch `LED[3]` — that is MIG calibration, and it should light
within a few hundred milliseconds. The sweep starts by itself the moment it
does, so the cycle counters never include calibration time.

The short range finishes in well under a second. Expect:

- `LED[3]` lit — calibrated
- `LED[1]`, `LED[2]` lit — done and PASS
- `LED[4]` dark — no timeout
- `LED[15:8]` dark — no mismatches

**Now read the cycle count and divide.** The displayed hex ÷ 2^20 is your
cycles per access. The tutorial quotes roughly 300 ns per 16-bit word, which
at 100 MHz is about 30 cycles — so expect something near `0x01E0_0000`
(31.4 M cycles).

That number matters before you run the full sweep, because `wr_cycles` is 32
bits and a 2^26-word pass overflows above about 64 cycles per access. If the
short range says 30, the full sweep is safe. If it says 80, the full-sweep
figure will have wrapped and you must compute bandwidth from the short range
instead.

Then flip **SW[9] up** and press CPU RESET for the real Task 1.3 run over all
128 MiB. **It takes about 20 seconds per pass, 40 seconds for both.** The
board is not hung; `LED[0]` stays lit while it works.

## Step 5 — the Task 1.4 numbers

**Measured bandwidth**, from the displayed cycle count:

```
bytes = 2^26 words x 2 B = 134 217 728 B
time  = cycles x 10 ns
BW    = bytes / time
```

At ~30 cycles per access that is about **6.7 MB/s**.

**Theoretical**, as the brief defines it:

```
B = f_mem x 2 x w = 300 MHz x 2 x 2 B = 1200 MB/s
```

So the gap is a factor of roughly **180×**, and explaining it is the real
content of Task 1.4. Four causes, in order of size:

1. **One word per access, no bursts.** DDR2 transfers a burst of 4 or 8 words
   per command. This controller asks for one 16-bit word at a time, so the
   burst machinery is paid for and thrown away.
2. **Row activate and precharge on every access.** Sequential addresses would
   normally hit an open row; a wrapper that closes the page each time pays
   tRCD and tRP every single word.
3. **The four-phase handshake.** The same six-cycle overhead Task 2 measured
   on the block RAM, plus the `GAP` setup cycles.
4. **Clock domain crossing.** Two flops each way between the 100 MHz user
   domain and the 150 MHz `ui_clk`.

The honest conclusion: 1200 MB/s is what the *pins* can carry; 6.7 MB/s is
what this *access pattern* achieves. They differ by the factor you would
expect when every access is a single word with full page-open overhead, and
closing most of that gap is what a real memory controller does.

That is also the number that justifies everything in Lab 5: compared with the
block RAM's 66.7 MB/s measured through the identical controller, DDR2 is
**ten times slower**, which is exactly why a row-stationary dataflow loads a
working set once and then reads it from on-chip memory every cycle.

## For the report

- MIG summary page (screenshot)
- Clocking Wizard settings (screenshot)
- utilisation of the MIG alone
- timing summary, WNS
- board photo: `LED[3]`, `LED[1]`, `LED[2]` lit, display showing the cycles
- measured read and write bandwidth, with the comparison and the explanation
  of the gap

## If it does not calibrate

`LED[3]` never lighting is the classic symptom. In order of likelihood:

1. **Input Clock Period set to 3333 ps instead of 5000 ps.** Regenerate the
   MIG.
2. **`clk_out1` is not 200 MHz.** Check the Clocking Wizard.
3. **`ddr2_*` pins constrained in your XDC as well as the MIG's.** Remove
   yours.
4. **Wrong `mig.prj`,** or the pin-out entered by hand.
5. **`rst_i` polarity.** `ram2ddr` wants active high and inverts internally;
   the MIG must be set ACTIVE LOW.

**Found on the board: timeout at address 0, but only after CPU RESET.**
CPU_RESETN also resets `clk_wiz_0`, which stops every clock, the MIG's
`ui_clk` included. The MIG's `init_calib_complete` clears synchronously, so
it stayed at its old `1` until `ui_clk` restarted. The 100 MHz domain came
back first, saw that stale "calibrated", and launched the first write while
the MIG was re-calibrating. That write outlasted `ddr_if`'s 655 µs timeout.
The debug LEDs showed it directly: `LED[6:5]` = 2 (no ack), wrapper idle,
`app_rdy` and `app_wdf_rdy` high afterwards, and address 0 on the display.
Straight after programming it always passed, because every register starts at
0. Fix in `ddr_sweep_top`: the sweep starts only on a *fresh* calibration,
seen low and then high again after reset (`ddr_ready_fresh`, which also drives
`LED[3]`).

If `LED[4]` lights for any other reason, calibration succeeded but an access never
acknowledged — that is a handshake problem in `ddr_if`, not a MIG problem, and
the short range plus an ILA on `ram_cen`/`ram_ack_o` will show it in seconds.
