#!/usr/bin/env python3
"""
parse_util_reports.py -- build a correct CSV from Vivado's utilisation reports
ELCT918 Lab Assignment 7, Task 4.2

Why this exists: counting primitives with `get_cells` does NOT give you
utilisation, and the first version of sweep_pe_array.tcl got this wrong in two
directions at once.

  * Two LUT5s pack into one LUT6 **site**, so a count of LUT cells
    over-states logic LUTs. At N_PE = 128 the cell count was 62 395 while
    Vivado reports 57 866 sites.
  * Distributed RAM also lives in LUT sites, and a cell count of RAMD/RAMS
    primitives misses that two RAMD32 share one LUT6. 17 503 cells is
    14 431 sites -- and those sites were left out of the LUT total entirely.

Net effect: the script reported 98.4 % LUT at N_PE = 128 when the real figure
is **114.0 %**, i.e. the design does not fit. The utilisation report is the
authority; `get_cells` is for finding things, not for measuring them.

This reads the reports the sweep already wrote, so the synthesis pass does not
need re-running.

    python parse_util_reports.py                  # reads ../sim/reports
    python parse_util_reports.py path/to/reports
"""

import csv
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT = os.path.join(HERE, "..", "sim", "reports")

ROWS = {
    "slice_lut": r"Slice LUTs\*?",
    "lut_logic": r"LUT as Logic",
    "lut_mem":   r"LUT as Memory",
    "ff":        r"Slice Registers",
    "dsp":       r"DSPs",
    "bram":      r"Block RAM Tile",
}

FIELDS = ["variant", "n_pe",
          "slice_lut", "slice_lut_pct",
          "lut_logic", "lut_logic_pct",
          "lut_mem", "lut_mem_pct",
          "ff", "ff_pct",
          "dsp", "dsp_pct",
          "bram", "bram_pct",
          "wns_ns", "power_w", "status"]


def merge_impl(records, simdir):
    """Fold WNS and power in from any pe_sweep_<variant>_impl.csv.

    Those two columns are trustworthy even in CSVs written by the old,
    cell-counting version of the sweep: they come from get_timing_paths and
    report_power, not from get_cells. Only the utilisation columns were
    wrong, and those are being replaced here anyway.
    """
    by_key = {(r["variant"], r["n_pe"]): r for r in records}
    for path in sorted(glob.glob(os.path.join(simdir, "pe_sweep_*_impl.csv"))):
        m = re.search(r"pe_sweep_([a-z]+)_impl", os.path.basename(path))
        if not m:
            continue
        variant = m.group(1)
        with open(path, newline="") as f:
            for row in csv.DictReader(f):
                try:
                    n = int(row["n_pe"])
                except (KeyError, ValueError):
                    continue
                rec = by_key.get((variant, n))
                if rec is None:
                    rec = {"variant": variant, "n_pe": n}
                    for k in FIELDS:
                        rec.setdefault(k, "")
                    records.append(rec)
                    by_key[(variant, n)] = rec
                for src, dst in (("wns_ns", "wns_ns"), ("power_w", "power_w"),
                                 ("status", "status")):
                    v = row.get(src, "")
                    if v not in ("", "n/a", None):
                        rec[dst] = v
        print("merged timing/power from", os.path.basename(path))
    records.sort(key=lambda r: (r["variant"], r["n_pe"]))
    return records


def row(text, name):
    """(used, available, percent) for one utilisation row."""
    m = re.search(
        r"\|\s*" + name + r"\s*\|\s*(\d+)\s*\|\s*\d+\s*\|\s*([\d.]+)\s*\|\s*([\d.]+)\s*\|",
        text)
    if not m:
        return None
    return int(m.group(1)), float(m.group(2)), float(m.group(3))


def main():
    rdir = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else DEFAULT)
    if not os.path.isdir(rdir):
        sys.exit("no such directory: " + rdir)

    found = []
    for fn in os.listdir(rdir):
        m = re.match(r"util_([a-z]+)_N(\d+)\.rpt$", fn)
        if m:
            found.append((m.group(1), int(m.group(2)), os.path.join(rdir, fn)))
    if not found:
        sys.exit("no util_<variant>_N<n>.rpt files in " + rdir)

    found.sort(key=lambda t: (t[0], t[1]))
    out = []
    for variant, n, path in found:
        text = open(path, errors="replace").read()
        rec = {"variant": variant, "n_pe": n}
        for key, pat in ROWS.items():
            r = row(text, pat)
            if r is None:
                rec[key] = ""
                rec[key + "_pct"] = ""
            else:
                rec[key] = r[0]
                rec[key + "_pct"] = r[2]
        rec["wns_ns"] = ""
        rec["power_w"] = ""
        rec["status"] = "ok"
        out.append(rec)

    simdir = os.path.dirname(rdir)
    out = merge_impl(out, simdir)

    dest = os.path.join(simdir, "pe_sweep_from_reports.csv")
    with open(dest, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        for rec in out:
            w.writerow(rec)
    print("wrote", dest)

    # also print it, with the ceiling flagged
    print()
    print(f"{'var':5s} {'N_PE':>5s} {'SliceLUT':>9s} {'%':>7s} "
          f"{'LUTmem':>8s} {'%mem':>6s} {'FF':>7s} {'%':>6s} "
          f"{'DSP':>4s} {'BRAM':>5s} {'WNS':>7s} {'P(W)':>6s}")
    print("-" * 95)
    for r in out:
        flag = ""
        if (r["slice_lut_pct"] or 0) > 100:
            flag = "  <-- DOES NOT FIT"
        elif str(r.get("status", "")).upper() == "FAILED":
            flag = "  <-- FAILED"
        print(f"{r['variant']:5s} {r['n_pe']:5d} {r['slice_lut']:>9} "
              f"{r['slice_lut_pct']:>7} {r['lut_mem']:>8} "
              f"{r['lut_mem_pct']:>6} {r['ff']:>7} {r['ff_pct']:>6} "
              f"{r['dsp']:>4} {r['bram']:>5} "
              f"{str(r.get('wns_ns','')):>7} {str(r.get('power_w','')):>6}{flag}")

    # per-PE slope from the two largest points of each variant
    print()
    for variant in sorted({r["variant"] for r in out}):
        rs = sorted([r for r in out if r["variant"] == variant],
                    key=lambda d: d["n_pe"])
        if len(rs) < 2:
            continue
        a, b = rs[-2], rs[-1]
        dn = b["n_pe"] - a["n_pe"]
        per_lut = (b["slice_lut"] - a["slice_lut"]) / dn
        per_ff = (b["ff"] - a["ff"]) / dn
        per_mem = (b["lut_mem"] - a["lut_mem"]) / dn
        cap_lut = int(63400 / per_lut) if per_lut else 0
        cap_mem = int(19000 / per_mem) if per_mem else 0
        print(f"{variant:5s}: {per_lut:7.1f} Slice LUT/PE  {per_mem:6.1f} LUTmem/PE  "
              f"{per_ff:6.1f} FF/PE   ->  LUT caps at N_PE ~ {cap_lut}, "
              f"LUTmem at ~ {cap_mem}")


if __name__ == "__main__":
    main()
