"""
ELCT918 Project - Task 1: Model Preparation.

Run this on YOUR machine (it needs torch, torchvision and the ImageNet images).

    pip install torch torchvision pillow numpy
    gcc -O3 -march=native -shared -fPIC -o libconv.so conv_kernel.c
    python3 task1_prepare_model.py --images /path/to/val --labels labels.txt

What it does, in the order the brief asks for:
  1. loads torchvision AlexNet (IMAGENET1K_V1) and the validation subset,
     measures float32 top-1 and top-5
  2. quantizes conv1-conv5 to the Lab 5 PE number format and measures accuracy
     again with a BIT-ACCURATE model of the hardware
  3. dumps every layer's reference output for N images
  4. exports weights and inputs as $readmemh hex files

--------------------------------------------------------------------------
LABEL ORDERING - READ THIS, IT COSTS PEOPLE A FULL DAY
--------------------------------------------------------------------------
The ILSVRC2012 devkit's ground-truth file uses ILSVRC2012_IDs (1..1000) which
are NOT torchvision's class indices. torchvision orders classes by sorted WNID.
Feeding devkit IDs straight in gives roughly 0.1% accuracy.

--labels must contain torchvision-order indices 0..999, one line per image:

    ILSVRC2012_val_00000001.JPEG 65
    ILSVRC2012_val_00000002.JPEG 970

The HuggingFace `imagenet-1k` validation split already uses this ordering.
If float top-1 comes out below 30% this script stops and tells you.
"""

import argparse
import json
import os
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from quantize import (ALEXNET_SPEC, ConvLayerSpec, calibrate, forward_fixed)
from hexdump import write_mem, write_layer_config
import fastconv

IMAGENET_MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
IMAGENET_STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)


def load_image(path):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    w, h = im.size
    s = 256 / min(w, h)
    im = im.resize((round(w * s), round(h * s)), Image.BILINEAR)
    w, h = im.size
    left, top = (w - 224) // 2, (h - 224) // 2
    im = im.crop((left, top, left + 224, top + 224))
    x = np.asarray(im, dtype=np.float32) / 255.0
    x = (x - IMAGENET_MEAN) / IMAGENET_STD
    return np.ascontiguousarray(x.transpose(2, 0, 1))


def read_labels(path):
    pairs = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.replace(",", " ").split()
            pairs.append((parts[0], int(parts[-1])))
    return pairs


def topk_from_logits(logits, k=5):
    return np.argsort(-logits)[:k]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--images", required=True, help="directory of validation JPEGs")
    ap.add_argument("--labels", required=True, help="filename<space>label(0..999) per line")
    ap.add_argument("--n", type=int, default=100, help="images to evaluate")
    ap.add_argument("--refs", type=int, default=5, help="images to dump references for")
    ap.add_argument("--calib", type=int, default=8, help="images used for calibration")
    ap.add_argument("--acc-width", type=int, default=20,
                    help="cross-PE accumulator width in bits (see accumulator_width.py)")
    ap.add_argument("--acc-mode", default="wrap", choices=["wrap", "saturate"],
                    help="wrap = hardware-ordered, bit-exact to the RTL (use this)")
    ap.add_argument("--out", default="../build", help="output directory")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    os.makedirs(os.path.join(args.out, "hex"), exist_ok=True)
    os.makedirs(os.path.join(args.out, "ref"), exist_ok=True)

    if not fastconv.available():
        print("WARNING: libconv.so not built, using the slow NumPy path.")
        print("         gcc -O3 -march=native -shared -fPIC -o libconv.so conv_kernel.c\n")

    import torch
    import torchvision

    print("Loading AlexNet (IMAGENET1K_V1) ...")
    model = torchvision.models.alexnet(weights="IMAGENET1K_V1").eval()

    conv_idx = [0, 3, 6, 8, 10]
    weights = [model.features[i].weight.detach().numpy().astype(np.float64) for i in conv_idx]
    biases = [model.features[i].bias.detach().numpy().astype(np.float64) for i in conv_idx]

    pairs = read_labels(args.labels)[: args.n]
    print(f"Loading {len(pairs)} images from {args.images} ...")
    images, labels, names = [], [], []
    for fn, lab in pairs:
        p = os.path.join(args.images, fn)
        if not os.path.exists(p):
            print(f"  missing: {p}")
            continue
        images.append(load_image(p))
        labels.append(lab)
        names.append(fn)
    if not images:
        sys.exit("No images loaded -- check --images and --labels.")

    # ---------------- 1. float accuracy ----------------
    print("\n[1] float32 accuracy")
    top1 = top5 = 0
    float_logits = []
    with torch.no_grad():
        for x, lab in zip(images, labels):
            t = torch.from_numpy(x.astype(np.float32)).unsqueeze(0)
            lg = model(t).numpy()[0]
            float_logits.append(lg)
            tk = topk_from_logits(lg)
            top1 += int(tk[0] == lab)
            top5 += int(lab in tk)
    f1, f5 = 100 * top1 / len(images), 100 * top5 / len(images)
    print(f"    top-1 = {f1:.1f}%   top-5 = {f5:.1f}%   (n={len(images)})")
    if f1 < 30:
        sys.exit("\nFloat top-1 is implausibly low. Your labels are almost certainly in\n"
                 "ILSVRC devkit order, not torchvision order. See the note at the top.")

    # ---------------- 2. calibrate + quantized accuracy ----------------
    print(f"\n[2] quantizing conv1-conv5  (accumulator {args.acc_width} bits, {args.acc_mode})")
    specs = [ConvLayerSpec(s.name, s.stride, s.pad, s.pool_after) for s in ALEXNET_SPEC]
    calibrate(specs, weights, biases, images[: args.calib],
              acc_width=args.acc_width, verbose=True)

    classifier = model.classifier
    q1 = q5 = 0
    with torch.no_grad():
        for i, (x, lab) in enumerate(zip(images, labels)):
            feat = forward_fixed(specs, x, acc_width=args.acc_width, mode=args.acc_mode)
            f = feat.astype(np.float32) / float(2 ** specs[-1].out_frac)
            t = torch.from_numpy(f).unsqueeze(0).flatten(1)
            lg = classifier(t).numpy()[0]
            tk = topk_from_logits(lg)
            q1 += int(tk[0] == lab)
            q5 += int(lab in tk)
            if (i + 1) % 20 == 0:
                print(f"    {i+1}/{len(images)} images")
    qa1, qa5 = 100 * q1 / len(images), 100 * q5 / len(images)

    print("\n    accuracy summary")
    print(f"      float32    top-1 {f1:5.1f}%   top-5 {f5:5.1f}%")
    print(f"      quantized  top-1 {qa1:5.1f}%   top-5 {qa5:5.1f}%")
    print(f"      drop       top-1 {f1-qa1:5.1f} pts  top-5 {f5-qa5:5.1f} pts")

    # ---------------- 3. per-layer references ----------------
    print(f"\n[3] dumping references for {args.refs} images")
    for i in range(min(args.refs, len(images))):
        dump = {}
        forward_fixed(specs, images[i], acc_width=args.acc_width,
                      mode=args.acc_mode, dump=dump)
        stem = os.path.splitext(names[i])[0]
        for key, val in dump.items():
            w = 32 if key.endswith("_acc") else 16
            path = os.path.join(args.out, "ref", f"{stem}_{key}.hex")
            write_mem(path, val, width=w,
                      header=f"{key} shape={tuple(val.shape)} image={names[i]}")
        print(f"    {stem}: {len(dump)} tensors")

    # ---------------- 4. weights and inputs as hex ----------------
    print("\n[4] exporting weights and inputs")
    for spec in specs:
        write_mem(os.path.join(args.out, "hex", f"{spec.name}_w.hex"), spec.w_q,
                  16, f"{spec.name} weights shape={tuple(spec.w_q.shape)}")
        write_mem(os.path.join(args.out, "hex", f"{spec.name}_b.hex"), spec.b_q,
                  32, f"{spec.name} bias (accumulator format)")
    from quantize import quantize_tensor
    for i in range(min(args.refs, len(images))):
        stem = os.path.splitext(names[i])[0]
        write_mem(os.path.join(args.out, "hex", f"{stem}_input.hex"),
                  quantize_tensor(images[i], specs[0].x_frac), 16,
                  f"input image {names[i]} x_frac={specs[0].x_frac}")

    write_layer_config(os.path.join(args.out, "layer_config.txt"), specs, args.acc_width)
    with open(os.path.join(args.out, "task1_summary.json"), "w") as f:
        json.dump({
            "n_images": len(images), "acc_width": args.acc_width,
            "acc_mode": args.acc_mode,
            "float_top1": f1, "float_top5": f5,
            "quant_top1": qa1, "quant_top5": qa5,
            "layers": [s.as_dict() for s in specs],
        }, f, indent=2)

    print(f"\nDone. Everything is in {os.path.abspath(args.out)}")
    print("  layer_config.txt   per-layer constants your RTL needs")
    print("  hex/               weights, biases, input images")
    print("  ref/               golden outputs for the self-checking testbench")
    print("  task1_summary.json accuracy numbers for the report")


if __name__ == "__main__":
    main()
