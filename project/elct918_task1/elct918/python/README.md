# ELCT918 Project — Task 1: Model Preparation

Bit-accurate Python model of the Lab 5 Eyeriss row-stationary PE, applied to
AlexNet conv1–conv5. This produces the golden references the Verilog testbench
checks against, which is Level A of the project.

## Files

| File | What it is |
|---|---|
| `fixedpoint.py` | The PE's arithmetic: 16-bit operands, 32-bit product, bit-slice truncation, wrapping psums |
| `conv_ref.py` | Convolution built from that arithmetic, plus the AlexNet layer table |
| `conv_kernel.c` | Same convolution in C, ~20× faster |
| `fastconv.py` | ctypes binding for the C kernel, with a NumPy fallback |
| `quantize.py` | Per-layer calibration and the fixed-point forward pass |
| `hexdump.py` | `$readmemh` export for the testbench |
| `task1_prepare_model.py` | **The script you run** |
| `test_fixedpoint.py` | Proves the fast model equals cycle-by-cycle hardware |
| `test_fastconv.py` | Proves the C kernel equals the NumPy model |
| `test_pipeline.py` | End-to-end check with no torch and no ImageNet |
| `test_hw_order.py` | Proves the hardware-ordered model (Day 2) against NumPy and the Lab 5 PE model |
| `overflow_study.py` | Why 16-bit accumulators fail |
| `accumulator_width.py` | How wide the accumulator has to be |

## Build and test

```bash
gcc -O3 -march=native -shared -fPIC -o libconv.so conv_kernel.c
python3 test_fixedpoint.py     # must print ALL TESTS PASSED
python3 test_fastconv.py       # must print ALL MATCH
python3 test_hw_order.py       # must print ALL HW-ORDER TESTS PASSED
python3 test_pipeline.py       # no torch needed
```

## Run Task 1

```bash
pip install torch torchvision pillow numpy
python3 task1_prepare_model.py --images /path/to/val --labels labels.txt
```

`labels.txt` is one line per image, **torchvision class order (0–999)**:

```
ILSVRC2012_val_00000001.JPEG 65
ILSVRC2012_val_00000002.JPEG 970
```

> **The one trap that costs a day.** The ILSVRC devkit ground-truth file uses
> ILSVRC2012_IDs, not torchvision's class indices, and mixing them up gives
> about 0.1% accuracy. The HuggingFace `imagenet-1k` validation split is
> already in the right order. The script stops and tells you if float top-1
> comes out below 30%.

## Outputs

```
build/
  layer_config.txt     per-layer constants the RTL needs
  task1_summary.json   accuracy numbers for the report
  hex/                 weights, biases, input images
  ref/                 golden output of every layer, for the testbench
```

## The design decision this work forced

The Lab 5 brief specifies **16-bit psums that wrap**. That is correct and safe
*inside* a PE, which accumulates at most S ≤ 11 terms.

It is not safe **across** PEs. One AlexNet output is the sum of C·R·S terms —
up to 3456 in conv4. Measured end to end:

| Cross-PE accumulator | Result |
|---|---|
| 16 bits, wrapping | network destroyed — SQNR falls from 12 dB at conv1 to 0 dB by conv4 |
| **20 bits** | **works — 42 dB at conv1, 30 dB at conv5, zero saturations** |
| 24 bits and above | no further improvement |

So: keep the Lab 5 PE exactly as built, and make the **cross-PE accumulator 20
bits wide**, requantizing to 16 bits only at the layer output. The cost is
20/16 = 1.25× the accumulator flip-flops.

Two independent experiments (`overflow_study.py` and `test_pipeline.py`) agree
the per-term shift lands at 12–13.

## Two properties worth putting in the report

**Accumulation order does not matter.** Wrap-around accumulation is arithmetic
modulo 2¹⁶, and modular addition is associative, so the RTL may accumulate
across PEs, rows and channels in any order and stay bit-exact. `test_fixedpoint.py`
verifies this against a cycle-by-cycle model.

**ReLU wastes a bit.** After ReLU every activation is non-negative, so the
signed 16-bit activation only ever uses half its range. Storing activations as
unsigned 16-bit would buy one extra bit of precision for free.

## Day 2 fix: the reference now adds things up the way the hardware does

Day 1 summed all C·R·S terms of an output in one go. The PE array does not:
each PE first sums one **row unit** (the S taps of one filter row, or 3 taps of
one stride-4 phase in conv1) in its **16-bit wrapping** psum spad, and only that
wrapped value reaches the 20-bit column accumulator.

Day 1 sized `shift` so that one *product* fits 16 bits, so a sum of 3–11 of them
could still wrap inside the PE. With He-init weights this happened 697 times
(conv2–conv5), and every one would have shown up as a testbench mismatch the
RTL was not responsible for.

Changes:

| File | Change |
|---|---|
| `conv_kernel.c`, `fastconv.py` | new `conv_hw` / `conv2d_hw`: hardware-ordered, 20-bit **wrapping** accumulator |
| `conv_ref.py` | `hw_conv2d` (slow, obviously correct) and `row_units` (conv1 polyphase) |
| `quantize.py` | `calibrate` raises `shift` until no row-unit psum leaves 16 bits; bias clipped to the accumulator; `forward_fixed` defaults to the hardware-ordered model |
| `task1_prepare_model.py` | `--acc-mode wrap` is the default |
| `test_hw_order.py` | new test |

Effect with He-init weights (SQNR vs float, dB):

| | conv1 | conv2 | conv3 | conv4 | conv5 | shift conv2–5 |
|---|---|---|---|---|---|---|
| Day 1 shifts, as the hardware would really compute | 42.1 | 27.4 | 28.6 | 22.3 | 21.8 | 12 |
| **Day 2 shifts** (no PE wraps, ~30 % headroom on an unseen image) | 42.1 | 34.6 | 31.1 | 27.0 | 24.7 | 13 |

Day 1's table (38.8 / 35.9 / 32.2 / 30.1) assumed the PE never wraps, which the
hardware could not achieve with those shifts. Use the Day 2 numbers.

Why wrap instead of saturate in the 20-bit accumulator: saturation depends on
the order of the additions and the array's order is not the reference's order.
Wrapping is arithmetic mod 2^20, so any order gives the same bits.

## Day 3 fix: cancelling the truncation bias

With the real AlexNet weights, conv2–conv5 SQNR came out at only 9–12 dB even
though accuracy held (59 % top-1). The cause is the PE's truncation: the bit
slice `product[shift+15:shift]` always rounds **down**, so every term loses
0.5 LSB on average. An output that sums 1,600 terms (conv2) drifts by about
−570 LSB: a systematic offset, not noise.

The offset is almost identical for every output of a channel (std 0.2–1.9 LSB
across channels, measured), so `calibrate()` now measures it on the calibration
images and adds the opposite to each channel's bias. **No hardware change**:
the bias is preloaded into the accumulator anyway.

| He-init weights, SQNR vs float (dB) | conv1 | conv2 | conv3 | conv4 | conv5 |
|---|---|---|---|---|---|
| before | 42.1 | 34.6 | 31.1 | 27.0 | 24.7 |
| **with bias correction** | **67.7** | **52.0** | **45.0** | **43.1** | **42.0** |

`calibrate(..., bias_correct=False)` gives the old behaviour for comparison.
