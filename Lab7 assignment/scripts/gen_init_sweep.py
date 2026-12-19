#!/usr/bin/env python3
"""
gen_init_sweep.py -- init files for the maximum-depth sweep
ELCT918 Lab Assignment 7, Task 4.1 steps 1, 2 and 4

Task 4.1 asks for the largest memory that can be **initialised with
$readmemh** and implemented. That makes the init file part of the experiment
rather than a convenience, so the depths are chosen from the device's actual
block RAM geometry rather than picked round.

For each width, three depths:

  fit    the largest power of two that fits  -- 128 of the 135 tiles, ~94.8 %
  full   exactly 135 tiles                   -- 100.0 % block RAM
  over   twice the fit depth                 -- must fail; step 4 wants the
                                                message Vivado produces

The per-tile word capacity comes from the RAMB36E1 aspect ratios. A 36 kbit
tile can be configured 32K x 1, 16K x 2, 8K x 4, 4K x 9, 2K x 18 or 1K x 36,
so the widest mode that still covers the data width decides how many words
one tile holds:

    DATA_W   mode used   words per tile
      8       4K x 9         4096
      16      2K x 18        2048
      18      2K x 18        2048
      32      1K x 36        1024
      36      1K x 36        1024

Values follow the same rule as gen_init.py and tb_bram.v: address 0 is BEEF,
address 1 is CAFE, everything else is its own address, masked to DATA_W.

    python gen_init_sweep.py              # write every file the sweep needs
    python gen_init_sweep.py --list       # just show the plan and the sizes
    python gen_init_sweep.py --clean      # delete them again afterwards

Around 25 MB in total, so do not commit them. Keep the generator and one
small sample file in git; the sweep regenerates the rest in under a minute.
"""

import argparse
import os

TILES = 135                      # RAMB36 equivalents on XC7A100T
WORDS_PER_TILE = {8: 4096, 16: 2048, 18: 2048, 32: 1024, 36: 1024}


def plan():
    """(width, depth, label) for every point the depth sweep needs."""
    out = []
    for w, per_tile in sorted(WORDS_PER_TILE.items()):
        full = TILES * per_tile
        fit = 1 << (full.bit_length() - 1)      # largest power of two <= full
        out.append((w, fit, "fit"))
        out.append((w, full, "full"))
        out.append((w, fit * 2, "over"))
    return out


def init_val(addr, width):
    if addr == 0:
        raw = 0xBEEF
    elif addr == 1:
        raw = 0xCAFE
    else:
        raw = addr
    return raw & ((1 << width) - 1)


def write_file(path, width, depth):
    digits = (width + 3) // 4
    fmt = "%0{}x\n".format(digits)
    chunk = []
    with open(path, "w") as f:
        f.write("// DATA_W=%d DEPTH=%d\n" % (width, depth))
        f.write("// addr 0 = BEEF, addr 1 = CAFE, else the address itself\n")
        for a in range(depth):
            chunk.append(fmt % init_val(a, width))
            if len(chunk) >= 65536:
                f.writelines(chunk)
                chunk = []
        if chunk:
            f.writelines(chunk)


def name(width, depth):
    return "init_w%d_d%d.mem" % (width, depth)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--outdir", default=os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "mem"))
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--clean", action="store_true")
    ap.add_argument("--points", nargs="*", metavar="W:D",
                    help="extra refinement points, e.g. 18:229376 36:98304")
    a = ap.parse_args()

    outdir = os.path.abspath(a.outdir)
    rows = plan()
    if a.points:
        rows = [(int(p.split(":")[0]), int(p.split(":")[1]), "refine") for p in a.points]

    if a.list:
        print("%-7s %-10s %-6s %-9s %-10s %s" %
              ("DATA_W", "DEPTH", "label", "tiles", "BRAM %", "approx size"))
        for w, d, lab in rows:
            tiles = d / WORDS_PER_TILE[w]
            size = d * ((w + 3) // 4 + 1)
            print("%-7d %-10d %-6s %-9.1f %-10.1f %.1f MB" %
                  (w, d, lab, tiles, 100.0 * tiles / TILES, size / 1e6))
        return

    if a.clean:
        n = 0
        for w, d, _ in rows:
            p = os.path.join(outdir, name(w, d))
            if os.path.exists(p):
                os.remove(p)
                n += 1
        print("removed %d files from %s" % (n, outdir))
        return

    os.makedirs(outdir, exist_ok=True)
    print("writing to %s" % outdir)
    for w, d, lab in rows:
        p = os.path.join(outdir, name(w, d))
        write_file(p, w, d)
        print("  %-28s %-6s %10d words x %2d bits  %6.1f MB" %
              (name(w, d), lab, d, w, os.path.getsize(p) / 1e6))


if __name__ == "__main__":
    main()
