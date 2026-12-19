# Lab 7 — Task 2: on-chip block RAM

**Status: RTL and simulation complete, verified against a cycle-accurate model.
Your job is to run it and collect the numbers.**

---

## What Task 2 actually asks

Four sub-tasks, and they build on each other:

| | Question | Deliverable |
|---|---|---|
| 2.1 | Can you write a BRAM that is not hard-coded to one width? | `bram.v` with parameters |
| 2.2 | Does the memory itself work? | `tb_bram.v` says PASS |
| 2.3 | Does it work when real traffic hits it? | `tb_mem_ctrl_bram.v` + the board say PASS |
| 2.4 | How fast, how big, how much power? | cycle count → bandwidth; utilisation; power report |

The thing worth understanding before you run anything: **2.3 is the only task
that needs a controller, and that controller is the same one Task 1 will use
for DDR2.** That is deliberate. If the BRAM and the DDR2 are measured by two
different controllers, the bandwidth comparison in the report means nothing,
because you would be measuring the controllers and not the memories. One
controller, two memories, same patterns — that is the whole experimental
design of this lab.

---

## The files

```
rtl/bram.v              the memory. DATA_W / DEPTH / INIT_FILE parameters
rtl/bram_if.v           gives the BRAM a req/ack handshake (ram2ddr already has one)
rtl/mem_ctrl.v          the traffic generator + checker + cycle counter
rtl/bram_sweep_top.v    Nexys 4 DDR top level, 32-bit x 16384

tb/tb_bram.v            4 tests on the memory alone
tb/tb_mem_ctrl_bram.v   6 data patterns through the controller

sim/run_modelsim_lab7.do        runs both testbenches
constraints/nexys4ddr_bram.xdc  pins for the board build
scripts/gen_init.py             makes the $readmemh preload files
scripts/model_mem_ctrl.py       Python model -- predicts the answers
mem/init_w16_d4096.mem          preload file for tb_bram
```

### Why `bram_if.v` exists

`ram2ddr` answers a request with an acknowledge, because DDR2 takes an
unpredictable number of cycles (refresh, row activation, bank conflicts). The
block RAM always takes exactly one cycle, so it has no handshake at all. Rather
than write two controllers, `bram_if` wraps the BRAM in the handshake DDR2
already speaks:

```
  req  ___|-------------|_________
  ack  _______|-------------|_____
```

`ack` is simply `req` delayed by one clock, which is exactly when the BRAM
output register holds valid data. Twelve lines of code, and the controller now
has no idea which memory it is talking to.

### Why the controller regenerates data instead of storing it

`mem_ctrl` writes `pat(addr, pattern, lfsr)` and on the read pass compares
against `pat(addr, pattern, lfsr)` computed again. It never keeps a copy of
what it wrote. That matters for Task 1: a 128 MiB DDR2 sweep cannot keep a
shadow copy anywhere on the FPGA. The LFSR is reset to the same seed at the
start of each pass so the pseudo-random pattern is reproducible.

---

## Step 1 — generate the preload file (30 seconds)

Open a command prompt in the `Lab7 assignment` folder:

```
python scripts\gen_init.py --width 16 --depth 4096
```

This writes `mem\init_w16_d4096.mem`. Check the first three lines are
`beef`, `cafe`, `0002`. The testbench computes the same rule independently, so
if the generator and the testbench ever disagree you get a FAIL rather than a
silent pass — that is the point of duplicating the rule.

## Step 2 — run ModelSim (2 minutes)

In ModelSim: `File > Change Directory` to the `sim` folder, then in the
transcript:

```
do run_modelsim_lab7.do
```

**Expected output.** Test 1:

```
 tb_bram  --  DATA_W=16  DEPTH=4096  ADDR_W=12
Test 1: preloaded contents, all 4096 addresses
Test 2: write then read back
Test 3: read-first behaviour during a write
Test 4: neighbouring addresses unchanged
 PASS -- all checks OK
```

Test 2 — these numbers are predicted by `model_mem_ctrl.py`, so they should
match exactly:

```
 pattern 0 (zeros      ): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 pattern 1 (ones       ): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 pattern 2 (alternating): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 pattern 3 (55/AA      ): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 pattern 4 (LFSR       ): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 pattern 5 (address    ): PASS     wr=  6144 rd=  6144   read BW = 66.7 MB/s
 ALL PATTERNS PASS
```

**Screenshot both blocks.** They go in the report as the Task 2.2 and 2.3
evidence.

### Test 3 is the one to understand before the viva

"Read-first" means: while a write is happening to address A, the output shows
the **old** contents of A, not the new ones. That is not a bug, it is what the
Xilinx block RAM primitive does by default, and it is why `bram.v` is written
as

```verilog
always @(posedge clk) begin
    if (w_en) mem[addr] <= data_in;
    data_out <= mem[addr];      // non-blocking: reads the OLD value
end
```

Both statements are non-blocking, so both right-hand sides are evaluated before
either assignment lands. If you wrote `data_out = mem[addr]` with a blocking
assignment instead, you would get write-first behaviour, a different BRAM
configuration, and possibly a different resource count. Nour may well ask why
those assignments are in that order.

## Step 3 — the board build (15 minutes)

New Vivado RTL project, part **xc7a100tcsg324-1**:

- add sources: `rtl/bram.v`, `rtl/bram_if.v`, `rtl/mem_ctrl.v`, `rtl/bram_sweep_top.v`
- add constraints: `constraints/nexys4ddr_bram.xdc`
- set `bram_sweep_top` as top
- Generate Bitstream, then program the board

**Switch settings for the Task 2.3 self test:**

| switch | set to | meaning |
|---|---|---|
| SW[2:0] | `101` (SW0 and SW2 up) | pattern 5 = address-as-data |
| SW[3] | up | write pass on |
| SW[4] | up | read pass on |
| SW[5] | down | run once, do not loop |
| SW[8] | down | show write cycles |

Press **CPU RESET**. The sweep starts automatically and takes about 1 ms, so
it is finished before you let go of the button.

**What you should see:**

- `LED[1]` on — done
- `LED[2]` on — **PASS**
- `LED[15:8]` all off — zero mismatches
- seven-segment showing `00018000` — that is 98304 in hex, the write-pass
  cycle count. Flip SW[8] up and the read pass shows the same number.

`98304` is not a magic number: it is 16384 words × 6 cycles. The model
predicted it before the board was ever programmed. If your display shows
something else, the controller is not doing what you think it is.

Use pattern 5 (address-as-data) for the correctness run, because it is the only
pattern that catches a stuck or swapped address bit. All-zeros would pass
happily on a memory whose address lines were shorted together.

## Step 4 — the Task 2.4 numbers

**Bandwidth.** From the cycle count on the display:

```
read bandwidth = 16384 words x 4 bytes / (98304 cycles x 10 ns) = 66.7 MB/s
```

Write that down, and write down the honest observation that goes with it: the
block RAM can deliver **one 32-bit word per cycle = 400 MB/s**. You measured
66.7. The factor of six is the four-phase handshake, not the memory. You know
this is the explanation rather than a guess because the cycle counter says
exactly 6.0 cycles per access and the protocol needs four of them minimum
(assert, acknowledge, release, de-acknowledge) plus one each for the registered
address and the registered data.

That is the right thing to report, and it is also the reason the DDR2
comparison in Task 1 is still fair: both memories pay the same six-cycle
overhead, so the difference you measure between them is genuinely the memory.

**Utilisation.** `Reports > Report Utilization` after implementation. Record
RAMB36E1 and RAMB18E1 counts, LUTs, FFs. Expect 16 × RAMB18 or 8 × RAMB36 for
16384 × 32 bits.

**Timing.** `Reports > Report Timing Summary`. Record WNS. Remember what Lab 5
taught: one relaxed run does not give you Fmax. If you want Fmax, tighten the
period in the XDC and re-implement until WNS goes negative. 100 MHz will pass
with large slack here.

**Power.** `Reports > Report Power`. Note the BRAM row specifically, not just
the total — Task 3 is going to compare that number against DDR2.

---

## What to screenshot for the report

1. ModelSim Test 1 — the four PASS lines
2. ModelSim Test 2 — the six pattern lines
3. Vivado utilisation table (BRAM row visible)
4. Vivado timing summary (WNS visible)
5. Vivado power report (BRAM row visible)
6. The board: LED[2] lit, seven-segment reading `00018000`

---

## Next: Task 4.1

Same `bram.v`, synthesised five times at DATA_W = 8, 16, 18, 32, 36, to find
out how many RAMB primitives each width costs and how much of each primitive is
wasted. The interesting part is that 18 and 36 come out **more** efficient than
16 and 32, because the Xilinx block RAM is 18 kbit wide, not 16 — those two
extra bits per nine were designed as parity bits and a 16-bit memory simply
throws them away.
