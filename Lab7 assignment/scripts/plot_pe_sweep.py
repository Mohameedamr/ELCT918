#!/usr/bin/env python3
"""
plot_pe_sweep.py -- figures for ELCT918 Lab Assignment 7, Task 4.2

Reads either
  * pe_sweep_from_reports.csv  (parse_util_reports.py, has a variant column), or
  * pe_sweep_<variant>_<mode>.csv  (sweep_pe_array.tcl)
and draws utilisation against N_PE, one line per variant, with the 100 %
ceiling marked. The point of the plot is to show *which line reaches the
ceiling first*, because that resource is the answer to "name the resource
that limits the design".

    python plot_pe_sweep.py                    # every CSV it can find in ../sim
    python plot_pe_sweep.py a.csv b.csv

Writes pe_sweep.png next to the first CSV.
"""

import csv
import glob
import os
import re
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
SIMDIR = os.path.join(HERE, "..", "sim")

# panel -> (preferred column, fallback column)
PANELS = [
    ("Slice LUT",      "slice_lut_pct", "lut_pct"),
    ("LUT as Memory",  "lut_mem_pct",   "lutram_pct"),
    ("Flip-flop",      "ff_pct",        None),
    ("DSP48E1",        "dsp_pct",       None),
    ("Block RAM tile", "bram_pct",      "tiles_pct"),
]

STYLE = {
    "dsp":  ("#2C5F8A", "o", "-",  "DSP multiplier"),
    "lut":  ("#B5651D", "s", "--", "LUT multiplier"),
    "spad": ("#2E7D32", "^", "-.", "DSP + private spad"),
}


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def load(path):
    """-> {variant: [rows]}"""
    out = {}
    fallback = None
    m = re.search(r"pe_sweep_([a-z]+)_", os.path.basename(path))
    if m:
        fallback = m.group(1)

    with open(path, newline="") as f:
        for r in csv.DictReader(f):
            if r.get("status") not in (None, "", "ok"):
                continue
            var = r.get("variant") or fallback or "?"
            n = num(r.get("n_pe"))
            if n is None:
                continue
            row = {"n": int(n), "wns": num(r.get("wns_ns"))}
            for _, pref, alt in PANELS:
                v = num(r.get(pref))
                if v is None and alt:
                    v = num(r.get(alt))
                row[pref] = v
            out.setdefault(var, []).append(row)

    for v in out.values():
        v.sort(key=lambda d: d["n"])
    return out


def main():
    paths = sys.argv[1:]
    if not paths:
        paths = sorted(glob.glob(os.path.join(SIMDIR, "pe_sweep*.csv")))
    paths = [os.path.abspath(p) for p in paths if os.path.exists(p)]
    if not paths:
        sys.exit("no pe_sweep*.csv found -- run the sweep or "
                 "scripts/parse_util_reports.py first")

    data = {}
    for p in paths:
        for var, rows in load(p).items():
            data.setdefault(var, []).extend(rows)
    # de-duplicate by N_PE, last one wins
    for var in data:
        seen = {}
        for r in data[var]:
            seen[r["n"]] = r
        data[var] = [seen[k] for k in sorted(seen)]
    data = {k: v for k, v in data.items() if v}
    if not data:
        sys.exit("CSVs contained no usable rows")

    fig, axes = plt.subplots(2, 3, figsize=(13.5, 7.4))
    axes = axes.ravel()

    for ax, (label, pref, _) in zip(axes, PANELS):
        for var, rows in sorted(data.items()):
            colour, marker, ls, legend = STYLE.get(var, ("#666666", "x", ":", var))
            xs = [r["n"] for r in rows if r.get(pref) is not None]
            ys = [r[pref] for r in rows if r.get(pref) is not None]
            if xs:
                ax.plot(xs, ys, marker=marker, ls=ls, color=colour,
                        label=legend, lw=1.6, ms=5)
        ax.axhline(100, color="#C62828", lw=1.1, ls=":")
        ax.set_xscale("log", base=2)
        ax.set_xlabel("N_PE")
        ax.set_ylabel("utilisation (%)")
        ax.set_title(label, fontsize=10.5)
        ax.grid(alpha=0.25, lw=0.6)
        ax.spines[["top", "right"]].set_visible(False)

    # sixth panel: WNS, the other way a sweep can end
    ax = axes[5]
    drew = False
    for var, rows in sorted(data.items()):
        colour, marker, ls, legend = STYLE.get(var, ("#666666", "x", ":", var))
        xs = [r["n"] for r in rows if r.get("wns") is not None]
        ys = [r["wns"] for r in rows if r.get("wns") is not None]
        if xs:
            ax.plot(xs, ys, marker=marker, ls=ls, color=colour,
                    label=legend, lw=1.6, ms=5)
            drew = True
    ax.axhline(0, color="#C62828", lw=1.1, ls=":")
    ax.set_xscale("log", base=2)
    ax.set_xlabel("N_PE")
    ax.set_ylabel("WNS (ns)")
    ax.set_title("Worst negative slack at 100 MHz", fontsize=10.5)
    ax.grid(alpha=0.25, lw=0.6)
    ax.spines[["top", "right"]].set_visible(False)
    if not drew:
        ax.text(0.5, 0.5,
                "no WNS data yet\nrun the sweep in impl mode",
                ha="center", va="center", transform=ax.transAxes,
                fontsize=9.5, color="#888888")

    handles, labels = axes[0].get_legend_handles_labels()
    fig.legend(handles, labels, loc="upper center", ncol=max(1, len(labels)),
               frameon=False, fontsize=10, bbox_to_anchor=(0.5, 1.0))
    fig.suptitle("Eyeriss PE array on XC7A100T — the first resource to reach "
                 "100 % is the one that limits the design",
                 y=0.935, fontsize=11.5)
    fig.tight_layout(rect=[0, 0, 1, 0.90])

    out = os.path.join(os.path.dirname(paths[0]), "pe_sweep.png")
    fig.savefig(out, dpi=200)
    print("wrote", out)


if __name__ == "__main__":
    main()
