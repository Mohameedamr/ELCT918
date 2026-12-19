"""Prove in Python that the tiled, chunked layer equals the whole layer bit for bit."""
import os, sys, time
import numpy as np
sys.path.insert(0, sys.argv[1])               # Task 1 python folder (fastconv, quantize)
import fastconv
from quantize import requantize
import tiler

ALEX = {"conv1": (3, 64, 11, 4, 2, 224, 16), "conv2": (64, 192, 5, 1, 2, 27, 24),
        "conv3": (192, 384, 3, 1, 1, 13, 24), "conv4": (384, 256, 3, 1, 1, 13, 16),
        "conv5": (256, 256, 3, 1, 1, 13, 16)}
rng = np.random.default_rng(918)

def wrap20(a):
    a = np.asarray(a, np.int64) & 0xFFFFF
    return np.where(a >= 1 << 19, a - (1 << 20), a)

for name, (C, M, R, U, pad, H, p) in ALEX.items():
    shift, osh = 13, 1
    x = rng.integers(0, 3000, size=(C, H, H)); x[rng.random(x.shape) < 0.4] = 0
    w = rng.integers(-600, 600, size=(M, C, R, R))
    b = rng.integers(-50000, 50000, size=M)
    full, st = fastconv.conv2d_hw(x, w, shift, U, pad, 20, b)
    ref = requantize(np.maximum(full, 0), osh)
    pl = tiler.plan(C, M, R, U, pad, H, p)
    E, Ec = pl["E"], pl["Ec"]
    out = np.full((M, E, E), -1, np.int64)
    acc = None
    t0 = time.time(); n = 0
    for call in tiler.calls(pl, x, w, b):
        cf = call["cfg"]; Cc, Mc, Hc = cf[0], cf[1], cf[6]
        xi = np.array(call["ifmap"]).reshape(Cc, Hc, Hc)
        wi = np.array(call["w"]).reshape(Mc, Cc, R, R)
        part, _ = fastconv.conv2d_hw(xi, wi, shift, U, 0, 20, np.array(call["b"]))
        acc = wrap20(acc + part) if call["cont"] else part
        if call["read"]:
            m0, m1, oy, ox = call["read"]
            out[m0:m1, oy:oy + Ec, ox:ox + Ec] = requantize(np.maximum(wrap20(acc), 0), osh)
        n += 1
    bad = int((out != ref).sum())
    print(f"{name}: {tiler.summary(pl)}; PE wraps {st['pe_wraps']}; "
          f"mismatches {bad} of {ref.size}  ({time.time()-t0:.1f} s)")
