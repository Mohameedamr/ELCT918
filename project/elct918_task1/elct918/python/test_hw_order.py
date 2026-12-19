"""
Prove the hardware-ordered model is right, three ways (Day 2).

  1. The C kernel conv_hw equals the slow NumPy hw_conv2d, bit for bit,
     including cases built to make PE psums wrap and stride-4 polyphase.
  2. Each row-unit partial equals fixedpoint.pe_1d_conv -- the Lab 5 PE model
     -- run on the same (phase-subsampled) ifmap row. This ties the layer model
     to the single-PE model the RTL was verified against in Lab 5.
  3. When no PE psum wraps and the accumulator never overflows, the
     hardware-ordered result equals Day 1's flat model. So the two only
     differ in exactly the case the hardware differs.

Run:  python3 test_hw_order.py      (must print ALL HW-ORDER TESTS PASSED)
"""
import numpy as np
import fastconv
from conv_ref import hw_conv2d, row_units
from fixedpoint import pe_1d_conv, to_signed16

rng = np.random.default_rng(1918)
fails = 0
if not fastconv.available():
    raise SystemExit("libconv.so not built")

# ---- 1. C == NumPy ------------------------------------------------------
n_wrapping_cases = 0
for trial in range(80):
    C = int(rng.integers(1, 5)); M = int(rng.integers(1, 6))
    k = int(rng.choice([3, 5, 11])); stride = int(rng.choice([1, 1, 2, 4]))
    pad = int(rng.integers(0, k // 2 + 1)); H = int(k + rng.integers(2, 14))
    shift = int(rng.integers(0, 12)); width = int(rng.choice([16, 20, 24]))
    poly = bool(rng.integers(0, 2))
    big = trial % 3 == 0                       # force PE psum wraps
    lim = 32767 if big else 3000
    x = rng.integers(-lim, lim + 1, size=(C, H, H))
    w = rng.integers(-lim, lim + 1, size=(M, C, k, k))
    b = rng.integers(-5000, 5000, size=M) if trial % 2 else None
    ref, st_r = hw_conv2d(x, w, shift, stride, pad, width, b, poly)
    got, st_g = fastconv.conv2d_hw(x, w, shift, stride, pad, width, b, poly)
    n_wrapping_cases += st_r["pe_wraps"] > 0
    if not (np.array_equal(ref, got) and st_r == st_g):
        fails += 1
        print(f"  FAIL C!=NumPy trial {trial}: k={k} U={stride} poly={poly} {st_r} {st_g}")
print(f"  {'PASS' if not fails else 'FAIL'}  C kernel == NumPy hardware-ordered model "
      f"(80 cases, {n_wrapping_cases} with PE wraps)")

# ---- 2. row-unit partial == Lab 5 PE model -------------------------------
f2 = 0
for trial in range(40):
    S = int(rng.choice([3, 5, 11])); U = int(rng.choice([1, 4])); shift = int(rng.integers(0, 10))
    E = int(rng.integers(3, 20)); W = U * (E - 1) + S
    xrow = rng.integers(-32768, 32768, size=W); wrow = rng.integers(-32768, 32768, size=S)
    for taps in row_units(S, U, True):
        # what the hardware-ordered model computes for this unit
        part = np.zeros(E, np.int64)
        for s in taps:
            from fixedpoint import truncate_product
            part += truncate_product(wrow[s] * xrow[s: s + U * (E - 1) + 1: U], shift)
        part = to_signed16(part)
        # what ONE Lab 5 PE computes: stride-1 conv of the sub-filter over the phase row
        ph = taps[0]
        sub_w = wrow[taps]
        sub_x = xrow[ph::U][: E + len(taps) - 1]
        pe = pe_1d_conv(sub_w, sub_x, shift)
        if not np.array_equal(part, pe):
            f2 += 1
print(f"  {'PASS' if not f2 else 'FAIL'}  every row-unit partial == Lab 5 PE model (pe_1d_conv)")
fails += f2

# ---- 3. equals Day 1's flat model when nothing wraps ---------------------
f3 = 0
for trial in range(30):
    C = int(rng.integers(1, 6)); M = int(rng.integers(1, 5)); k = int(rng.choice([3, 5, 11]))
    stride = int(rng.choice([1, 4])); pad = k // 2; H = int(k + rng.integers(2, 12))
    x = rng.integers(-60, 60, size=(C, H, H)); w = rng.integers(-60, 60, size=(M, C, k, k))
    hw, st = fastconv.conv2d_hw(x, w, 2, stride, pad, 20, None)
    flat, oor = fastconv.conv2d(x, w, 2, stride, pad, 20, "wrap", None)
    assert st["pe_wraps"] == 0 and oor == 0
    if not np.array_equal(hw, flat):
        f3 += 1
print(f"  {'PASS' if not f3 else 'FAIL'}  equals Day 1 flat model when no PE psum wraps")
fails += f3

print("\nALL HW-ORDER TESTS PASSED" if fails == 0 else f"\n{fails} FAILURES")
