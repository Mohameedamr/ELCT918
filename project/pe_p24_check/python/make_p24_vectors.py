"""
Check the Lab 5 PE at the exact configurations the project's mapping uses.

The PE header comment says cfg_p is 1..16, but the psum spad has 24 entries
and cfg_p is 5 bits, and the Day 2 mapping runs conv2/conv3 at p = 24. Lab 5
only ever tested p <= 16. These vectors test every job shape the project uses,
with full-range 16-bit data so that products truncate and psums wrap.

Reuses Lab 5's own golden model and cycle-accurate model (ref_model.py), and
writes vectors in the same concatenated format, so the UNCHANGED Lab 5
testbench reads them.

Run from this folder:   python make_p24_vectors.py
Then:                   ..\\sim\\run_p24_check.bat   (Vivado command prompt)
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
LAB5_PY = os.path.join(HERE, "..", "..", "..", "Lab5 assignment", "python")
sys.path.insert(0, os.path.abspath(LAB5_PY))
import ref_model as rm   # noqa: E402

# name, S, p, E, shift, gate, zero_frac, seed   -- one per job shape in the plan
CASES = [
    ("conv1_phase_S3_p16_E55", 3, 16, 55, 13, 1, 0.30, 11),
    ("conv1_phase_S2_p16_E55", 2, 16, 55, 13, 1, 0.30, 12),  # phase 3 has 2 taps
    ("conv2_S5_p24_E27",       5, 24, 27, 13, 1, 0.40, 13),
    ("conv3_S3_p24_E13",       3, 24, 13, 13, 1, 0.50, 14),
    ("conv45_S3_p16_E13",      3, 16, 13, 13, 1, 0.50, 15),
    ("p24_wrap_stress",        5, 24, 20,  9, 0, 0.00, 16),  # forces psum wraps
]


def make(S, p, E, zero_frac, seed):
    rng = random.Random(seed)
    W = E + S - 1
    ifmap = [0 if rng.random() < zero_frac else rng.randint(-32768, 32767)
             for _ in range(W)]
    filters = [[rng.randint(-32768, 32767) for _ in range(S)] for _ in range(p)]
    return ifmap, filters


def main():
    out = os.path.join(HERE, "..", "vec")
    os.makedirs(out, exist_ok=True)
    all_i, all_f, all_e, cfg = [], [], [], []
    print(f"{'case':26} {'S':>2} {'p':>3} {'E':>3} {'cycles':>7} {'formula':>7}")
    for name, S, p, E, shift, gate, zf, seed in CASES:
        ifmap, filters = make(S, p, E, zf, seed)
        gold = rm.conv1d_ref(ifmap, filters, shift)
        model = rm.PECycleModel(ifmap, filters, shift, gate)
        assert model.run() == gold, f"{name}: cycle model != golden"
        formula = S + E * (S * p + p + 2)
        print(f"{name:26} {S:2d} {p:3d} {E:3d} {model.cycles:7d} {formula:7d}")
        cfg += [S, p, E, shift, gate, len(all_i), len(all_f), len(all_e)]
        all_i += ifmap
        all_f += [filters[k][s] for k in range(p) for s in range(S)]
        all_e += [v for (_, _, v) in gold]

    def dump(fn, words):
        with open(os.path.join(out, fn), "w") as f:
            f.write("\n".join(rm.hx(v) for v in words) + "\n")

    dump("all_ifmap.hex", all_i)
    dump("all_filt.hex", all_f)
    dump("all_exp.hex", all_e)
    dump("all_cfg.hex", cfg)
    dump("meta.hex", [len(CASES), 8, len(all_i), len(all_f), len(all_e)])
    print(f"\n{len(CASES)} cases written to {os.path.abspath(out)}")


if __name__ == "__main__":
    main()
