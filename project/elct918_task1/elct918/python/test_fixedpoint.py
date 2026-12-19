"""Self-tests for the bit-exact arithmetic core.

Run:  python3 -I test_fixedpoint.py
"""

import numpy as np
from fixedpoint import (
    to_signed16, quantize_to_q, truncate_product, wrap_accumulate,
    pe_1d_conv, pe_1d_conv_naive, WORD_MIN, WORD_MAX,
)

rng = np.random.default_rng(918)
FAILS = []


def check(name, cond, detail=""):
    if cond:
        print(f"  PASS  {name}")
    else:
        print(f"  FAIL  {name}  {detail}")
        FAILS.append(name)


print("\n[1] two's-complement reinterpretation")
check("0x0000 ->      0", to_signed16(0x0000) == 0)
check("0x7FFF ->  32767", to_signed16(0x7FFF) == 32767)
check("0x8000 -> -32768", to_signed16(0x8000) == -32768)
check("0xFFFF ->     -1", to_signed16(0xFFFF) == -1)
check("round trip over full range",
      np.array_equal(to_signed16(np.arange(WORD_MIN, WORD_MAX + 1)),
                     np.arange(WORD_MIN, WORD_MAX + 1)))

print("\n[2] quantization saturates instead of wrapping")
check("+10.0 in Q1.15 saturates to +32767", quantize_to_q(10.0, 15) == WORD_MAX)
check("-10.0 in Q1.15 saturates to -32768", quantize_to_q(-10.0, 15) == WORD_MIN)
check("0.5 in Q1.15 == 16384", quantize_to_q(0.5, 15) == 16384)
check("-0.5 in Q1.15 == -16384", quantize_to_q(-0.5, 15) == -16384)

print("\n[3] product truncation is a bit slice")
# 0x12345678 >> 8 = 0x00123456 ; low 16 bits = 0x3456
check("slice [23:8] of 0x12345678 == 0x3456",
      int(truncate_product(0x12345678, 8)) == 0x3456)
# shift 0 keeps the LOW 16 bits, discarding the high half -- a silent wrap
check("slice [15:0] of 0x00010000 == 0 (silent wrap)",
      int(truncate_product(0x00010000, 0)) == 0)
check("negative product keeps sign when window fits",
      int(truncate_product(-(1 << 20), 16)) == -16)

print("\n[4] wrap-around accumulation is modulo 2^16")
check("32767 + 1 wraps to -32768", int(wrap_accumulate([32767, 1])) == -32768)
check("-32768 - 1 wraps to 32767", int(wrap_accumulate([-32768, -1])) == 32767)
check("order does not matter",
      int(wrap_accumulate([30000, 30000, -40000])) ==
      int(wrap_accumulate([-40000, 30000, 30000])))

print("\n[5] fast PE == naive cycle-by-cycle PE  (the load-bearing test)")
mismatch = 0
for trial in range(300):
    S = int(rng.integers(1, 12))          # Lab 5 supports S <= 12
    W = int(S + rng.integers(1, 24))
    shift = int(rng.integers(0, 17))
    # full-range operands, so wraps really do happen
    w = rng.integers(WORD_MIN, WORD_MAX + 1, size=S)
    x = rng.integers(WORD_MIN, WORD_MAX + 1, size=W)
    fast = pe_1d_conv(w, x, shift)
    slow = pe_1d_conv_naive(w, x, shift)
    if not np.array_equal(fast, slow):
        mismatch += 1
        if mismatch == 1:
            print(f"        first mismatch: S={S} W={W} shift={shift}")
            print(f"        fast={fast}\n        slow={slow}")
check(f"300 random cases, full operand range", mismatch == 0,
      f"{mismatch} mismatches")

print("\n[6] the PE really computes the brief's equation (no-overflow regime)")
# Small operands and a large shift, so nothing wraps: the fixed-point result
# must match the exact integer convolution shifted down.
ok = True
for trial in range(200):
    S = int(rng.integers(1, 12))
    W = int(S + rng.integers(1, 20))
    w = rng.integers(-8, 9, size=S)
    x = rng.integers(-8, 9, size=W)
    got = pe_1d_conv(w, x, 0)
    want = np.array([sum(int(w[s]) * int(x[e + s]) for s in range(S))
                     for e in range(W - S + 1)], dtype=np.int64)
    if not np.array_equal(got, want):
        ok = False
        break
check("matches exact integer convolution when nothing wraps", ok)

print("\n" + ("ALL TESTS PASSED" if not FAILS else f"{len(FAILS)} FAILURES: {FAILS}"))
raise SystemExit(1 if FAILS else 0)
