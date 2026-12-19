"""
Prepare the inputs of tb_conv_layer.v for one layer.

Real AlexNet layer, from the Task 1 build folder:
    python prep_layer_tb.py --layer conv3 --image ILSVRC2012_val_00000001 --out ..\\sim

Small synthetic layer (fast; exercises padding, stride-4 polyphase, partial
groups and PE psum wraps), reference from the Day 1/2 bit-exact model:
    python prep_layer_tb.py --synthetic stride4 --out ..\\sim

Writes tb_cfg.hex, tb_in.hex, tb_w.hex, tb_b.hex, tb_ref_out.hex and, if the
layer pools, tb_ref_pool.hex into --out.
"""
import argparse, math, os, shutil, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
DAY1 = os.path.normpath(os.path.join(HERE, "..", "..", "elct918_task1", "elct918", "python"))
BUILD = os.path.normpath(os.path.join(DAY1, "..", "build"))

# name: (C, M, R, stride, pad, H, E, p, pool)   -- p from mapping_plan.py
ALEXNET = {
    "conv1": (3,   64, 11, 4, 2, 224, 55, 16, True),
    "conv2": (64, 192,  5, 1, 2,  27, 27, 24, True),
    "conv3": (192, 384, 3, 1, 1,  13, 13, 24, False),
    "conv4": (384, 256, 3, 1, 1,  13, 13, 16, False),
    "conv5": (256, 256, 3, 1, 1,  13, 13, 16, True),
}
PREV = {"conv1": "input", "conv2": "conv1_pool", "conv3": "conv2_pool",
        "conv4": "conv3_out", "conv5": "conv4_out"}

SYNTH = {   # name: (C, M, R, stride, pad, H, p, pool, shift, out_shift, seed)
    "stride1": (5, 20, 3, 1, 1, 13, 8, True, 11, 2, 1),    # partial m-, e- and unit-groups
    "stride4": (3, 8, 11, 4, 2, 31, 8, True, 12, 3, 2),    # conv1-style polyphase
    "k5p24":   (4, 24, 5, 1, 2, 11, 24, False, 12, 2, 3),  # conv2-style, p = 24
}


def derived(C, M, R, U, pad, H, E, p):
    nph = U if U > 1 else 1
    Su = math.ceil(R / nph)
    L = E + Su - 1
    units = C * R * nph
    job = Su + E * (Su * p + p + 2)
    est = math.ceil(M / p) * math.ceil(E / 8) * math.ceil(units / 8) * job
    return nph, Su, L, est


def write_hex(path, vals, width=16):
    mask = (1 << width) - 1
    with open(path, "w") as f:
        f.write("\n".join(f"{int(v) & mask:0{width // 4}x}" for v in np.ravel(vals)) + "\n")


def write_cfg(out, C, M, R, U, pad, H, E, p, shift, out_shift, pool):
    nph, Su, L, est = derived(C, M, R, U, pad, H, E, p)
    Eo = (E - 3) // 2 + 1 if pool else 0
    words = [C, M, R, U, nph, pad, H, E, p, Su, L, shift, out_shift, int(pool), Eo,
             min(est // 1000, 0xFFFF)]
    write_hex(os.path.join(out, "tb_cfg.hex"), words)
    print(f"config: C={C} M={M} R={R} U={U} phases={nph} pad={pad} H={H} E={E} "
          f"p={p} Su={Su} L={L} shift={shift} out_shift={out_shift} pool={pool}")
    print(f"plan estimate: {est:,d} cycles of PE compute")


def real(a):
    C, M, R, U, pad, H, E, p, pool = ALEXNET[a.layer]
    rows = {r[0]: r for r in (l.split() for l in open(os.path.join(a.build, "layer_config.txt"))
                              if l.strip() and not l.startswith("//"))}
    shift, out_shift = int(rows[a.layer][5]), int(rows[a.layer][6])
    write_cfg(a.out, C, M, R, U, pad, H, E, p, shift, out_shift, pool)
    ref = os.path.join(a.build, "ref")
    cp = lambda src, dst: shutil.copyfile(src, os.path.join(a.out, dst))
    cp(os.path.join(ref, f"{a.image}_{PREV[a.layer]}.hex"), "tb_in.hex")
    cp(os.path.join(a.build, "hex", f"{a.layer}_w.hex"), "tb_w.hex")
    cp(os.path.join(a.build, "hex", f"{a.layer}_b.hex"), "tb_b.hex")
    cp(os.path.join(ref, f"{a.image}_{a.layer}_out.hex"), "tb_ref_out.hex")
    if pool:
        cp(os.path.join(ref, f"{a.image}_{a.layer}_pool.hex"), "tb_ref_pool.hex")
    print(f"files for {a.layer}, image {a.image}, written to {os.path.abspath(a.out)}")


def synthetic(a):
    sys.path.insert(0, DAY1)
    import fastconv
    from quantize import requantize, maxpool
    C, M, R, U, pad, H, p, pool, shift, out_shift, seed = SYNTH[a.synthetic]
    E = (H + 2 * pad - R) // U + 1
    rng = np.random.default_rng(seed)
    x = rng.integers(0, 6000, size=(C, H, H))                # ReLU'd activations
    x[rng.random(x.shape) < 0.3] = 0                         # some zeros (gating)
    w = rng.integers(-9000, 9000, size=(M, C, R, R))
    b = rng.integers(-20000, 20000, size=M)
    acc, st = fastconv.conv2d_hw(x, w, shift, U, pad, 20, b)
    y = requantize(np.maximum(acc, 0), out_shift)
    print(f"reference: {st['pe_wraps']} PE psum wraps, {st['acc_out_of_range']} accumulator wraps")
    write_cfg(a.out, C, M, R, U, pad, H, E, p, shift, out_shift, pool)
    write_hex(os.path.join(a.out, "tb_in.hex"), x)
    write_hex(os.path.join(a.out, "tb_w.hex"), w)
    write_hex(os.path.join(a.out, "tb_b.hex"), b, 32)
    write_hex(os.path.join(a.out, "tb_ref_out.hex"), y)
    if pool:
        write_hex(os.path.join(a.out, "tb_ref_pool.hex"), maxpool(y))
    print(f"synthetic layer '{a.synthetic}' written to {os.path.abspath(a.out)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--layer", choices=list(ALEXNET))
    ap.add_argument("--image", default="ILSVRC2012_val_00000001")
    ap.add_argument("--synthetic", choices=list(SYNTH))
    ap.add_argument("--build", default=BUILD)
    ap.add_argument("--out", default=os.path.join(HERE, "..", "sim"))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    if a.synthetic:
        synthetic(a)
    elif a.layer:
        real(a)
    else:
        ap.error("give --layer or --synthetic")


if __name__ == "__main__":
    main()
