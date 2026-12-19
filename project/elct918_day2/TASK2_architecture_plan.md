# ELCT918 Project — Task 2: Architecture Plan (Day 2)

Eyeriss (row-stationary) on the Nexys 4 DDR, AlexNet conv1–conv5, 8 × 8 = 64 PEs at 100 MHz.
Numbers come from `mapping_plan.py` (cycles, tiling, traffic) and `check_hw_order.py`
(bit-exactness of the reference). Both run in a few seconds.

---

## 1. Block diagram with bus widths

```
 HOST (Python)
   │ UART 115200, 8O1  ── commands: CFG_LAYER, START, STATUS, READ_CYCLES, READ_OUT
   │ Ethernet RMII 100 Mb/s ── weights + input images
   ▼
 ┌──────────────── Control unit (Lab 8, extended) ─────────────────┐
 │ layer config regs: C, M, R, S_u, stride, pad, E, p, n_m, n_u,   │
 │ n_e, shift, out_shift, pool_en          32-bit cycle counter     │
 └───────┬──────────────────────────────────────────────────────────┘
         │ cfg (≈64 b of fields)              start / done
         ▼
 ┌──────────────── Layer controller (new) ────────────────┐      DDR2 128 MiB
 │ loops m-group → unit-group → e-group, address gens,    │◄───► MIG, ui_clk 150 MHz
 │ polyphase (stride-4) ifmap addressing, 64-PE start     │ async  app data 128 b
 └──┬───────────────┬───────────────────────┬────────────┘ FIFO  (Lab 7: 16 b path)
    │               │                       │
    ▼ 64 b          ▼ 8 × 16 b              │
 Filter buffer    Ifmap buffer:             │
 (BRAM)           8 banks, one per          │
 filter GIN 64 b  array row (Lab 7:         │
 = 4 words/cyc,   "many small banks")       │
 multicast to                                │
 one array row                               │
    │               │                        │
    ▼               ▼                        │
 ┌────────── PE array 8 rows × 8 columns (Lab 5 PE, unchanged) ──────────┐
 │ array row i    = one row unit (channel c, filter row r, phase φ)       │
 │ array column j = one output row e                                       │
 │ every PE: 16 b operands, 32 b product, 16 b wrapping psum spad          │
 └───────────────────────────────┬────────────────────────────────────────┘
                                 │ 8 PEs × 16 b per column (lockstep)
                                 ▼
              8 × column adder tree: 8 × 16 b → 19 b
                                 ▼
              8 × 20-bit accumulator bank (BRAM, read-modify-write, wrap mod 2^20)
                                 ▼  (after the last unit-group)
              Post-processing: ReLU → >> out_shift → saturate 16 b → max-pool 3×3/2
                                 ▼ 16 b
                           Ofmap buffer → DDR2 (next layer's input)
```

**Why a column adder tree instead of the paper's PE-to-PE psum chain:** the Lab 5 PE has no
psum input port, and the brief says to reuse it. All 64 PEs start together with the same
configuration, and the Lab 5 cycle count is data-independent (verified on 7 cases), so the
8 PEs of a column emit psum `k` for window `e` in the same cycle. An adder tree can sum
them directly. The one rule this creates: **the controller must never let a PE stall on
`ifmap_valid`**, or the column falls out of step. The per-row ifmap banks are sized so
demand stays far below supply (table below), and the safe fallback is a global stall.

---

## 2. The mapping ("flexible row-stationary")

* **Job** = what one PE does from `start` to `done`: one filter row (S taps) of p filters,
  slid along one ifmap row, giving E psums per filter. Cost from Lab 5:
  `cycles = S + E·(S·p + p + 2)`.
* **Row unit** = (channel c, filter row r) — or (c, r, phase φ) for conv1. Each array row
  holds one row unit, so its filter rows are multicast across the row: the filter reuse of RS.
* **Column** = one output row. The 8 PEs of a column hold 8 *different* row units that
  feed the same outputs, so they can be summed.
* Accumulation is modular, so the 8 row units in a column do **not** need to be the 3 or 5
  rows of one filter. Any 8 units can share a column. That is why every array row is busy
  even when R = 3 or 5 does not divide 8 (the paper's "folding", simplified).

### conv1's stride of 4: polyphase decomposition

The PE has no stride setting. Split filter taps `s = 4t + φ` and ifmap columns
`x = 4j + φ` into 4 phases. Each phase is an ordinary stride-1 convolution with
⌈11/4⌉ = 3 taps (the missing 12th tap is a zero weight, which is exact). The vertical
stride is just the controller choosing ifmap row `4e + r`.

| conv1 option | taps per job | windows per job | cycles | utilization |
|---|---|---|---|---|
| Direct: slide stride 1, keep 1 window in 4 | 11 | 218 | 5.93 M | 18.5 % |
| **Polyphase** | 3 | 55 | **1.74 M** | **63.3 %** |

3.4× faster, with no change to the PE.

---

## 3. Per-layer tiling and cycles

`p` is chosen by `mapping_plan.py` to minimise total cycles under the scratchpad limits
(p ≤ 24 psums, p·S ≤ 224 filter words).

| Layer | S per job | p | row units | m-groups | unit-groups | e-groups | cycles per job | total cycles | MACs | rows used | cols used | **u** | ms at 100 MHz |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| conv1 | 3 | 16 | 132 | 4 | 17 | 7 | 3,633 | 1,735,836 | 70.3 M | 97 % | 98 % | **63.3 %** | 17.4 |
| conv2 | 5 | 24 | 320 | 8 | 40 | 4 | 3,947 | 5,128,960 | 223.9 M | 100 % | 84 % | **68.2 %** | 51.3 |
| conv3 | 3 | 24 | 576 | 16 | 72 | 2 | 1,277 | 3,108,096 | 112.1 M | 100 % | 81 % | **56.4 %** | 31.1 |
| conv4 | 3 | 16 | 1152 | 16 | 144 | 2 | 861 | 4,188,672 | 149.5 M | 100 % | 81 % | **55.8 %** | 41.9 |
| conv5 | 3 | 16 | 768 | 16 | 96 | 2 | 861 | 2,792,448 | 99.7 M | 100 % | 81 % | **55.8 %** | 27.9 |
| **total** | | | | | | | | **16.95 M** | **655.6 M** | | | **60.4 %** | **169.5** |

**What is on chip at one time**

| Layer | Loop order (outer → inner) | Filters on chip | Ifmap on chip | 20-bit accumulators |
|---|---|---|---|---|
| conv1 | e-group → m-group → unit-group | all of conv1 (46.5 kB) | 39 input rows × 3 ch (~53 kB) | 8 rows × 55 × 16 = 138 kbit |
| conv2–5 | m-group → unit-group → e-group | one unit-group: 8 × p·S words | whole ifmap (≤ 1,014 kbit) | p × E × E (≤ 342 kbit) |

Ifmap demand on the per-row buses is 0.5–1.1 words/cycle for the *whole* array,
against 8 words/cycle available. Filter load is 96–240 cycles per unit-group,
under 10 % of a job, and is counted in the totals above.

### Where the 40 % idle time goes

For S = 3 and p = 16, a PE spends `S·p = 48` of every `S·p + p + 2 = 66` cycles
multiplying (73 %). The rest is draining p psums and 2 cycles of overhead per window.
Then 13 output rows on 8 columns leaves the second e-group 5/8 full (81 %).
73 % × 81 % × (filter load) ≈ 56 %. **The PE's own drain overhead is the biggest loss**.
That is worth one sentence in the report, because it is a property of the Lab 5 PE,
not of the mapping.

---

## 4. Time per input — the brief's formula

```
T = M / (P · f · u) = 655.6 M / (64 × 100 MHz × 0.604) = 169.5 ms per image (compute only)
```

### Memory check — this is where the plan can break

Weights are read once per image; feature maps go to DDR2 between layers
(conv1's input is 2,352 kbit, about half of all on-chip BRAM).

| Per image | Read | Write |
|---|---|---|
| Weights | 4.94 MB | — |
| Feature maps | 0.68 MB | 0.39 MB (after pooling) |

| DDR2 path | Time for that traffic |
|---|---|
| Lab 7 path as built (16-bit, one word per 8-word burst: 5.68 / 11.11 MB/s) | **≈ 1,024 ms** |
| Same controller, all 8 words of each burst used | ≈ 128 ms |

**So with the Lab 7 DDR2 path unchanged, the accelerator is memory-bound: ~1 s per image,
6× slower than the PE array.** Lab 7 already explained why (8× from using 1 word of 8 per
burst × 13.5× from bus idle time). Fix in priority order:

1. Read all 8 words of every burst (the MIG returns them anyway) → ~128 ms, can overlap compute.
2. Double-buffer the filter buffer so the next unit-group's filters arrive while the array computes.
3. For the 100-image accuracy run (Task 5), latency doesn't matter. ~1 s × 100 is under 2 minutes,
   so the slow path is acceptable for a first board bring-up.

---

## 5. A bit-exactness problem found today (and the fix)

`check_hw_order.py` rebuilds every output the way the hardware will add it up
(PE: 16-bit wrapping sum of one row unit, then 20-bit column accumulators) and
compares it with Day 1's reference. Using random He-init weights:

| Layer | PE psums that wrap at 16 bits | outputs that differ from the Day 1 reference |
|---|---|---|
| conv1 | 0 | 0 |
| conv2 | 510 | 506 of 139,968 |
| conv3 | 18 | 18 |
| conv4 | 160 | 160 |
| conv5 | 9 | 9 |

**Cause.** Day 1 chose each layer's `shift` so that the largest single **product** fills
16 bits. But the PE then adds S of those products in its 16-bit psum spad, so a row
partial can exceed 16 bits and wrap *inside the PE*. Day 1's reference skipped that step,
so the testbench would have reported mismatches the RTL is not responsible for.

**Second, smaller issue.** Day 1 uses a *saturating* 20-bit accumulator. Saturation depends
on the order of the additions, and the hardware's order is not the reference's order.
A *wrapping* 20-bit accumulator has no order to get wrong. Results are identical whenever
nothing saturates, and Day 1 measured zero saturations.

**Effect on accuracy** (SQNR vs float, dB, random weights, measured with the hardware-ordered model):

| | conv1 | conv2 | conv3 | conv4 | conv5 |
|---|---|---|---|---|---|
| Day 1 shifts, PE wraps happen | 42.1 | 27.4 | 28.6 | 22.3 | 21.8 |
| shift + 1 on every layer, no wraps | 36.1 | 32.8 | 30.2 | 26.4 | 24.2 |

**Fix (applied to the Day 1 files, 15 Dec):**
1. `quantize.calibrate()` raises `shift` until no row-unit psum leaves 16 bits on the
   calibration images. Result: conv1 unchanged (13), conv2–conv5 go from 12 to 13.
   On an image *not* used for calibration: zero PE wraps, largest psum 23,567 (28 % headroom).
2. The golden reference is now hardware-ordered (`fastconv.conv2d_hw`, C and NumPy versions)
   with a 20-bit **wrapping** accumulator. `test_hw_order.py` proves it equals the Lab 5
   PE model unit by unit.
3. SQNR after the fix: 42.1 / 34.6 / 31.1 / 27.0 / 24.7 dB (conv1–conv5). Every layer improves
   over what the hardware would really have done with the Day 1 shifts.
4. Still to do: re-run with the real torchvision weights.

---

## 5b. Two estimates, reconciled: 132 ms vs 169.5 ms

Another estimate gave **13.2 M cycles = 132 ms at 77.3 % utilization**. `mapping_plan.py`
reproduces it exactly (`ideal_packing()`). The method:
`jobs = ceil(M/p) · C · R · E`, time = `ceil(jobs / 64) × cycles per job`. Same PE formula, same p choices.

The difference is three assumptions that the real array cannot meet:

| Assumption in the 132 ms estimate | Reality in this plan | Cost |
|---|---|---|
| Any 64 jobs can run together | PEs in a column must share an output row, so their psums can be summed. 13 output rows on 8 columns leaves the second pass 5/8 full | conv3–5 ×1.23, conv2 ×1.19 |
| Filters appear in the spads for free | 8 rows × p·S words over a 64-bit bus, 96–240 cycles per unit-group | ≈ 5–10 % |
| conv1 runs stride 4 inside the PE, with S = 11 | The Lab 5 PE only slides with stride 1 (see below), so conv1 uses 3-tap polyphase jobs | conv1 1.74 M vs 1.22 M cycles |

So **132 ms is a lower bound and 169.5 ms is what this architecture will measure**. Use 169.5 ms
as the Task 2 estimate, and quote 132 ms as the ideal. Task 5.3 asks you to compare the measured
latency with the estimate, and the closer estimate is the better one to compare against.

Points where the two analyses agree: 655.6 M MACs; 4.94 MB of weights per image; the Lab 7
DDR2 path makes the design memory-bound (~0.9–1.0 s per image); full 8-word bursts fix it.
**Batching** (load weights once, run several images) is a good second lever that this plan
did not cover. It needs one accumulator set per image in flight.

### Does the Lab 5 PE support stride 4? No, and it doesn't need to.

`eyeriss_rs_pe.v`, state `ST_NEXT`: it pulls **exactly one** ifmap value per window and
advances `rbase` by 1 (`rbase <= (rbase == IF_DEPTH-1) ? 0 : rbase + 1`). The header says it
outright: *"a filter row of S weights slides along an ifmap row with stride 1"*. There is no
stride input.

Adding stride U would mean pulling U values in `ST_NEXT` with a counter, writing them at
`rbase+S … rbase+S+U−1`, and advancing `rbase` by U. That is a real change to a verified
FSM and would cost U−1 extra cycles per window. It is not needed: **polyphase runs conv1 on
the unchanged PE**, bit-exact (proved in `test_hw_order.py`). It costs 5 ms per image against
a stride-4 PE. So **conv1 is not blocked and does not have to move to the host.**

Two smaller things in the RTL:
* The `cfg_p` comment says `1..16`, but the psum spad has 24 entries and `cfg_p` is 5 bits,
  so p = 24 (used for conv2 and conv3) works. Run one Lab 5 testbench case at p = 24 before
  relying on it.
* `cfg_e` is 8 bits (E ≤ 255). conv1's 55 windows fit.

---

## 6. Open decisions

| Decision | Recommendation |
|---|---|
| Array size | 8 × 8 = 64 PEs at 100 MHz (Lab 7: largest size that meets timing) |
| Second configuration for Task 5.4 | 12 × 8 = 96 PEs at ~90 MHz: 11.5 M cycles, u = 59.3 %, **128 ms** compute (vs 169.5 ms). Rerun `mapping_plan.py` with `ROWS = 12` |
| DDR2 path | Keep Lab 7's path for bring-up; burst reads next |
| RLC codec | Out of scope; say so explicitly in the report |
| Clocking | Core 100 MHz, MIG `ui_clk` 150 MHz, async FIFO between (Lab 7 already has the CDC) |
