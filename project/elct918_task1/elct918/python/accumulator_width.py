"""
How wide does the cross-PE accumulator actually have to be?

The Lab 5 PE keeps its own 16-bit wrapping psum spad -- that stays. The question
is the accumulator that sums psums ACROSS PEs and across input channels, which
the brief never specifies. Too narrow and the layer output is noise; too wide
and we burn flip-flops, which Lab 7 measured as the PE's dominant register cost.

This sweeps the width and reports where SQNR stops improving.

Run:  python3 accumulator_width.py
"""

import numpy as np
from conv_ref import ALEXNET_CONV, exact_conv2d, im2col, accumulate_width, layer_terms
from fixedpoint import quantize_to_q, truncate_product

rng = np.random.default_rng(918)
SPATIAL, N_FILT, W_FRAC, X_FRAC = 8, 8, 15, 15
WIDTHS = list(range(16, 33, 2))


def synth(cin, k, out_hw, stride, pad, fan_in):
    in_hw = (out_hw - 1) * stride + k - 2 * pad
    w = rng.normal(0.0, np.sqrt(2.0 / fan_in), size=(N_FILT, cin, k, k))
    x = np.abs(rng.normal(0.0, 1.0, size=(cin, in_hw, in_hw)))
    return w, x / max(x.max(), 1e-9)


def sqnr_db(ref, got):
    ref, got = np.asarray(ref, float), np.asarray(got, float)
    sig, noi = float(np.sum(ref ** 2)), float(np.sum((ref - got) ** 2))
    if noi == 0:
        return float("inf")
    return 10.0 * np.log10(sig / noi) if sig > 0 else float("-inf")


def term_sum(x_q, w_q, shift, stride, pad):
    M, C, k, _ = w_q.shape
    patches, oh, ow = im2col(x_q, k, stride, pad)
    wflat = w_q.reshape(M, C * k * k).astype(np.int64)
    out = np.empty((M, oh * ow), dtype=np.int64)
    for m in range(M):
        out[m] = truncate_product(patches * wflat[m][None, :], shift).sum(axis=1, dtype=np.int64)
    return out.reshape(M, oh, ow)


hdr = f"{'layer':6} {'C*R*S':>6} " + " ".join(f"{w:>5}b" for w in WIDTHS)
print("SQNR (dB) vs cross-PE accumulator width -- WRAP-AROUND")
print(hdr)
print("-" * len(hdr))

recommend = {}
for layer in ALEXNET_CONV:
    name, cin, cout, k, stride, pad, in_hw, out_hw = layer
    n = layer_terms(layer)
    w, x = synth(cin, k, SPATIAL, stride, pad, fan_in=n)
    w_q, x_q = quantize_to_q(w, W_FRAC), quantize_to_q(x, X_FRAC)
    ref = exact_conv2d(x_q, w_q, stride=stride, pad=pad).astype(np.float64)

    # pick the shift that is best at full precision, then hold it fixed
    best_shift, best_s = 0, -1e9
    for shift in range(32):
        s = sqnr_db(ref / float(1 << shift), term_sum(x_q, w_q, shift, stride, pad))
        if s > best_s:
            best_shift, best_s = shift, s
    acc = term_sum(x_q, w_q, best_shift, stride, pad)
    target = ref / float(1 << best_shift)

    vals = [sqnr_db(target, accumulate_width(acc, wd, "wrap")) for wd in WIDTHS]
    print(f"{name:6} {n:6d} " + " ".join(f"{v:6.1f}" for v in vals))

    # smallest width within 1 dB of the best
    top = max(vals)
    rec = next(wd for wd, v in zip(WIDTHS, vals) if v >= top - 1.0)
    recommend[name] = (rec, best_shift, top)

print("\nSQNR (dB) vs width -- SATURATING instead of wrapping")
print(hdr)
print("-" * len(hdr))
for layer in ALEXNET_CONV:
    name, cin, cout, k, stride, pad, in_hw, out_hw = layer
    n = layer_terms(layer)
    w, x = synth(cin, k, SPATIAL, stride, pad, fan_in=n)
    w_q, x_q = quantize_to_q(w, W_FRAC), quantize_to_q(x, X_FRAC)
    ref = exact_conv2d(x_q, w_q, stride=stride, pad=pad).astype(np.float64)
    shift = recommend[name][1]
    acc = term_sum(x_q, w_q, shift, stride, pad)
    target = ref / float(1 << shift)
    vals = [sqnr_db(target, accumulate_width(acc, wd, "saturate")) for wd in WIDTHS]
    print(f"{name:6} {n:6d} " + " ".join(f"{v:6.1f}" for v in vals))

print("\nRecommendation per layer (smallest width within 1 dB of best):")
print(f"{'layer':6} {'shift':>6} {'accumulator width':>18} {'SQNR':>7}")
for name, (wd, sh, top) in recommend.items():
    print(f"{name:6} {sh:6d} {wd:18d} {top:7.1f}")

worst = max(v[0] for v in recommend.values())
print(f"\nOne width for all five layers: {worst} bits.")
print(f"Cost vs 16 bits: {worst}/16 = {worst/16:.2f}x the accumulator flip-flops.")
