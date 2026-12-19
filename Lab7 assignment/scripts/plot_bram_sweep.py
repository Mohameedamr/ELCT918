#!/usr/bin/env python3
"""
plot_bram_sweep.py -- figure for ELCT918 Lab Assignment 7, Task 4.1

Reads bram_size_sweep.csv (written by scripts/sweep_bram_size.tcl) and draws
storage efficiency against data width, one bar group per depth, with the
measured primitive counts annotated.

    python plot_bram_sweep.py                       # reads ../sim/bram_size_sweep.csv
    python plot_bram_sweep.py path/to/sweep.csv

Writes bram_size_sweep.png next to the CSV.
"""

import csv
import os
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_CSV = os.path.join(HERE, "..", "sim", "bram_size_sweep.csv")


def load(path):
    rows = []
    with open(path, newline="") as f:
        for r in csv.DictReader(f):
            rows.append({
                "w": int(r["data_w"]),
                "d": int(r["depth"]),
                "rb18": int(r["ramb18"]),
                "rb36": int(r["ramb36"]),
                "eta": float(r["eta_percent"]),
            })
    return rows


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_CSV
    path = os.path.abspath(path)
    rows = load(path)

    widths = sorted({r["w"] for r in rows})
    depths = sorted({r["d"] for r in rows})
    x = np.arange(len(widths))
    bar_w = 0.8 / len(depths)

    fig, ax = plt.subplots(figsize=(8.2, 4.6))

    for i, d in enumerate(depths):
        etas, labels = [], []
        for w in widths:
            m = next(r for r in rows if r["w"] == w and r["d"] == d)
            etas.append(m["eta"])
            parts = []
            if m["rb18"]:
                parts.append(f"{m['rb18']}×B18")
            if m["rb36"]:
                parts.append(f"{m['rb36']}×B36")
            labels.append(" ".join(parts))

        off = (i - (len(depths) - 1) / 2) * bar_w
        # colour carries the message (100 % or not); depth is the hatch
        colours = ["#2E7D32" if e >= 99.9 else "#5B7FA6" for e in etas]
        bars = ax.bar(x + off, etas, bar_w * 0.92, color=colours,
                      edgecolor="white", linewidth=0.8,
                      hatch="" if i == 0 else "//")
        for b, e, lab in zip(bars, etas, labels):
            ax.text(b.get_x() + b.get_width() / 2, e + 1.4, f"{e:.1f}%",
                    ha="center", va="bottom", fontsize=8, fontweight="bold")
            ax.text(b.get_x() + b.get_width() / 2, 3, lab, ha="center",
                    va="bottom", fontsize=7, rotation=90, color="white")

    ax.axhline(100, color="#2E7D32", lw=0.9, ls=":", zorder=0)
    ax.axhline(88.9, color="#999999", lw=0.9, ls=":", zorder=0)

    ax.set_xticks(x)
    ax.set_xticklabels([str(w) for w in widths])
    ax.set_xlabel("DATA_W  (bits per word)")
    ax.set_ylabel("storage efficiency  η  (%)")
    ax.set_title("Block RAM storage efficiency on XC7A100T\n"
                 "widths that are multiples of 9 waste nothing; "
                 "powers of two forfeit the parity bits",
                 fontsize=10.5)
    ax.set_ylim(0, 122)

    from matplotlib.patches import Patch
    handles = [
        Patch(facecolor="#9AA7B4", edgecolor="white",
              label=f"depth {depths[0]}"),
        Patch(facecolor="#9AA7B4", edgecolor="white", hatch="//",
              label=f"depth {depths[1]}"),
        Patch(facecolor="#2E7D32", edgecolor="white", label="η = 100 %"),
        Patch(facecolor="#5B7FA6", edgecolor="white", label="parity bits wasted"),
    ]
    ax.legend(handles=handles, frameon=False, loc="upper left",
              fontsize=8.5, ncol=4, bbox_to_anchor=(0.0, 1.02),
              handlelength=1.4, columnspacing=1.1)
    ax.spines[["top", "right"]].set_visible(False)
    ax.grid(axis="y", alpha=0.25, lw=0.6)
    fig.tight_layout()

    out = os.path.join(os.path.dirname(path), "bram_size_sweep.png")
    fig.savefig(out, dpi=200)
    print("wrote", out)


if __name__ == "__main__":
    main()
