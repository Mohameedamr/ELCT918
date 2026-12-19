"""
Per-layer quantization and the fixed-point forward pass for AlexNet conv1-conv5.

Number format carried through the network
-----------------------------------------
Every tensor is 16-bit signed with a known number of fractional bits:

    weights of layer l      : w_frac[l]
    activations into layer l: x_frac[l]
    product                 : w_frac + x_frac fractional bits
    after the PE's >> shift : w_frac + x_frac - shift
    the accumulator         : same, held in acc_width bits
    after requantize        : out_frac[l] = w_frac + x_frac - shift - out_shift

`shift` is the PE's configurable truncation (Lab 5's cfg_shift).
`out_shift` is the post-accumulator requantization the project brief lists
under post-processing. Two shifts per layer, both constants loaded per layer.

Calibration picks both from the observed dynamic range, layer by layer, using a
handful of images. Outliers are saturated rather than allowed to wrap.
"""

import numpy as np
import fastconv
from conv_ref import exact_conv2d
from fixedpoint import WORD_MIN, WORD_MAX


def choose_frac_bits(max_abs, total_bits=16):
    """Largest number of fractional bits that keeps max_abs representable."""
    if max_abs <= 0:
        return total_bits - 1
    limit = (1 << (total_bits - 1)) - 1
    f = int(np.floor(np.log2(limit / float(max_abs))))
    return int(np.clip(f, -16, total_bits - 1))


def quantize_tensor(x, frac_bits):
    q = np.floor(np.abs(x) * (1 << frac_bits) + 0.5) * np.sign(x)
    return np.clip(q, WORD_MIN, WORD_MAX).astype(np.int64)


def _p999(a):
    a = np.abs(np.asarray(a, dtype=np.float64)).ravel()
    return float(np.percentile(a, 99.9)) if a.size else 0.0


def requantize(acc, out_shift):
    """Accumulator -> 16-bit activation: arithmetic shift then saturate."""
    v = np.asarray(acc, dtype=np.int64) >> out_shift
    return np.clip(v, WORD_MIN, WORD_MAX)


def _quant_bias(b, bias_frac, acc_width):
    """Bias in the accumulator's format. It must fit the accumulator: the
    hardware preloads it into the 20-bit register."""
    lim = (1 << (acc_width - 1)) - 1
    q = np.floor(np.abs(b) * (2.0 ** bias_frac) + 0.5) * np.sign(b)
    return np.clip(q, -lim - 1, lim).astype(np.int32)


def maxpool(x, k=3, stride=2):
    C, H, W = x.shape
    win = np.lib.stride_tricks.sliding_window_view(x, (k, k), axis=(1, 2))
    return win[:, ::stride, ::stride, :, :].max(axis=(3, 4))


class ConvLayerSpec:
    """Everything the hardware needs to run one conv layer."""

    def __init__(self, name, stride, pad, pool_after):
        self.name = name
        self.stride = stride
        self.pad = pad
        self.pool_after = pool_after
        self.w_frac = None
        self.x_frac = None
        self.shift = None
        self.out_shift = None
        self.out_frac = None
        self.w_q = None
        self.b_q = None
        self.pe_peak = None
        self.bias_corr = 0.0

    def as_dict(self):
        return dict(name=self.name, stride=self.stride, pad=self.pad,
                    pool_after=self.pool_after, w_frac=self.w_frac,
                    x_frac=self.x_frac, shift=self.shift,
                    out_shift=self.out_shift, out_frac=self.out_frac,
                    pe_peak=self.pe_peak, bias_corr=self.bias_corr)


# torchvision AlexNet features: conv index -> (stride, pad, maxpool after?)
ALEXNET_SPEC = [
    ConvLayerSpec("conv1", 4, 2, True),
    ConvLayerSpec("conv2", 1, 2, True),
    ConvLayerSpec("conv3", 1, 1, False),
    ConvLayerSpec("conv4", 1, 1, False),
    ConvLayerSpec("conv5", 1, 1, True),
]


def calibrate(specs, weights, biases, calib_images, acc_width=20, verbose=True,
              bias_correct=True):
    """Pick w_frac, shift, out_shift for every layer from real activations.

    weights[l] : (M,C,k,k) float32
    biases[l]  : (M,) float32
    calib_images: list of (3,224,224) float32 arrays, already normalised
    """
    # input activation format, from the normalised images themselves
    x_max = max(float(np.abs(im).max()) for im in calib_images)
    x_frac = choose_frac_bits(x_max)
    cur = [quantize_tensor(im, x_frac) for im in calib_images]

    for l, spec in enumerate(specs):
        w, b = weights[l], biases[l]
        spec.x_frac = x_frac
        spec.w_frac = choose_frac_bits(float(np.abs(w).max()))
        spec.w_q = quantize_tensor(w, spec.w_frac)

        # --- pick the PE shift so each INDIVIDUAL PRODUCT fits 16 bits ---
        # This is the binding constraint, and it is easy to get wrong: the PE
        # truncates every product to 16 bits by a bit slice, which WRAPS. One
        # wrapped term injects a full-scale error into the sum, so the shift
        # must be sized from the largest product, not from the accumulator.
        w_max = int(np.abs(spec.w_q).max())
        x_max = max(int(np.abs(xq).max()) for xq in cur)
        max_prod = max(w_max * x_max, 1)
        spec.shift = int(max(0, np.ceil(np.log2(max_prod / float(WORD_MAX)))))

        # --- Day 2 fix: the PE's psum spad must not wrap either ---
        # One product fitting in 16 bits is not enough: the PE adds every tap
        # of a row unit (3 to 11 products) in its 16-bit WRAPPING psum spad
        # before anything leaves the PE. Raise the shift until no row-unit
        # partial on the calibration images leaves 16 bits.
        while True:
            bias_frac = spec.w_frac + spec.x_frac - spec.shift
            spec.b_q = _quant_bias(b, bias_frac, acc_width)
            outs, oor_total, wraps, peak = [], 0, 0, 0
            for xq in cur:
                a, st = fastconv.conv2d_hw(xq, spec.w_q, spec.shift, spec.stride,
                                           spec.pad, acc_width, spec.b_q)
                oor_total += st["acc_out_of_range"]
                wraps += st["pe_wraps"]
                peak = max(peak, st["max_partial"])
                outs.append(np.maximum(a, 0))             # ReLU on the accumulator
            if peak <= WORD_MAX or spec.shift >= 16:
                break
            spec.shift += 1
        spec.pe_peak = peak

        # --- Day 3 fix: cancel the truncation bias ---
        # The PE's bit slice rounds every product DOWN (toward -inf), so each
        # term loses 0.5 LSB on average, and an output that sums C*R*S terms
        # drifts by roughly -0.5 * (number of nonzero terms) LSB -- e.g. -570
        # LSB per output in conv2. That bias, not random noise, was what took
        # SQNR down to ~10 dB. It is almost the same for every output of a
        # channel, so it is cancelled by adding a measured constant to each
        # channel's bias. Free in hardware: the bias is preloaded anyway.
        if bias_correct:
            err = np.zeros(spec.w_q.shape[0])
            for xq in cur:
                a, _ = fastconv.conv2d_hw(xq, spec.w_q, spec.shift, spec.stride,
                                          spec.pad, acc_width, spec.b_q)
                ex = exact_conv2d(xq, spec.w_q, spec.stride, spec.pad) / float(1 << spec.shift)
                err += (a - spec.b_q[:, None, None] - ex).mean(axis=(1, 2))
            corr = np.round(-err / len(cur)).astype(np.int64)
            lim = (1 << (acc_width - 1)) - 1
            spec.b_q = np.clip(spec.b_q.astype(np.int64) + corr, -lim - 1, lim).astype(np.int32)
            spec.bias_corr = float(np.mean(corr))
            outs = []
            for xq in cur:
                a, st = fastconv.conv2d_hw(xq, spec.w_q, spec.shift, spec.stride,
                                           spec.pad, acc_width, spec.b_q)
                outs.append(np.maximum(a, 0))
        peak_acc = _p999(np.stack(outs))
        spec.out_shift = int(max(0, np.ceil(np.log2(max(peak_acc, 1.0) / WORD_MAX))))
        spec.out_frac = spec.w_frac + spec.x_frac - spec.shift - spec.out_shift

        nxt = []
        for a in outs:
            y = requantize(a, spec.out_shift)
            if spec.pool_after:
                y = maxpool(y)
            nxt.append(y)
        cur = nxt
        x_frac = spec.out_frac

        if verbose:
            print(f"  {spec.name}: w_frac={spec.w_frac:3d} x_frac={spec.x_frac:3d} "
                  f"shift={spec.shift:2d} out_shift={spec.out_shift:2d} "
                  f"out_frac={spec.out_frac:3d}  acc-overflows={oor_total} "
                  f"PE-peak={spec.pe_peak} bias-corr={spec.bias_corr:+.0f}")

    return specs


def forward_fixed(specs, x_float, acc_width=20, mode="wrap", dump=None):
    """Run conv1-conv5 bit-exactly. Returns the final 16-bit feature map.

    mode "wrap"     : HARDWARE-ORDERED model (Day 2) -- PE row-unit psums wrap
                      at 16 bits, column accumulator wraps at acc_width.
                      This is the only mode the RTL can match bit for bit.
    mode "saturate" : Day 1's flat model with a saturating accumulator, kept
                      for the overflow studies. NOT bit-exact to the hardware.
    dump: optional dict; filled with every layer's 16-bit output for the
          self-checking testbench references.
    """
    xq = quantize_tensor(x_float, specs[0].x_frac)
    if dump is not None:
        dump["input"] = xq.copy()

    for spec in specs:
        if mode == "wrap":
            acc, _ = fastconv.conv2d_hw(xq, spec.w_q, spec.shift, spec.stride,
                                        spec.pad, acc_width, spec.b_q)
        else:
            acc, _ = fastconv.conv2d(xq, spec.w_q, spec.shift, spec.stride,
                                     spec.pad, acc_width, mode, spec.b_q)
        if dump is not None:
            dump[f"{spec.name}_acc"] = acc.copy()
        acc = np.maximum(acc, 0)                          # ReLU
        y = requantize(acc, spec.out_shift)               # 16-bit activation
        if dump is not None:
            dump[f"{spec.name}_out"] = y.copy()
        if spec.pool_after:
            y = maxpool(y)
            if dump is not None:
                dump[f"{spec.name}_pool"] = y.copy()
        xq = y
    return xq
