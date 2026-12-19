"""ctypes binding for the C bit-exact convolution kernel, with a NumPy fallback.

Build the kernel first:
    gcc -O3 -march=native -shared -fPIC -o libconv.so conv_kernel.c

If libconv.so is missing the pure-NumPy path is used instead -- same results,
roughly 20x slower.
"""

import ctypes
import os
import numpy as np

from conv_ref import im2col, accumulate_width, hw_conv2d, POLYPHASE
from fixedpoint import truncate_product

_MODE = {"wrap": 0, "saturate": 1, "exact": 2}
_LIB = None


def _load():
    global _LIB
    if _LIB is not None:
        return _LIB
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "libconv.so")
    if not os.path.exists(path):
        _LIB = False
        return _LIB
    lib = ctypes.CDLL(path)
    lib.conv_bitexact.restype = None
    lib.conv_bitexact.argtypes = [
        np.ctypeslib.ndpointer(np.int16, flags="C_CONTIGUOUS"),   # patches
        np.ctypeslib.ndpointer(np.int16, flags="C_CONTIGUOUS"),   # weights
        np.ctypeslib.ndpointer(np.int32, flags="C_CONTIGUOUS"),   # out
        ctypes.c_int, ctypes.c_int, ctypes.c_int,                 # P, K, M
        ctypes.c_int, ctypes.c_int, ctypes.c_int,                 # shift, width, mode
        ctypes.POINTER(ctypes.c_int32),                           # bias
        ctypes.POINTER(ctypes.c_int64),                           # n_out_of_range
    ]
    lib.conv_hw.restype = None
    lib.conv_hw.argtypes = [
        np.ctypeslib.ndpointer(np.int16, flags="C_CONTIGUOUS"),   # xpad
        np.ctypeslib.ndpointer(np.int16, flags="C_CONTIGUOUS"),   # w
        np.ctypeslib.ndpointer(np.int32, flags="C_CONTIGUOUS"),   # out
        ctypes.c_int, ctypes.c_int, ctypes.c_int,                 # C, Hp, Wp
        ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,   # M, R, S, E
        ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int,   # stride, poly, shift, width
        ctypes.POINTER(ctypes.c_int32),                           # bias
        np.ctypeslib.ndpointer(np.int64, flags="C_CONTIGUOUS"),   # stats[3]
    ]
    _LIB = lib
    return _LIB


def available():
    return _load() is not False


def conv2d(x_q, w_q, shift, stride=1, pad=0, acc_width=20, mode="wrap", bias_q=None):
    """Bit-exact convolution. Returns (out (M,oh,ow) int64, n_out_of_range)."""
    M, C, k, _ = w_q.shape
    patches, oh, ow = im2col(np.asarray(x_q, dtype=np.int64), k, stride, pad)
    P, K = patches.shape

    lib = _load()
    if lib is False:
        # NumPy fallback
        wflat = np.asarray(w_q, dtype=np.int64).reshape(M, K)
        out = np.empty((M, P), dtype=np.int64)
        oor = 0
        for m in range(M):
            acc = truncate_product(patches * wflat[m][None, :], shift).sum(axis=1, dtype=np.int64)
            if bias_q is not None:
                acc = acc + int(bias_q[m])
            lo, hi = -(1 << (acc_width - 1)), (1 << (acc_width - 1)) - 1
            oor += int(np.count_nonzero((acc < lo) | (acc > hi)))
            out[m] = accumulate_width(acc, acc_width, mode)
        return out.reshape(M, oh, ow), oor

    pc = np.ascontiguousarray(patches, dtype=np.int16)
    wc = np.ascontiguousarray(np.asarray(w_q).reshape(M, K), dtype=np.int16)
    out = np.empty((M, P), dtype=np.int32)
    oor = ctypes.c_int64(0)

    if bias_q is None:
        bptr = ctypes.cast(None, ctypes.POINTER(ctypes.c_int32))
    else:
        bq = np.ascontiguousarray(bias_q, dtype=np.int32)
        bptr = bq.ctypes.data_as(ctypes.POINTER(ctypes.c_int32))

    lib.conv_bitexact(pc, wc, out, P, K, M, int(shift), int(acc_width),
                      _MODE[mode], bptr, ctypes.byref(oor))
    return out.astype(np.int64).reshape(M, oh, ow), int(oor.value)


def conv2d_hw(x_q, w_q, shift, stride=1, pad=0, acc_width=20, bias_q=None,
              polyphase=POLYPHASE):
    """Hardware-ordered, bit-exact convolution (see conv_ref.hw_conv2d).

    Returns (out (M,E,E) int64, stats dict). This is the one the golden
    references come from.
    """
    lib = _load()
    if lib is False:
        return hw_conv2d(x_q, w_q, shift, stride, pad, acc_width, bias_q, polyphase)
    M, C, R, S = w_q.shape
    xp = np.pad(np.asarray(x_q, np.int64), ((0, 0), (pad, pad), (pad, pad)))
    Hp, Wp = xp.shape[1], xp.shape[2]
    E = (Hp - R) // stride + 1
    xc = np.ascontiguousarray(xp, dtype=np.int16)
    wc = np.ascontiguousarray(w_q, dtype=np.int16)
    out = np.empty((M, E, E), dtype=np.int32)
    stats = np.zeros(3, dtype=np.int64)
    if bias_q is None:
        bptr = ctypes.cast(None, ctypes.POINTER(ctypes.c_int32))
    else:
        bq = np.ascontiguousarray(bias_q, dtype=np.int32)
        bptr = bq.ctypes.data_as(ctypes.POINTER(ctypes.c_int32))
    lib.conv_hw(xc, wc, out, C, Hp, Wp, M, R, S, E, int(stride), int(bool(polyphase)),
                int(shift), int(acc_width), bptr, stats)
    return out.astype(np.int64), dict(pe_wraps=int(stats[0]),
                                      max_partial=int(stats[1]),
                                      acc_out_of_range=int(stats[2]))
