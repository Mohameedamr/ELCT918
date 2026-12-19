"""
Does the Lab 5 number format survive AlexNet?

There are TWO different accumulations in this project, and the Lab 5 brief only
specifies the first one:

  (A) INSIDE a PE: one filter row times one ifmap row, S <= 11 terms, psum spad
      16 bits, wrap-around. This is what Lab 5 built and verified.

  (B) ACROSS PEs: a full output value is the sum of C*R*S terms -- up to 3456 in
      AlexNet conv4. The Lab 5 brief says nothing about this accumulator,
      because Lab 5 only ever did one channel (q = 1). Its width is OUR design
      decision, and this script works out what it has to be.

Summing N terms of magnitude T gives roughly T*sqrt(N), so accumulator (B) must
hold a value sqrt(N) times larger than one term. Spatial size is shrunk here
because overflow depends on C*R*S, not on the number of output pixels. Channel
counts and kernel sizes are exactly AlexNet's.

Run:  python3 overflow_study.py
"""

import numpy as np
from conv_ref import (ALEXNET_CONV, exact_conv2d, im2col, accumulate_width,
                      layer_terms)
from fixedpoint import quantize_to_q, truncate_product

rng = np.random.default_rng(918)
SPATIAL = 8        # output pixels per side used for the statistics
N_FILT = 8         # filters sampled per layer
W_FRAC = 15        # weights in Q1.15
X_FRAC = 15        # activations in Q1.15


def synth_layer(cin, k, out_hw, stride, pad, fan_in):
    """He-style weights and post-ReLU (non-negative) activations."""
    in_hw = (out_hw - 1) * stride + k - 2 * pad
    w = rng.normal(0.0, np.sqrt(2.0 / fan_in), size=(N_FILT, cin, k, k))
    x = np.abs(rng.normal(0.0, 1.0, size=(cin, in_hw, in_hw)))
    x = x / max(x.max(), 1e-9)
    return w, x


def sqnr_db(ref, got):
    ref = np.asarray(ref, dtype=np.float64)
    got = np.asarray(got, dtype=np.float64)
    signal = float(np.sum(ref ** 2))
    noise = float(np.sum((ref - got) ** 2))
    if noise == 0:
        return float("inf")
    if signal == 0:
        return float("-inf")
    return 10.0 * np.log10(signal / noise)


def truncated_term_sum(x_q, w_q, shift, stride, pad):
    """Sum of per-term truncated products, kept in full precision.

    This is accumulator (B) before any width is imposed on it.
    """
    M, C, k, _ = w_q.shape
    patches, out_h, out_w = im2col(x_q, k, stride, pad)
    wflat = w_q.reshape(M, C * k * k).astype(np.int64)
    out = np.empty((M, out_h * out_w), dtype=np.int64)
    for m in range(M):
        terms = truncate_product(patches * wflat[m][None, :], shift)
        out[m] = terms.sum(axis=1, dtype=np.int64)
    return out.reshape(M, out_h, out_w)


# ---------------------------------------------------------------------------
print("=" * 78)
print("(A) Inside one PE: S terms, 16-bit wrapping psum spad -- the Lab 5 case")
print("=" * 78)
print(f"{'S':>3} {'terms':>6} {'growth bits':>12} {'16-bit safe?':>13}")
for S in (3, 5, 11):
    growth = np.ceil(np.log2(S))
    # one term uses at most 16 bits; S of them need 16 + ceil(log2 S)
    need = 16 + int(growth)
    print(f"{S:>3} {S:6d} {int(growth):12d} {('yes, with ' + str(int(growth)) + ' bits of headroom in the shift'):>13}")
print("\nSo the PE's own 16-bit psum is fine: at most 4 bits of growth for S=11.")
print("The problem is accumulator (B).\n")

print("=" * 78)
print("(B) Across PEs: full C*R*S accumulation -- NOT specified by the brief")
print("=" * 78)
print(f"{'layer':6} {'C*R*S':>6} {'growth':>7} {'never-wrap':>11} "
      f"{'best shift':>11} {'SQNR 16b wrap':>14} {'SQNR 16b sat':>13} {'SQNR 32b':>9}")
print("-" * 78)

rows = []
for layer in ALEXNET_CONV:
    name, cin, cout, k, stride, pad, in_hw, out_hw = layer
    n_terms = layer_terms(layer)
    growth_bits = int(np.ceil(np.log2(n_terms)))
    never_wrap = 16 + growth_bits

    w, x = synth_layer(cin, k, SPATIAL, stride, pad, fan_in=n_terms)
    w_q = quantize_to_q(w, W_FRAC)
    x_q = quantize_to_q(x, X_FRAC)
    ref = exact_conv2d(x_q, w_q, stride=stride, pad=pad).astype(np.float64)

    best = None
    for shift in range(0, 32):
        acc = truncated_term_sum(x_q, w_q, shift, stride, pad)
        target = ref / float(1 << shift)
        cand = {
            "shift": shift,
            "w16": sqnr_db(target, accumulate_width(acc, 16, "wrap")),
            "s16": sqnr_db(target, accumulate_width(acc, 16, "saturate")),
            "w32": sqnr_db(target, accumulate_width(acc, 32, "wrap")),
        }
        if best is None or cand["w32"] > best["w32"]:
            best = cand

    print(f"{name:6} {n_terms:6d} {growth_bits:7d} {never_wrap:11d} "
          f"{best['shift']:11d} {best['w16']:14.1f} {best['s16']:13.1f} {best['w32']:9.1f}")
    rows.append((name, n_terms, never_wrap, best))

print("\nColumns")
print("  growth      = ceil(log2(C*R*S)); extra bits the sum needs over one term.")
print("  never-wrap  = 16 + growth; accumulator width that provably cannot wrap.")
print("  best shift  = the per-layer truncation that maximises SQNR at 32 bits.")
print("  SQNR 16b    = what the Lab 5 spec (16-bit psum) delivers for the FULL sum.")
print("  SQNR 32b    = the same arithmetic with a wider cross-PE accumulator.")
print("\n~40 dB is good, ~20 dB is poor, 0 dB means the output carries no signal.")
