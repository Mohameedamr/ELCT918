# Lab 7 — Task 2 results

`bram_sweep_top`: a 32-bit × 16384-word block RAM driven through a four-phase
handshake by `mem_ctrl`, implemented on the Nexys 4 DDR (xc7a100tcsg324-1),
Vivado 2020.1, 100 MHz.

## 2.2 / 2.3 — correctness

**ModelSim.** `tb_bram` passes all four checks (preloaded contents at every
one of 4096 addresses, write-then-read, read-first during a write, neighbours
undisturbed). `tb_mem_ctrl_bram` passes all six data patterns — zeros, ones,
alternating, 0x55/0xAA, LFSR and address-as-data — with `wr = rd = 6144`
cycles each at DEPTH = 1024.

**Board.** Pattern 5 (address-as-data), write and read passes enabled:

| indicator | observed | meaning |
|---|---|---|
| LED[0] | off | not busy — the sweep finished |
| LED[1] | **on** | done |
| LED[2] | **on** | **PASS** |
| LED[15:8] | off | error count zero |
| display | **00018000** | 98 304 cycles |

98 304 = 16 384 words × 6 cycles. The Python model in
`scripts/model_mem_ctrl.py` predicted exactly this before any RTL was
simulated, ModelSim then reproduced it at DEPTH = 1024 (6144 = 1024 × 6), and
the hardware agrees. Three independent routes to the same number.

Address-as-data is the right pattern for the correctness run because it is the
only one that catches a stuck or swapped address line — an all-zeros pattern
would pass happily on a memory whose address bits were shorted together.

## 2.4 — resources, timing, power

### Utilisation

| resource | used | available | % |
|---|---|---|---|
| Slice LUTs | 183 | 63 400 | 0.29 |
| — LUT as Logic | 182 | 63 400 | 0.29 |
| — LUT as Memory | 1 | 19 000 | <0.01 |
| Slice Registers | 242 | 126 800 | 0.19 |
| **Block RAM Tile** | **16** | 135 | **11.85** |
| — RAMB36E1 | 16 | | |
| — RAMB18E1 | 0 | | |

**This is Task 4.1 showing up in a real design.** 16 384 words × 32 bits is
524 288 useful bits. Sixteen RAMB36 tiles is 16 × 36 864 = 589 824 allocated
bits, so

```
eta = 524288 / 589824 = 88.9 %
```

— exactly the figure the efficiency sweep predicted for any power-of-two data
width, and for the same reason: 32 bits occupy a 36-bit lane and the four
parity bits are paid for but unused. Had the memory been 36 bits wide it would
have used the same 16 tiles and wasted nothing.

Vivado chose 1K × 36 as the aspect ratio: 16 384 ÷ 1024 = 16 tiles, all
RAMB36, no RAMB18.

The controller itself is almost free — 183 LUTs and 242 flip-flops for the
FSM, the pattern generator, the LFSR, the cycle counters and the
seven-segment scanner together.

### Timing

| | value |
|---|---|
| WNS | **+2.139 ns** |
| failing endpoints | 0 of 923 |
| WHS | +0.051 ns |
| WPWS | +4.020 ns |

Comfortable at 100 MHz: the critical path is 7.861 ns, so this build would run
to roughly 127 MHz. As Task 4.2 showed, that is an upper bound inferred from a
single relaxed run, not a measured Fmax — place-and-route stops once it meets
the constraint. The honest statement is that 100 MHz is met with 2.1 ns to
spare.

### Power

| | W |
|---|---|
| Total on-chip | 0.150 |
| Dynamic | 0.052 |
| Device static | 0.098 |
| **Block RAM** | **0.032** |
| I/O | 0.016 |
| Clocks | 0.002 |
| Slice logic + signals | 0.001 |

Static leakage is 65 % of the total, which is the same pattern Lab 5 found and
the reason power savings from gating look small against the whole-chip figure.
Of the 52 mW of dynamic power, **32 mW is the block RAM** — that is the number
Task 3 compares against DDR2.

**Confidence: Low.** This is a vector-less estimate: no switching activity has
been annotated, so Vivado assumes default toggle rates and more than 75 % of
the I/O activity is unspecified. That is acceptable here, where only the
magnitude and the BRAM share matter. It is **not** acceptable for Task 3,
which compares data patterns — a default-toggle estimate cannot tell all-zeros
from an LFSR, because it never looks at the data. Task 3 needs a real SAIF
from simulation, exactly as Lab 5 did.

## 2.4 — bandwidth

```
65 536 bytes (16 384 words x 4) / (98 304 cycles x 10 ns) = 66.7 MB/s
```

The block RAM itself can deliver one 32-bit word per cycle, which is
**400 MB/s**. The measured figure is a sixth of that, and the gap is the
four-phase handshake, not the memory:

- 1 cycle to register the address and assert `req`
- 1 cycle for `ack` to rise, which is when the BRAM output register is valid
- 1 cycle for the controller to see `ack` and drop `req`
- 2 cycles for the return-to-zero phase
- 1 cycle to advance the address

The cycle counter reads exactly 6.0 per access, which is what makes this an
explanation rather than a guess.

Keeping that overhead is deliberate. The same controller drives DDR2 in
Task 1, so both memories pay the same six cycles and the difference between
them is genuinely the memory rather than the controller. A pipelined
controller that issued a request every cycle would reach the full 400 MB/s on
BRAM, but it would not be able to drive a memory whose latency is variable.

## Screenshots for the report

1. ModelSim — `tb_bram`, the four test lines and `PASS -- all checks OK`
2. ModelSim — the six `pattern N : PASS` lines and `ALL PATTERNS PASS`
3. Vivado — `reports/task2_util.rpt`, Block RAM Tile row visible
4. Vivado — `reports/task2_timing.rpt`, WNS visible
5. Vivado — `reports/task2_power.rpt`, Block RAM row visible
6. Board — LED[1] and LED[2] lit, display reading `00018000`
7. Board — SW[8] up, display still reading `00018000` (the read pass)
