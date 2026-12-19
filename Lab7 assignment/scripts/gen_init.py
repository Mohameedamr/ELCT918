#!/usr/bin/env python3
"""
gen_init.py -- generate $readmemh preload files for the parameterised block RAM
ELCT918 Lab Assignment 7, Task 2.1

The rule, kept identical in tb/tb_bram.v so the testbench and the memory file
can never silently disagree:

    address 0  ->  0xBEEF      (a recognisable marker, truncated to DATA_W)
    address 1  ->  0xCAFE
    otherwise  ->  the address itself

Every value is masked to DATA_W bits and printed with the exact number of hex
digits $readmemh expects, so an 18-bit memory gets 5 digits and a 36-bit
memory gets 9.

Usage
    python gen_init.py                      # all widths used in Task 4.1
    python gen_init.py --width 16 --depth 4096
    python gen_init.py --outdir ../mem
"""

import argparse
import os

WIDTHS = [8, 16, 18, 32, 36]
DEPTH_DEFAULT = 4096


def init_val(addr: int, width: int) -> int:
    """The preload rule. Must stay in step with init_val() in tb_bram.v."""
    if addr == 0:
        raw = 0xBEEF
    elif addr == 1:
        raw = 0xCAFE
    else:
        raw = addr
    return raw & ((1 << width) - 1)


def write_file(path: str, width: int, depth: int) -> None:
    digits = (width + 3) // 4
    with open(path, "w") as f:
        f.write(f"// init file for DATA_W={width} DEPTH={depth}\n")
        f.write("// addr 0 = BEEF, addr 1 = CAFE, else the address itself\n")
        for a in range(depth):
            f.write(f"{init_val(a, width):0{digits}x}\n")
    print(f"  {path}  ({depth} words x {width} bits, {digits} hex digits)")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--width", type=int, help="single data width (bits)")
    p.add_argument("--depth", type=int, default=DEPTH_DEFAULT)
    p.add_argument("--outdir", default=os.path.join(os.path.dirname(__file__),
                                                    "..", "mem"))
    a = p.parse_args()

    outdir = os.path.abspath(a.outdir)
    os.makedirs(outdir, exist_ok=True)
    print(f"writing to {outdir}")

    widths = [a.width] if a.width else WIDTHS
    for w in widths:
        name = f"init_w{w}_d{a.depth}.mem"
        write_file(os.path.join(outdir, name), w, a.depth)


if __name__ == "__main__":
    main()
