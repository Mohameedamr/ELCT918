"""
Does the Day 1 golden reference add things up the same way the hardware will?

Day 1's reference sums all C*R*S truncated terms of an output in one go, then
reduces to 20 bits. The hardware is different in two places:

  1. Each PE accumulates ONE row unit (S taps, or 3 taps for a conv1 phase)
     in its own 16-bit WRAPPING psum spad (Lab 5, unchanged). If that short
     sum ever leaves 16 bits, the PE wraps it before anyone else sees it.
  2. The 20-bit column accumulator receives those psums in whatever order
     the controller produces them. With SATURATION, order changes the answer;
     with WRAP (mod 2^20) it cannot.

This script builds the hardware-structured sum explicitly
    acc = bias + SUM_units wrap16( SUM_taps trunc(w*x) )   (mod 2^20)
and compares it, element by element, with Day 1's forward pass.

Run (from the Day 1 python folder, so it can import Day 1's modules):
    python3 check_hw_order.py
"""
import sys, os
import numpy as np
sys.path.insert(0, os.getcwd())
from fixedpoint import truncate_product, to_signed16
from quantize import ALEXNET_SPEC, ConvLayerSpec, calibrate, requantize, maxpool, quantize_tensor
import fastconv

ACC = 20
POLY = 4          # conv1 stride


def wrap(v, bits):
    v = np.asarray(v, dtype=np.int64) & ((1 << bits) - 1)
    return np.where(v >= (1 << (bits - 1)), v - (1 << bits), v)


def hw_conv(xq, wq, shift, stride, pad, bias):
    """Hardware-ordered convolution. Returns (acc20, n_pe_wraps, n_psums)."""
    M, C, R, S = wq.shape
    xp = np.pad(xq, ((0, 0), (pad, pad), (pad, pad))).astype(np.int64)
    E = (xp.shape[1] - R) // stride + 1
    acc = np.broadcast_to(np.asarray(bias, np.int64)[:, None, None], (M, E, E)).copy()
    n_wrap = n_ps = 0
    phases = range(stride) if stride > 1 else [0]
    for c in range(C):
        for r in range(R):
            rows = xp[c, r: r + stride * (E - 1) + 1: stride, :]      # (E, Wp)
            for ph in phases:
                taps = range(ph, S, stride) if stride > 1 else range(S)
                part = np.zeros((M, E, E), np.int64)
                for s in taps:
                    xs = rows[:, s: s + stride * (E - 1) + 1: stride]    # (E, E)
                    part += truncate_product(wq[:, c, r, s][:, None, None] * xs[None], shift)
                n_wrap += int(np.count_nonzero((part < -32768) | (part > 32767)))
                n_ps += part.size
                acc += wrap(part, 16)                  # what leaves the PE
    return wrap(acc, ACC), n_wrap, n_ps


def main():
    rng = np.random.default_rng(918)
    shapes = [(64, 3, 11), (192, 64, 5), (384, 192, 3), (256, 384, 3), (256, 256, 3)]
    W, B = [], []
    for (M, C, k) in shapes:
        W.append(rng.normal(0, np.sqrt(2.0 / (C * k * k)), size=(M, C, k, k)))
        B.append(rng.normal(0, 0.01, size=M))
    images = [rng.normal(0, 1, size=(3, 224, 224)) for _ in range(3)]
    specs = [ConvLayerSpec(s.name, s.stride, s.pad, s.pool_after) for s in ALEXNET_SPEC]
    calibrate(specs, W, B, images[:2], acc_width=ACC, verbose=False)

    xq = quantize_tensor(images[2], specs[0].x_frac)
    print(f"{'layer':6} {'PE 16b wraps':>14} {'bias fits 20b':>14} "
          f"{'mismatch vs Day1':>17} {'Day1 sat events':>16}")
    for spec in specs:
        ref, oor = fastconv.conv2d(xq, spec.w_q, spec.shift, spec.stride, spec.pad,
                                   ACC, "saturate", spec.b_q)
        hw, nw, nps = hw_conv(xq, spec.w_q, spec.shift, spec.stride, spec.pad, spec.b_q)
        bias_ok = bool(np.all(np.abs(spec.b_q) < (1 << (ACC - 1))))
        mism = int(np.count_nonzero(ref != hw))
        print(f"{spec.name:6} {nw:>8d}/{nps:<9d} {str(bias_ok):>9}     "
              f"{mism:>8d}/{ref.size:<8d} {oor:>10d}")
        y = requantize(np.maximum(hw, 0), spec.out_shift)
        xq = maxpool(y) if spec.pool_after else y


if __name__ == "__main__":
    main()
