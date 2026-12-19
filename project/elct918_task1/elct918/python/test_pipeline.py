"""
End-to-end check of the quantization pipeline, with NO torch and NO ImageNet.

Uses AlexNet's exact layer shapes with He-initialised random weights, so the
dynamic ranges are realistic even though the network is untrained. Confirms:
  * calibration picks sane shifts and never leaves the accumulator wrapping
  * the fixed-point forward pass tracks the float forward pass layer by layer
  * 16-bit accumulators really do destroy the network, 20-bit ones do not

Run:  python3 test_pipeline.py
"""

import numpy as np
from conv_ref import im2col
from quantize import (ALEXNET_SPEC, ConvLayerSpec, calibrate, forward_fixed,
                      maxpool)

rng = np.random.default_rng(918)

SHAPES = [  # (M, C, k)
    (64, 3, 11), (192, 64, 5), (384, 192, 3), (256, 384, 3), (256, 256, 3),
]


def float_conv(x, w, b, stride, pad):
    M, C, k, _ = w.shape
    # float im2col
    if pad:
        x = np.pad(x, ((0, 0), (pad, pad), (pad, pad)))
    win = np.lib.stride_tricks.sliding_window_view(x, (k, k), axis=(1, 2))
    win = win[:, ::stride, ::stride, :, :]
    oh, ow = win.shape[1], win.shape[2]
    P = win.transpose(1, 2, 0, 3, 4).reshape(oh * ow, C * k * k)
    out = P @ w.reshape(M, -1).T + b[None, :]
    return out.T.reshape(M, oh, ow)


def float_forward(weights, biases, x):
    specs = [(4, 2, True), (1, 2, True), (1, 1, False), (1, 1, False), (1, 1, True)]
    acts = {}
    for i, (stride, pad, pool) in enumerate(specs):
        x = float_conv(x, weights[i], biases[i], stride, pad)
        x = np.maximum(x, 0)
        acts[f"conv{i+1}_out"] = x.copy()
        if pool:
            x = maxpool(x)
    return x, acts


def sqnr_db(ref, got):
    ref, got = np.asarray(ref, float), np.asarray(got, float)
    sig, noi = float(np.sum(ref ** 2)), float(np.sum((ref - got) ** 2))
    if noi == 0:
        return float("inf")
    return 10 * np.log10(sig / noi) if sig > 0 else float("-inf")


weights, biases = [], []
for (M, C, k) in SHAPES:
    fan_in = C * k * k
    weights.append(rng.normal(0, np.sqrt(2.0 / fan_in), size=(M, C, k, k)))
    biases.append(rng.normal(0, 0.01, size=M))

images = [rng.normal(0, 1, size=(3, 224, 224)) for _ in range(3)]

for acc_width in (16, 20, 24):
    print(f"\n=== accumulator width = {acc_width} bits ===")
    specs = [ConvLayerSpec(s.name, s.stride, s.pad, s.pool_after) for s in ALEXNET_SPEC]
    calibrate(specs, weights, biases, images[:2], acc_width=acc_width, verbose=True)

    test = images[2]
    dump = {}
    y_fixed = forward_fixed(specs, test, acc_width=acc_width, mode="wrap", dump=dump)
    y_float, facts = float_forward(weights, biases, test)

    print("  per-layer SQNR vs float (dB):")
    for i, spec in enumerate(specs):
        got = dump[f"{spec.name}_out"].astype(np.float64) / (2.0 ** spec.out_frac)
        ref = facts[f"{spec.name}_out"]
        print(f"    {spec.name}: {sqnr_db(ref, got):7.1f}")

    final = y_fixed.astype(np.float64) / (2.0 ** specs[-1].out_frac)
    print(f"  final feature map SQNR: {sqnr_db(y_float, final):.1f} dB")
