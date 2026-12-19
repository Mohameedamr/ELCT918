"""
board_run.py - AlexNet conv1-conv5 on the board, every layer tiled (tiler.py),
bit-exact check against the Task 1 references, and (optionally) top-1/top-5.

    python board_run.py --com COM4 --images 5            # Level C: 5 images, all layers
    python board_run.py --com COM4 --images 5 --ddr      # same, weights held in the board's DDR2
    python board_run.py --com COM4 --images 100 --classify --labels ..\\..\\elct918_task1\\elct918\\imagenet_val100\\labels.txt

Inputs come from the Task 1 build folder: hex/<image>_input.hex, hex/convN_w.hex,
hex/convN_b.hex, layer_config.txt, and ref/<image>_convN_out.hex for the check.
For --images above 5, re-run Task 1 with --refs 100 first so every image has its
input (and reference) files.

Max pooling runs on the PC (the FPGA does all the convolutions).

--ddr: all conv1-conv5 weights (2.5 M words, 5 MB) are written ONCE into the
board's DDR2 at the start (Ethernet buffer id 3). After that every call sends
only its input window and bias over Ethernet; the weights are copied
DDR2 -> weight buffer on the FPGA with the 'D' command.
"""
import argparse, glob, json, os, sys, time
import numpy as np
import tiler
from board import Board

HERE = os.path.dirname(os.path.abspath(__file__))
TASK1 = os.path.normpath(os.path.join(HERE, "..", "..", "elct918_task1", "elct918"))
LAYERS = [("conv1", 3, 64, 11, 4, 2, 224, 16, True), ("conv2", 64, 192, 5, 1, 2, 27, 24, True),
          ("conv3", 192, 384, 3, 1, 1, 13, 24, False), ("conv4", 384, 256, 3, 1, 1, 13, 16, False),
          ("conv5", 256, 256, 3, 1, 1, 13, 16, True)]


def rd(path, width=16):
    v = np.array([int(l.split()[0], 16) for l in open(path) if l.strip() and not l.startswith("//")],
                 np.int64)
    return np.where(v >= 1 << (width - 1), v - (1 << width), v)


def maxpool(y, k=3, s=2):
    C, H, _ = y.shape
    Eo = (H - k) // s + 1
    out = np.empty((C, Eo, Eo), np.int64)
    for i in range(Eo):
        for j in range(Eo):
            out[:, i, j] = y[:, i * s:i * s + k, j * s:j * s + k].reshape(C, -1).max(1)
    return out


def run_layer(bd, L, x, w, b, shift, osh, log, ddr=None):
    """ddr = (base, {(m0, c0): (offset, length)}) when the weights are in DDR2."""
    name, C, M, R, U, pad, H, p, pool = L
    pl = tiler.plan(C, M, R, U, pad, H, p, shift, osh)
    E, Ec = pl["E"], pl["Ec"]
    out = np.zeros((M, E, E), np.int64)
    t0, cyc, n = time.perf_counter(), 0, 0
    for c in tiler.calls(pl, x, w, b):
        if ddr is None:
            bd.load(c["ifmap"], c["w"], c["b"])
        else:
            base, where = ddr
            off, ln = where[c["key"]]
            assert ln == len(c["w"])
            bd.load(c["ifmap"], None, c["b"])
            bd.copy(1, base + off, ln)
            if n == 0:                       # spot check: the copy really is the weights
                got = bd.read_buf(1, ln)
                if got != [v & 0xFFFF for v in c["w"]]:
                    raise IOError(f"{name}: weights copied from DDR2 differ from the file")
        bd.set_cfg(c["cfg"])
        cyc += bd.run()
        n += 1
        if c["read"]:
            m0, m1, oy, ox = c["read"]
            v = np.array(bd.read_out((m1 - m0) * Ec * Ec)).reshape(m1 - m0, Ec, Ec)
            out[m0:m1, oy:oy + Ec, ox:ox + Ec] = v
    log(f"    {name}: {n} calls, {cyc:,d} engine cycles ({cyc / 50e3:.1f} ms at 50 MHz), "
        f"{time.perf_counter() - t0:.1f} s wall")
    return out, cyc


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--com", required=True)
    ap.add_argument("--baud", type=int, default=921600)
    ap.add_argument("--build", default=os.path.join(TASK1, "build"))
    ap.add_argument("--images", type=int, default=5)
    ap.add_argument("--layers", default="conv1,conv2,conv3,conv4,conv5")
    ap.add_argument("--classify", action="store_true", help="top-1/top-5 with the AlexNet classifier on the PC")
    ap.add_argument("--labels", default=os.path.join(TASK1, "imagenet_val100", "labels.txt"))
    ap.add_argument("--gap-us", type=float, default=100)
    ap.add_argument("--ddr", action="store_true", help="keep the weights in the board's DDR2")
    ap.add_argument("--ddr-gap-us", type=float, default=400, help="packet gap while filling DDR2")
    a = ap.parse_args()

    logf = open(os.path.join(HERE, "board_run.log"), "a")
    def log(s):
        print(s); logf.write(s + "\n"); logf.flush()

    cfgrows = {r[0]: r for r in (l.split() for l in open(os.path.join(a.build, "layer_config.txt"))
                                 if l.strip() and not l.startswith("//"))}
    W = {L[0]: (rd(os.path.join(a.build, "hex", f"{L[0]}_w.hex")).reshape(L[2], L[1], L[3], L[3]),
                rd(os.path.join(a.build, "hex", f"{L[0]}_b.hex"), 32)) for L in LAYERS}
    stems = sorted(os.path.basename(f)[:-len("_input.hex")]
                   for f in glob.glob(os.path.join(a.build, "hex", "*_input.hex")))[:a.images]
    if not stems:
        sys.exit("no hex/<image>_input.hex files in the build folder")
    want = a.layers.split(",")

    clf = None
    if a.classify:
        import torch, torchvision
        model = torchvision.models.alexnet(weights="IMAGENET1K_V1").eval()
        clf = model.classifier
        summ = json.load(open(os.path.join(a.build, "task1_summary.json")))
        out_frac = summ["layers"][-1].get("out_frac")
        labels = {l.split()[0].rsplit(".", 1)[0]: int(l.split()[1]) for l in open(a.labels) if l.strip()}
        top1 = top5 = 0

    bd = Board(a.com, a.baud, gap_us=a.gap_us)
    log(f"ping: {bd.ping()}   ({time.strftime('%Y-%m-%d %H:%M')})")
    ddr = {}
    if a.ddr:
        st = bd.wait_ddr_ready()
        log("DDR2 calibrated; writing all weights into DDR2 once ...")
        base, t0 = 0, time.perf_counter()
        for L in LAYERS:
            if L[0] not in want:
                break
            name, C, M, R, U, pad, H, p, _ = L
            pl = tiler.plan(C, M, R, U, pad, H, p)
            flat, where = tiler.weight_blocks(pl, W[name][0])
            bd.load_ddr(flat, base, gap_us=a.ddr_gap_us)
            ddr[name] = (base, where)
            log(f"    {name}: {len(flat):,d} weight words at DDR2 word {base:#08x}")
            base += (len(flat) + 1023) // 1024 * 1024
        log(f"    {base * 2 / 1e6:.1f} MB in {time.perf_counter() - t0:.1f} s, resends {bd.resends}")
    total_bad, total_cyc = 0, 0
    for k, stem in enumerate(stems):
        log(f"image {k + 1}/{len(stems)}: {stem}")
        x = rd(os.path.join(a.build, "hex", f"{stem}_input.hex")).reshape(3, 224, 224)
        img_cyc = 0
        for L in LAYERS:
            name, pool = L[0], L[8]
            if name not in want:
                break
            shift, osh = int(cfgrows[name][5]), int(cfgrows[name][6])
            y, cyc = run_layer(bd, L, x, *W[name], shift, osh, log, ddr.get(name))
            img_cyc += cyc
            reff = os.path.join(a.build, "ref", f"{stem}_{name}_out.hex")
            if os.path.exists(reff):
                ref = rd(reff).reshape(y.shape)
                bad = int((y != ref).sum())
                total_bad += bad
                log(f"      {name} output vs reference: {bad} mismatches of {y.size}")
            x = maxpool(y) if pool else y
        total_cyc += img_cyc
        if clf is not None:
            import torch
            f = torch.from_numpy(x.astype(np.float32) / float(2 ** out_frac)).reshape(1, -1)
            lg = clf(f).detach().numpy()[0]
            tk = list(np.argsort(-lg)[:5])
            lab = labels.get(stem)
            top1 += int(tk[0] == lab); top5 += int(lab in tk)
            log(f"      top-5 {tk}, label {lab}")
    log(f"\nengine cycles per image (all calls): {total_cyc / len(stems):,.0f} "
        f"= {total_cyc / len(stems) / 50e3:.1f} ms at 50 MHz; Ethernet resends {bd.resends}")
    if clf is not None:
        log(f"BOARD ACCURACY on {len(stems)} images: top-1 {100 * top1 / len(stems):.1f}%  "
            f"top-5 {100 * top5 / len(stems):.1f}%")
    log("BOARD PASS (all layers bit-exact)" if total_bad == 0 else f"BOARD FAIL: {total_bad} mismatches")


if __name__ == "__main__":
    main()
