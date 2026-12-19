"""Prove the C kernel is bit-identical to the NumPy model.

If this ever fails, trust the NumPy model and fix the C.

Run:  python3 test_fastconv.py
"""

import numpy as np
import fastconv
from conv_ref import im2col, accumulate_width
from fixedpoint import truncate_product, WORD_MIN, WORD_MAX

rng = np.random.default_rng(2026)
print("C kernel available:", fastconv.available())
if not fastconv.available():
    raise SystemExit("libconv.so not built -- run the gcc line in fastconv.py")


def numpy_ref(x_q, w_q, shift, stride, pad, acc_width, mode, bias_q):
    M, C, k, _ = w_q.shape
    patches, oh, ow = im2col(np.asarray(x_q, np.int64), k, stride, pad)
    wflat = np.asarray(w_q, np.int64).reshape(M, -1)
    out = np.empty((M, patches.shape[0]), dtype=np.int64)
    for m in range(M):
        acc = truncate_product(patches * wflat[m][None, :], shift).sum(axis=1, dtype=np.int64)
        if bias_q is not None:
            acc = acc + int(bias_q[m])
        out[m] = accumulate_width(acc, acc_width, mode)
    return out.reshape(M, oh, ow)


fails = 0
for trial in range(60):
    C = int(rng.integers(1, 6))
    M = int(rng.integers(1, 7))
    k = int(rng.choice([1, 3, 5]))
    stride = int(rng.choice([1, 2]))
    pad = int(rng.integers(0, k // 2 + 1))
    H = int(k + rng.integers(1, 12))
    shift = int(rng.integers(0, 20))
    width = int(rng.choice([16, 18, 20, 24, 32]))
    mode = str(rng.choice(["wrap", "saturate"]))
    use_bias = bool(rng.integers(0, 2))

    x = rng.integers(WORD_MIN, WORD_MAX + 1, size=(C, H, H), dtype=np.int64)
    w = rng.integers(WORD_MIN, WORD_MAX + 1, size=(M, C, k, k), dtype=np.int64)
    b = rng.integers(-5000, 5000, size=M, dtype=np.int64) if use_bias else None

    got, oor = fastconv.conv2d(x, w, shift, stride, pad, width, mode, b)
    want = numpy_ref(x, w, shift, stride, pad, width, mode, b)

    if not np.array_equal(got, want):
        fails += 1
        if fails == 1:
            print(f"  MISMATCH C={C} M={M} k={k} stride={stride} pad={pad} "
                  f"shift={shift} width={width} mode={mode}")
            d = np.argwhere(got != want)[:3]
            for idx in d:
                print(f"    at {tuple(idx)}: C={got[tuple(idx)]} numpy={want[tuple(idx)]}")

print(f"\n60 randomised convolutions: {'ALL MATCH' if fails == 0 else f'{fails} MISMATCHES'}")
raise SystemExit(1 if fails else 0)
