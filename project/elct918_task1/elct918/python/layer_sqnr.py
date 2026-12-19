"""
Per-layer SQNR (fixed point vs float) with the REAL AlexNet weights, plus a
count of PE psum wraps over all 100 images. Numbers for the report.

Run (same folder and arguments as task1_prepare_model.py):
    python layer_sqnr.py --images ..\\imagenet_val100 --labels ..\\imagenet_val100\\labels.txt

Calibration is the same deterministic procedure as task1 (first 8 images), so
the shifts come out identical to build\\layer_config.txt; the script checks.
Writes build\\layer_sqnr.json.
"""
import argparse, json, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from quantize import (ALEXNET_SPEC, ConvLayerSpec, calibrate, quantize_tensor,
                      requantize, maxpool)
from task1_prepare_model import load_image, read_labels
import fastconv

POOL_AFTER = [True, True, False, False, True]


def sqnr_db(ref, got):
    ref, got = np.asarray(ref, float), np.asarray(got, float)
    noise = np.sum((ref - got) ** 2)
    return float("inf") if noise == 0 else 10 * np.log10(np.sum(ref ** 2) / noise)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--images", required=True)
    ap.add_argument("--labels", required=True)
    ap.add_argument("--n", type=int, default=100)
    ap.add_argument("--sqnr-images", type=int, default=10)
    ap.add_argument("--calib", type=int, default=8)
    ap.add_argument("--out", default=os.path.join("..", "build"))
    a = ap.parse_args()

    import torch, torchvision
    model = torchvision.models.alexnet(weights="IMAGENET1K_V1").eval()
    conv_idx = [0, 3, 6, 8, 10]
    W = [model.features[i].weight.detach().numpy().astype(np.float64) for i in conv_idx]
    Bs = [model.features[i].bias.detach().numpy().astype(np.float64) for i in conv_idx]

    pairs = read_labels(a.labels)[: a.n]
    imgs = [load_image(os.path.join(a.images, fn)) for fn, _ in pairs]

    specs = [ConvLayerSpec(s.name, s.stride, s.pad, s.pool_after) for s in ALEXNET_SPEC]
    calibrate(specs, W, Bs, imgs[: a.calib], acc_width=20, verbose=False)
    cfg = os.path.join(a.out, "layer_config.txt")
    if os.path.exists(cfg):
        rows = [l.split() for l in open(cfg) if l.strip() and not l.startswith("//")]
        same = all(int(r[5]) == s.shift and int(r[6]) == s.out_shift for r, s in zip(rows, specs))
        print("shifts identical to build\\layer_config.txt:", same)

    # float activations straight from torchvision, layer by layer
    feats = model.features
    stages = [(0, 2, 2), (3, 5, 5), (6, 8, None), (8, 10, None), (10, 12, 12)]  # conv, relu-end, pool idx

    sq = {s.name: [] for s in specs}
    wraps = {s.name: 0 for s in specs}
    peaks = {s.name: 0 for s in specs}
    sat = {s.name: 0 for s in specs}
    for i, x in enumerate(imgs):
        xq = quantize_tensor(x, specs[0].x_frac)
        t = torch.from_numpy(x.astype(np.float32)).unsqueeze(0)
        for l, (spec, (c0, c1, pidx)) in enumerate(zip(specs, stages)):
            acc, st = fastconv.conv2d_hw(xq, spec.w_q, spec.shift, spec.stride,
                                         spec.pad, 20, spec.b_q)
            wraps[spec.name] += st["pe_wraps"]
            peaks[spec.name] = max(peaks[spec.name], st["max_partial"])
            r = np.maximum(acc, 0) >> spec.out_shift
            sat[spec.name] += int((r > 32767).sum())
            y = requantize(np.maximum(acc, 0), spec.out_shift)
            with torch.no_grad():
                t = feats[c1 - 1](feats[c0](t))          # conv + ReLU in float
            if i < a.sqnr_images:
                sq[spec.name].append(sqnr_db(t[0].numpy(), y / 2.0 ** spec.out_frac))
            if spec.pool_after:
                y = maxpool(y)
                with torch.no_grad():
                    t = feats[pidx](t)
            xq = y
        if (i + 1) % 20 == 0:
            print(f"  {i + 1}/{len(imgs)} images")

    print(f"\n{'layer':6} {'shift':>5} {'SQNR dB':>8} {'PE wraps':>9} {'max psum':>9} {'16b sat':>8}")
    out = {}
    for s in specs:
        m = float(np.mean(sq[s.name]))
        print(f"{s.name:6} {s.shift:5d} {m:8.1f} {wraps[s.name]:9d} {peaks[s.name]:9d} {sat[s.name]:8d}")
        out[s.name] = dict(shift=s.shift, out_shift=s.out_shift, sqnr_db=m,
                           pe_wraps_100img=wraps[s.name], max_psum=peaks[s.name],
                           requant_saturations=sat[s.name])
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, "layer_sqnr.json"), "w") as f:
        json.dump(out, f, indent=2)
    print(f"\nwritten {os.path.join(a.out, 'layer_sqnr.json')}")


if __name__ == "__main__":
    main()
