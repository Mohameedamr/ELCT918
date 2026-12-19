"""
Bit-exact convolution built from the Lab 5 PE arithmetic, plus the AlexNet
layer table (torchvision variant, IMAGENET1K_V1).

The convolution is written so that it is provably the same computation the
PE array performs: every product is truncated individually with the layer's
shift, and the psum accumulation is 16-bit wrap-around. Because modular
addition is order-independent (see fixedpoint.py), summing the truncated
terms in int64 and reducing once at the end is bit-identical to accumulating
them one at a time across PEs, rows and channels.
"""

import numpy as np
from fixedpoint import truncate_product, to_signed16, WORD_MIN, WORD_MAX


# torchvision AlexNet (the "one weird trick" variant -- NO grouped convolutions).
# name, in_ch, out_ch, k, stride, pad, input HxW, output HxW
ALEXNET_CONV = [
    ("conv1", 3,   64,  11, 4, 2, 224, 55),
    ("conv2", 64,  192,  5, 1, 2, 27,  27),
    ("conv3", 192, 384,  3, 1, 1, 13,  13),
    ("conv4", 384, 256,  3, 1, 1, 13,  13),
    ("conv5", 256, 256,  3, 1, 1, 13,  13),
]


def layer_terms(layer):
    """C*R*S -- the number of products accumulated into one output value."""
    _, cin, _, k, _, _, _, _ = layer
    return cin * k * k


def im2col(x, k, stride, pad):
    """x: (C, H, W) int64 -> patches: (out_h*out_w, C*k*k) int64."""
    C, H, W = x.shape
    if pad:
        x = np.pad(x, ((0, 0), (pad, pad), (pad, pad)), mode="constant")
    Hp, Wp = x.shape[1], x.shape[2]
    out_h = (Hp - k) // stride + 1
    out_w = (Wp - k) // stride + 1
    # (C, out_h, out_w, k, k)
    win = np.lib.stride_tricks.sliding_window_view(x, (k, k), axis=(1, 2))
    win = win[:, ::stride, ::stride, :, :]
    # -> (out_h*out_w, C*k*k)
    patches = win.transpose(1, 2, 0, 3, 4).reshape(out_h * out_w, C * k * k)
    return np.ascontiguousarray(patches, dtype=np.int64), out_h, out_w


def bit_exact_conv2d(x_q, w_q, shift, stride=1, pad=0, mode="wrap",
                     bias_q=None, count_overflow=False):
    """Bit-exact convolution in the PE's number format.

    x_q  : (C, H, W)        int16-valued int64 array
    w_q  : (M, C, k, k)     int16-valued int64 array
    shift: int              keep product bits [shift+15 : shift]
    mode : "wrap"     -- the Lab 5 spec: 16-bit wrap-around psums
           "saturate" -- clamp to [-32768, 32767] instead (RTL variant)
           "exact"    -- keep full precision (reference, not hardware)

    Returns (out, stats). out is (M, out_h, out_w).
    """
    M, C, k, _ = w_q.shape
    patches, out_h, out_w = im2col(x_q, k, stride, pad)      # (P, C*k*k)
    wflat = w_q.reshape(M, C * k * k).astype(np.int64)        # (M, C*k*k)

    out = np.empty((M, out_h * out_w), dtype=np.int64)
    n_wrapped = 0
    n_total = 0

    for m in range(M):
        prod = patches * wflat[m][None, :]                    # 32-bit products
        terms = truncate_product(prod, shift)                 # per-term truncation
        acc = terms.sum(axis=1, dtype=np.int64)               # exact running sum
        if bias_q is not None:
            acc = acc + int(bias_q[m])

        if mode == "wrap":
            res = to_signed16(acc)
        elif mode == "saturate":
            res = np.clip(acc, WORD_MIN, WORD_MAX)
        elif mode == "exact":
            res = acc
        else:
            raise ValueError(mode)

        if count_overflow:
            n_wrapped += int(np.count_nonzero((acc < WORD_MIN) | (acc > WORD_MAX)))
            n_total += acc.size
        out[m] = res

    stats = {"n_out_of_range": n_wrapped, "n_total": n_total,
             "overflow_rate": (n_wrapped / n_total) if n_total else 0.0}
    return out.reshape(M, out_h, out_w), stats


def exact_conv2d(x_q, w_q, stride=1, pad=0, bias_q=None):
    """The exact integer convolution: full 32-bit products, no truncation,
    summed in unlimited precision. This is the ground truth the fixed-point
    datapath is measured against -- it is NOT hardware."""
    M, C, k, _ = w_q.shape
    patches, out_h, out_w = im2col(x_q, k, stride, pad)
    wflat = w_q.reshape(M, C * k * k).astype(np.int64)
    acc = patches.astype(np.int64) @ wflat.T                  # (P, M)
    if bias_q is not None:
        acc = acc + np.asarray(bias_q, dtype=np.int64)[None, :]
    return acc.T.reshape(M, out_h, out_w)


def accumulate_width(acc, width, mode="wrap"):
    """Reduce an exact accumulator to `width` bits, wrapping or saturating."""
    acc = np.asarray(acc, dtype=np.int64)
    lo, hi = -(1 << (width - 1)), (1 << (width - 1)) - 1
    if mode == "wrap":
        mask = (1 << width) - 1
        v = acc & mask
        return np.where(v > hi, v - (1 << width), v)
    elif mode == "saturate":
        return np.clip(acc, lo, hi)
    elif mode == "exact":
        return acc
    raise ValueError(mode)


def relu_q(x):
    return np.maximum(x, 0)


def maxpool_q(x, k=3, stride=2):
    """(C,H,W) max pooling. Exact in integers -- pooling never overflows."""
    C, H, W = x.shape
    win = np.lib.stride_tricks.sliding_window_view(x, (k, k), axis=(1, 2))
    win = win[:, ::stride, ::stride, :, :]
    return win.max(axis=(3, 4))


# --------------------------------------------------------------------------
# Hardware-ordered convolution (Day 2)
# --------------------------------------------------------------------------
# The flat model above sums all C*R*S terms of an output in one go. The PE
# array does not: each PE first sums one ROW UNIT into its own 16-bit WRAPPING
# psum spad, and only that wrapped value reaches the 20-bit column accumulator.
# If a row-unit sum ever leaves 16 bits, the two models disagree. This is the
# model the testbench references must come from.
#
# Row unit:
#   stride 1                  -> (c, r)        : all S taps
#   stride U, polyphase=True  -> (c, r, phi)   : taps phi, phi+U, ...  (conv1: 3 taps)
#   stride U, polyphase=False -> (c, r)        : all S taps (needs a stride-U PE)
# conv1 uses polyphase because the Lab 5 PE only slides with stride 1.

POLYPHASE = True


def row_units(S, stride, polyphase=POLYPHASE):
    """List of tap groups, one per PE job along a filter row."""
    if stride > 1 and polyphase:
        return [list(range(ph, S, stride)) for ph in range(min(stride, S))]
    return [list(range(S))]


def hw_conv2d(x_q, w_q, shift, stride=1, pad=0, acc_width=20, bias_q=None,
              polyphase=POLYPHASE):
    """Slow, obviously-correct hardware-ordered convolution.

    Returns (out (M,E,E), stats) with stats = dict(pe_wraps, max_partial,
    acc_out_of_range). Accumulator wraps mod 2**acc_width.
    """
    M, C, R, S = w_q.shape
    xp = np.pad(np.asarray(x_q, np.int64), ((0, 0), (pad, pad), (pad, pad)))
    E = (xp.shape[1] - R) // stride + 1
    exact = np.zeros((M, E, E), np.int64)
    if bias_q is not None:
        exact += np.asarray(bias_q, np.int64)[:, None, None]
    n_wrap, max_abs = 0, 0
    span = stride * (E - 1) + 1
    for c in range(C):
        for r in range(R):
            rows = xp[c, r: r + span: stride, :]                  # (E, Wp)
            for taps in row_units(S, stride, polyphase):
                part = np.zeros((M, E, E), np.int64)
                for s in taps:
                    xs = rows[:, s: s + span: stride]             # (E, E)
                    part += truncate_product(w_q[:, c, r, s][:, None, None] * xs[None], shift)
                n_wrap += int(np.count_nonzero((part < WORD_MIN) | (part > WORD_MAX)))
                max_abs = max(max_abs, int(np.abs(part).max()))
                exact += to_signed16(part)                        # what leaves the PE
    lo, hi = -(1 << (acc_width - 1)), (1 << (acc_width - 1)) - 1
    oor = int(np.count_nonzero((exact < lo) | (exact > hi)))
    return accumulate_width(exact, acc_width, "wrap"), dict(
        pe_wraps=n_wrap, max_partial=max_abs, acc_out_of_range=oor)
