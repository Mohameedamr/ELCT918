"""
make_tiled_tb.py - stream of tiled calls for tb_tiled.v (a real layer, no Ethernet/UART)

    python make_tiled_tb.py --ref <folder with tb_*.hex of a real layer> --layer conv3 [--mgroups 2]
Writes tiled_calls.hex, tiled_ref.hex (expected outputs of the m-groups run), tiled.vh
"""
import argparse, os
import numpy as np
import tiler

ALEX = {"conv1": (3, 64, 11, 4, 2, 224, 16), "conv2": (64, 192, 5, 1, 2, 27, 24),
        "conv3": (192, 384, 3, 1, 1, 13, 24), "conv4": (384, 256, 3, 1, 1, 13, 16),
        "conv5": (256, 256, 3, 1, 1, 13, 16)}

def rd(path):
    return [int(l.split()[0], 16) for l in open(path) if l.strip() and not l.startswith("//")]

def s16(v): return v - 65536 if v >= 32768 else v
def s32(v): return v - (1 << 32) if v >= 1 << 31 else v

ap = argparse.ArgumentParser()
ap.add_argument("--ref", required=True); ap.add_argument("--layer", required=True)
ap.add_argument("--mgroups", type=int, default=0, help="only the first N filter chunks (0 = all)")
ap.add_argument("--out", default=".")
a = ap.parse_args()
C, M, R, U, pad, H, p = ALEX[a.layer]
cfg = rd(os.path.join(a.ref, "tb_cfg.hex"))
shift, osh = cfg[11], cfg[12]
E = (H + 2 * pad - R) // U + 1
x = np.array([s16(v) for v in rd(os.path.join(a.ref, "tb_in.hex"))[:C * H * H]]).reshape(C, H, H)
w = np.array([s16(v) for v in rd(os.path.join(a.ref, "tb_w.hex"))[:M * C * R * R]]).reshape(M, C, R, R)
b = np.array([s32(v) for v in rd(os.path.join(a.ref, "tb_b.hex"))[:M]])
ref = np.array(rd(os.path.join(a.ref, "tb_ref_out.hex"))[:M * E * E]).reshape(M, E, E)

pl = tiler.plan(C, M, R, U, pad, H, p, shift, osh)
if a.mgroups:
    pl["mgroups"] = pl["mgroups"][:a.mgroups]
print(tiler.summary(pl))
words, n_calls, n_reads, refs = [], 0, 0, []
for c in tiler.calls(pl, x, w, b):
    rdinfo = c["read"]
    hdr = [0xCA11, len(c["ifmap"]), len(c["w"]), len(c["b"]), 1 if rdinfo else 0]
    if rdinfo:
        m0, m1, oy, ox = rdinfo
        hdr += [m1 - m0, pl["Ec"]]
        blk = ref[m0:m1, oy:oy + pl["Ec"], ox:ox + pl["Ec"]].ravel().tolist()
        refs += blk; n_reads += 1
    else:
        hdr += [0, 0]
    words += hdr + c["cfg"] + [v & 0xFFFF for v in c["ifmap"]] + [v & 0xFFFF for v in c["w"]]
    words += [(v >> 16) & 0xFFFF for v in [bb & 0xFFFFFFFF for bb in c["b"]]]   # bias hi
    words += [v & 0xFFFF for v in c["b"]]                                     # bias lo
    n_calls += 1
words.append(0xE0F0)
with open(os.path.join(a.out, "tiled_calls.hex"), "w") as f:
    f.write("".join(f"{v:04x}\n" for v in words))
with open(os.path.join(a.out, "tiled_ref.hex"), "w") as f:
    f.write("".join(f"{v:04x}\n" for v in refs))
with open(os.path.join(a.out, "tiled.vh"), "w") as f:
    f.write(f"localparam N_WORDS = {len(words)};\nlocalparam N_REF = {len(refs)};\n")
print(f"{n_calls} calls, {n_reads} tile reads, {len(refs)} outputs to check, {len(words)} stream words")
