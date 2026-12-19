"""Independent check: rebuild every reference from the EXPORTED hex files
(input, weights, bias, layer_config.txt) and compare bit for bit.
This is exactly what the RTL will see, so if this passes the hex files are
self-consistent.   Run:  python verify_refs.py ..\\build ILSVRC2012_val_00000001
"""
import sys, numpy as np
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fastconv
from quantize import requantize, maxpool
B = sys.argv[1] if len(sys.argv) > 1 else os.path.join("..", "build")
img = sys.argv[2] if len(sys.argv) > 2 else "ILSVRC2012_val_00000001"
def rd(p, bits):
    v = np.array([int(l, 16) for l in open(p) if l.strip() and not l.startswith("//")], np.int64)
    return np.where(v >= 1 << (bits - 1), v - (1 << bits), v)
cfg = [l.split() for l in open(f"{B}/layer_config.txt") if not l.startswith("//")]
shapes = {"conv1": (64, 3, 11), "conv2": (192, 64, 5), "conv3": (384, 192, 3), "conv4": (256, 384, 3), "conv5": (256, 256, 3)}
x = rd(f"{B}/hex/{img}_input.hex", 16).reshape(3, 224, 224)
xr = rd(f"{B}/ref/{img}_input.hex", 16).reshape(3, 224, 224)
print("input hex == ref input:", np.array_equal(x, xr))
for name, st, pad, wf, xf, sh, osh, of, pool in cfg:
    M, C, k = shapes[name]
    w = rd(f"{B}/hex/{name}_w.hex", 16).reshape(M, C, k, k)
    b = rd(f"{B}/hex/{name}_b.hex", 32)
    acc, s = fastconv.conv2d_hw(x, w, int(sh), int(st), int(pad), 20, b)
    y = requantize(np.maximum(acc, 0), int(osh))
    yp = maxpool(y) if pool == "1" else y
    res = [f"{name}: pe_wraps={s['pe_wraps']} max_psum={s['max_partial']} acc_oor={s['acc_out_of_range']} bias_max={np.abs(b).max()} sat16={int((np.maximum(acc,0)>>int(osh) > 32767).sum())}"]
    for tag, arr, bits in (("acc", acc, 32), ("out", y, 16), ("pool", yp, 16)):
        p = f"{B}/ref/{img}_{name}_{tag}.hex"
        try:
            ref = rd(p, bits).reshape(arr.shape)
            res.append(f"{tag} mismatches={int((ref != arr).sum())}/{arr.size}")
        except FileNotFoundError:
            pass
    print("  ".join(res))
    x = yp
