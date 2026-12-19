"""
Bit-exact model of the ELCT918 Lab 5 Eyeriss row-stationary PE arithmetic.

Number format (from the Lab 5 topic brief):
  * operands            : 16-bit signed fixed point
  * product             : 32 bits
  * truncation          : keep bits [shift+15 : shift] of the 32-bit product
  * psum accumulation   : 16 bits, WRAP-AROUND (no saturation)

Everything here works on Python/NumPy integers and never touches float in the
datapath, so the output is bit-identical to the hardware.

Key property used throughout
----------------------------
Wrap-around accumulation is arithmetic modulo 2**16. Modular addition is
associative and commutative, so

    ((a +16 b) +16 c)  ==  (a + b + c) mod 2**16

That means the ORDER in which partial sums are accumulated does not change the
result. This is why we may sum in int64 and reduce once at the end, and -- more
importantly for the project -- why the RTL is free to accumulate across PEs,
across rows and across channels in any order and still be bit-exact.
"""

import numpy as np

WORD_BITS = 16
WORD_MASK = (1 << WORD_BITS) - 1
WORD_MIN = -(1 << (WORD_BITS - 1))
WORD_MAX = (1 << (WORD_BITS - 1)) - 1


# --------------------------------------------------------------------------
# primitives
# --------------------------------------------------------------------------

def to_signed16(x):
    """Reinterpret the low 16 bits of x as a two's-complement signed value."""
    x = np.asarray(x, dtype=np.int64) & WORD_MASK
    return np.where(x >= (1 << (WORD_BITS - 1)), x - (1 << WORD_BITS), x)


def quantize_to_q(x, frac_bits, saturate=True):
    """Float -> 16-bit signed fixed point with `frac_bits` fractional bits.

    Rounds to nearest (ties away from zero), which is what we do OFF-LINE in
    Python. The hardware itself only ever truncates; rounding here just picks
    the closest representable constant for weights and inputs.
    """
    x = np.asarray(x, dtype=np.float64)
    q = np.floor(np.abs(x) * (1 << frac_bits) + 0.5) * np.sign(x)
    q = q.astype(np.int64)
    if saturate:
        q = np.clip(q, WORD_MIN, WORD_MAX)
    else:
        q = to_signed16(q)
    return q.astype(np.int64)


def dequantize_from_q(q, frac_bits):
    """16-bit fixed point -> float, for reporting only. Never in the datapath."""
    return np.asarray(q, dtype=np.float64) / float(1 << frac_bits)


def truncate_product(prod32, shift):
    """Keep bits [shift+15 : shift] of a 32-bit product, as a signed 16-bit value.

    This is a pure BIT SLICE, exactly as written in the brief. It therefore
    wraps silently when the product's magnitude does not fit in the window --
    that silent wrap is the thing the overflow study measures.
    """
    prod32 = np.asarray(prod32, dtype=np.int64)
    return to_signed16(prod32 >> shift)


def wrap_accumulate(values, axis=None):
    """Sum with 16-bit wrap-around.

    Summing in int64 and reducing once is exact (see module docstring), as long
    as the int64 sum itself cannot overflow -- which needs > 2**47 terms.
    """
    total = np.sum(np.asarray(values, dtype=np.int64), axis=axis)
    return to_signed16(total)


def saturate_accumulate(values, axis=None):
    """Sum with 16-bit SATURATION instead of wrap-around.

    Not what the Lab 5 brief specifies. Provided so the report can quantify what
    the wrap-around choice costs. Note saturation is NOT order-independent; this
    computes the ideal (infinite-precision then clamp) version, which is the
    best case any saturating hardware could achieve.
    """
    total = np.sum(np.asarray(values, dtype=np.int64), axis=axis)
    return np.clip(total, WORD_MIN, WORD_MAX)


# --------------------------------------------------------------------------
# the Lab 5 PE, modelled exactly
# --------------------------------------------------------------------------

def pe_1d_conv(weights_row, ifmap_row, shift, accumulate="wrap"):
    """One PE's job: a 1-D convolution of one filter row over one ifmap row.

    Implements  psum(e) = SUM_s trunc( w(s) * x(e+s) )  for e = 0, 1, ...
    which is the primitive the whole row-stationary dataflow is built from.

    weights_row : (S,)  int16 values
    ifmap_row   : (W,)  int16 values
    returns     : (W-S+1,) int16 psums
    """
    w = np.asarray(weights_row, dtype=np.int64)
    x = np.asarray(ifmap_row, dtype=np.int64)
    S = w.shape[0]
    E = x.shape[0] - S + 1
    if E <= 0:
        raise ValueError(f"ifmap row of length {x.shape[0]} is shorter than filter row {S}")

    # windows[e, s] = x[e + s]
    windows = np.lib.stride_tricks.sliding_window_view(x, S)       # (E, S)
    products = windows * w[None, :]                                 # (E, S) 32-bit
    terms = truncate_product(products, shift)                       # (E, S) int16

    if accumulate == "wrap":
        return wrap_accumulate(terms, axis=1)
    elif accumulate == "saturate":
        return saturate_accumulate(terms, axis=1)
    raise ValueError(f"unknown accumulate mode {accumulate!r}")


def pe_1d_conv_naive(weights_row, ifmap_row, shift):
    """Deliberately slow, obviously-correct version, for the self-test.

    Accumulates one term at a time, wrapping at every single step, exactly as
    the hardware's psum scratchpad does. If this and `pe_1d_conv` ever disagree,
    the order-independence argument in the module docstring is wrong.
    """
    w = [int(v) for v in weights_row]
    x = [int(v) for v in ifmap_row]
    S, E = len(w), len(x) - len(w) + 1
    out = []
    for e in range(E):
        acc = 0
        for s in range(S):
            prod = w[s] * x[e + s]              # 32-bit product
            bits = (prod >> shift) & WORD_MASK   # keep [shift+15 : shift]
            term = bits - (1 << WORD_BITS) if bits >= (1 << (WORD_BITS - 1)) else bits
            acc = acc + term                     # psum spad add
            acc = acc & WORD_MASK                # 16-bit wrap
            acc = acc - (1 << WORD_BITS) if acc >= (1 << (WORD_BITS - 1)) else acc
        out.append(acc)
    return np.array(out, dtype=np.int64)
