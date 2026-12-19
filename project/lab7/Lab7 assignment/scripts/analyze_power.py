"""
analyze_power.py -- ELCT918 Lab 7, Task 3: tables and plots from the power runs

Reads (run from sim/):
    power_bram.csv, power_bram_toggle.csv      from scripts/power_bram.tcl
    power_ddr.csv,  power_ddr_toggle.csv       from scripts/power_ddr.tcl
    reports/power_<case>.xpe                   full-precision power per element

report_power's text summary rounds to 1 mW, which hides most of the BRAM
pattern effect (it is a few hundred microwatts). The .xpe export carries the
same numbers to 1 uW, so the clocks / logic+signals / BRAM columns are taken
from it. The I/O column always comes from the .rpt (the xpe does not total
it); for DDR2 its differences are several mW, well above the rounding.

Writes:
    power_task3.csv              every case, mW, with the fine-grained columns
    power_vs_pattern.png         dynamic power vs data pattern, per memory
    power_vs_toggle.png          dynamic power vs toggle rate, per memory

    python -I ../scripts/analyze_power.py
"""
import csv
import os
import re
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

PATTERNS = ["zeros", "ones", "alt", "55aa", "lfsr"]
PLABEL = {"zeros": "all 0s", "ones": "all 1s", "alt": "0s/1s alt.",
          "55aa": "5555/AAAA", "lfsr": "LFSR"}
C_WRITE, C_READ = "#257de0", "#f47230"     # reference palette slots 1, 2
INK, INK2, GRID = "#191919", "#666666", "#e6e6e6"


def xpe_sums(path):
    """Sum the 'power' attribute per element type (W)."""
    s = defaultdict(float)
    if not os.path.exists(path):
        return s
    txt = open(path).read()
    for tag, p in re.findall(r'<([A-Z_]+)\b[^>]*\bpower="([0-9.eE+-]+)"', txt):
        s[tag] += float(p)
    return s


def f(x):
    try:
        return float(x)
    except (TypeError, ValueError):
        return 0.0


def load(csvfile, tagfn):
    rows = []
    for r in csv.DictReader(open(csvfile)):
        tag = tagfn(r)
        x = xpe_sums(os.path.join("reports", "power_%s.xpe" % tag))
        mw = lambda k: 1000.0 * f(r.get(k))
        row = {
            "memory": r["memory"], "operation": r["operation"],
            "case": r.get("pattern_name") or ("%s%%" % r.get("toggle_pct")),
            "total_mW": mw("total_w"), "dynamic_mW": mw("dynamic_w"),
            "static_mW": mw("static_w"),
            "clocks_mW": 1000 * x["CLOCK"] if x else mw("clocks_w"),
            "logic_signals_mW": 1000 * x["LOGIC"] if x else mw("logic_w") + mw("signals_w"),
            "bram_mW": 1000 * x["BRAM"] if x else mw("bram_w"),
            "io_mW": mw("io_w"),
            "mmcm_mW": mw("mmcm_w"), "pll_mW": mw("pll_w"), "phaser_mW": mw("phaser_w"),
            "confidence": r.get("confidence", ""),
        }
        # fine-grained dynamic: for BRAM the whole design is clocks + logic +
        # BRAM (+ I/O, zero here); for DDR2 add the rounded I/O / MMCM / PLL /
        # PHASER rows, which do not change with the data apart from I/O.
        row["dynamic_fine_mW"] = (row["clocks_mW"] + row["logic_signals_mW"] +
                                  row["bram_mW"] + row["io_mW"] + row["mmcm_mW"] +
                                  row["pll_mW"] + row["phaser_mW"])
        rows.append(row)
    return rows


bram = load("power_bram.csv", lambda r: "bram_%s_%s" % (r["operation"], r["pattern_name"]))
ddr = load("power_ddr.csv", lambda r: "ddr_%s_%s" % (r["operation"], r["pattern_name"]))
bram_fp = []
if os.path.exists("power_bram_firstpass.csv"):
    bram_fp = [r for r in load("power_bram_firstpass.csv",
                               lambda r: "bram_%s_%s_firstpass" % (r["operation"], r["pattern_name"]))
               if r["operation"] == "write"]
    for r in bram_fp:
        r["operation"] = "write_firstpass"
bram_t = load("power_bram_toggle.csv", lambda r: "bram_toggle_%s" % r["toggle_pct"])
ddr_t = load("power_ddr_toggle.csv", lambda r: "ddr_toggle_%s" % r["toggle_pct"])

cols = ["memory", "operation", "case", "total_mW", "dynamic_mW", "dynamic_fine_mW",
        "static_mW", "clocks_mW", "logic_signals_mW", "bram_mW", "io_mW",
        "mmcm_mW", "pll_mW", "phaser_mW", "confidence"]
with open("power_task3.csv", "w", newline="") as fh:
    w = csv.writer(fh)
    w.writerow(cols)
    for r in bram + bram_fp + ddr + bram_t + ddr_t:
        w.writerow([r[c] if isinstance(r[c], str) else "%.3f" % r[c] for c in cols])

# console table
print("%-5s %-6s %-6s %9s %9s %8s %8s %8s %8s" % (
    "mem", "op", "case", "dyn_fine", "clocks", "log+sig", "BRAM", "I/O", "total"))
for r in bram + bram_fp + ddr + bram_t + ddr_t:
    print("%-5s %-6s %-6s %9.3f %9.3f %8.3f %8.3f %8.1f %8.1f" % (
        r["memory"], r["operation"], r["case"], r["dynamic_fine_mW"], r["clocks_mW"],
        r["logic_signals_mW"], r["bram_mW"], r["io_mW"], r["total_mW"]))


# ---------------------------------------------------------------- plots
def style(ax, title, ylabel):
    ax.set_title(title, color=INK, fontsize=11, loc="left")
    ax.set_ylabel(ylabel, color=INK2, fontsize=9)
    ax.grid(axis="y", color=GRID, linewidth=0.8)
    ax.set_axisbelow(True)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color("#bbbbbb")
    ax.tick_params(colors=INK2, labelsize=8.5)


def by_op(rows, op):
    d = {r["case"]: r["dynamic_fine_mW"] for r in rows if r["operation"] == op}
    return [d.get(p) for p in PATTERNS]


fig, axes = plt.subplots(1, 2, figsize=(10.5, 3.9))
for ax, rows, name in ((axes[0], bram, "Block RAM (32-bit, 100 MHz)"),
                       (axes[1], ddr, "DDR2 (16-bit, via MIG)")):
    x = range(len(PATTERNS))
    for op, c, m in (("write", C_WRITE, "o"), ("read", C_READ, "s")):
        y = by_op(rows, op)
        ax.plot(x, y, color=c, linewidth=2, marker=m, markersize=8,
                markeredgecolor="white", markeredgewidth=2, label=op + " only")
        ax.annotate(op, (len(PATTERNS) - 1, y[-1]), xytext=(8, 0),
                    textcoords="offset points", va="center", color=INK, fontsize=9)
    ax.set_xticks(list(x))
    ax.set_xticklabels([PLABEL[p] for p in PATTERNS])
    ax.set_xlim(-0.3, len(PATTERNS) - 0.3)
    style(ax, name, "dynamic power (mW)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
fig.suptitle("Task 3 - dynamic on-chip power vs data pattern "
             "(y-axes do not start at zero)", color=INK2, fontsize=9, x=0.01, ha="left")
fig.tight_layout()
fig.savefig("power_vs_pattern.png", dpi=180)

fig, axes = plt.subplots(1, 2, figsize=(10.5, 3.9))
for ax, rows, name in ((axes[0], bram_t, "Block RAM, write only"),
                       (axes[1], ddr_t, "DDR2, write only")):
    xs = [float(r["case"].rstrip("%")) for r in rows]
    ys = [r["dynamic_fine_mW"] for r in rows]
    ax.plot(xs, ys, color=C_WRITE, linewidth=2, marker="o", markersize=8,
            markeredgecolor="white", markeredgewidth=2)
    for xv, yv in zip(xs, ys):
        if xv in (0, 100):
            ax.annotate("%.1f mW" % yv if yv < 100 else "%.0f mW" % yv, (xv, yv),
                        xytext=(10, -2) if xv == 0 else (0, 9),
                        textcoords="offset points",
                        ha="left" if xv == 0 else "center", va="center" if xv == 0 else "bottom",
                        color=INK, fontsize=8.5)
    ax.set_xticks([0, 25, 50, 100])
    ax.set_xlabel("data toggle rate (% of the net's clock)", color=INK2, fontsize=9)
    style(ax, name, "dynamic power (mW)")
fig.suptitle("Task 3 - dynamic on-chip power vs toggle rate of the data nets "
             "(static probability 0.5; y-axes do not start at zero)",
             color=INK2, fontsize=9, x=0.01, ha="left")
fig.tight_layout()
fig.savefig("power_vs_toggle.png", dpi=180)
print("\nwrote power_task3.csv, power_vs_pattern.png, power_vs_toggle.png")
