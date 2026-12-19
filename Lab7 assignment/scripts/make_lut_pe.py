#!/usr/bin/env python3
"""
make_lut_pe.py -- generate eyeriss_rs_pe_lut.v from the Lab 5 PE
ELCT918 Lab Assignment 7, Task 4.2 step 3

Task 4.2 asks for the array built twice: once with the multiply in a DSP48E1
and once with it forced into LUTs. The comparison only means something if the
two circuits are otherwise identical, so the LUT variant is generated from the
Lab 5 source rather than written by hand, with exactly two changes:

    1. module eyeriss_rs_pe  ->  module eyeriss_rs_pe_lut
    2. (* use_dsp = "no" *) attached to the product wire

The Lab 5 file is never modified. Re-run this if Lab 5 ever changes.

    python make_lut_pe.py
    python make_lut_pe.py --src ../../Lab5*/rtl/eyeriss_rs_pe.v
"""

import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_SRC = os.path.join(HERE, "..", "rtl", "eyeriss_rs_pe.v")
DEFAULT_DST = os.path.join(HERE, "..", "rtl", "eyeriss_rs_pe_lut.v")

PRODUCT = "    wire signed [2*DW-1:0] product  = x_r * w_r;"
MODULE = "module eyeriss_rs_pe #("

BANNER = """//============================================================================
// eyeriss_rs_pe_lut.v -- Eyeriss PE with the multiplier forced into LUTs
// ELCT918 Lab Assignment 7, Task 4.2 step 3
//
// GENERATED FILE. This is rtl/eyeriss_rs_pe.v from Lab Assignment 5 with
// exactly two changes:
//   1. the module is renamed eyeriss_rs_pe_lut
//   2. (* use_dsp = "no" *) is attached to the product wire
// Nothing else differs, so the two variants are the same circuit built from
// different primitives -- which is the whole point of the comparison. The
// Lab 5 source is left untouched; regenerate with scripts/make_lut_pe.py.
//
// Original header follows.
//----------------------------------------------------------------------------
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=DEFAULT_SRC)
    ap.add_argument("--dst", default=DEFAULT_DST)
    a = ap.parse_args()

    src = os.path.abspath(a.src)
    dst = os.path.abspath(a.dst)

    with open(src) as f:
        s = f.read()

    if MODULE not in s:
        sys.exit(f"could not find '{MODULE}' in {src}")
    if PRODUCT not in s:
        sys.exit(f"could not find the product wire in {src}\n"
                 f"expected: {PRODUCT}")

    s = s.replace(MODULE, "module eyeriss_rs_pe_lut #(", 1)
    s = s.replace(PRODUCT, '    (* use_dsp = "no" *)\n' + PRODUCT, 1)

    # splice the provenance banner in front of the original header
    if s.startswith("//=") :
        first_rule_end = s.index("\n") + 1
        s = BANNER + s[first_rule_end:]
    else:
        s = BANNER + s

    with open(dst, "w") as f:
        f.write(s)

    print(f"wrote {dst}")
    print("  module renamed  -> eyeriss_rs_pe_lut")
    print('  attribute added -> (* use_dsp = "no" *)')


if __name__ == "__main__":
    main()
