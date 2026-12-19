"""
ELCT918 Project - Day 2 / Task 2: how each AlexNet conv layer maps onto the
PE array, how long it takes, and what memory traffic it needs.

Everything here is arithmetic on the Lab 5 PE's measured cycle formula
    cycles(job) = S + E * (S*p + p + 2)
and the Lab 7 measured limits. No hardware is simulated.

Mapping ("flexible row-stationary"):
  * A JOB is what one PE does between start and done: one filter row (S taps)
    of p filters, convolved along one ifmap row, giving E psums per filter.
  * A ROW UNIT is (channel c, filter row r [, stride phase phi]). Every PE in
    one ARRAY ROW gets the same row unit, so its filter rows are multicast
    horizontally -- the row-stationary filter reuse.
  * Every PE in one ARRAY COLUMN works on the same output row e. Their psums
    belong to the same outputs, so a column adder tree sums the 8 psums and
    ONE 20-bit accumulator per column adds the result. This replaces the
    paper's PE-to-PE psum chain (our Lab 5 PE has no psum input port).
  * Because accumulation is modular, the (c, r) pairs stacked in a column do
    not have to come from the same channel: we fill all 8 rows with any 8 row
    units. That is what keeps the rows busy when R = 3 or 5 does not divide 8.
  * Stride 4 (conv1) is removed by POLYPHASE decomposition: filter taps
    s = 4t + phi and ifmap columns x = 4j + phi form 4 stride-1 sub-problems
    of ceil(11/4) = 3 taps each. The PE never sees a stride. The missing 12th
    tap is a zero weight, which is exact.

Run:  python3 mapping_plan.py
"""
import math

ROWS, COLS = 8, 8            # 64-PE array: the largest that met 100 MHz (Lab 7)
F_CLK = 100e6
FILT_SPAD, PSUM_SPAD = 224, 24
FILT_BUS_WORDS = 4           # 64-bit filter GIN = 4 x 16-bit words per cycle
ACC_BITS = 20                # Day 1 result

# name, C, M, R(=S), stride, pad, H_in, E(out)
LAYERS = [
    ("conv1",   3,  64, 11, 4, 2, 224, 55),
    ("conv2",  64, 192,  5, 1, 2,  27, 27),
    ("conv3", 192, 384,  3, 1, 1,  13, 13),
    ("conv4", 384, 256,  3, 1, 1,  13, 13),
    ("conv5", 256, 256,  3, 1, 1,  13, 13),
]


def pe_cycles(S, E, p):
    return S + E * (S * p + p + 2)


def legal_p(S):
    """Every p the scratchpads allow: p psums, p*S filter taps."""
    return [p for p in range(1, PSUM_SPAD + 1) if p * S <= FILT_SPAD]


def plan(name, C, M, R, U, pad, H, E, polyphase):
    S = R
    W_in = H + 2 * pad
    if U > 1 and polyphase:
        S_u = math.ceil(S / U)                  # taps per phase
        units = C * R * U
        E_job = E                               # windows the PE computes
    elif U > 1:
        S_u = S
        units = C * R
        E_job = W_in - S + 1                    # stride-1 sweep, keep 1 in U
    else:
        S_u, units, E_job = S, C * R, E
    best = None
    for p in legal_p(S_u):                      # pick p by total cycles
        r = _cost(S_u, units, E_job, E, M, p)
        if best is None or r[-1] < best[-1]:
            best = (p,) + r
    p, n_m, n_u, n_e, job, filt_load, total = best
    macs = M * C * R * S * E * E
    util = macs / (ROWS * COLS * total)
    # conv1 (big output) runs e-groups outermost: accumulator holds 8 rows only
    acc_rows = COLS if E > 27 else E
    acc_words = p * acc_rows * E
    ifmap_words_per_cycle = ROWS * COLS * (E_job + S_u - 1) / job
    return dict(name=name, S_u=S_u, units=units, E_job=E_job, p=p, n_m=n_m,
                n_u=n_u, n_e=n_e, job=job, filt_load=filt_load, total=total,
                macs=macs, util=util, acc_kbit=acc_words * ACC_BITS / 1024,
                ifmap_bw=ifmap_words_per_cycle,
                row_fill=units / (n_u * ROWS), col_fill=E / (n_e * COLS))


def _cost(S_u, units, E_job, E, M, p):
    n_m = math.ceil(M / p)
    n_u = math.ceil(units / ROWS)
    n_e = math.ceil(E / COLS)
    job = pe_cycles(S_u, E_job, p)
    filt_load = ROWS * p * S_u // FILT_BUS_WORDS
    total = n_m * n_u * (filt_load + n_e * job)
    return n_m, n_u, n_e, job, filt_load, total


def ideal_packing():
    """The other estimate: jobs = ceil(M/p)*C*R*E packed perfectly onto 64 PEs,
    no filter-load time, and conv1 run with stride 4 INSIDE the PE (which the
    Lab 5 PE cannot do). Useful as a lower bound, not as the plan."""
    tot = 0
    for name, C, M, R, U, pad, H, E in LAYERS:
        best = None
        for p in legal_p(R):
            jobs = math.ceil(M / p) * C * R * E
            cyc = math.ceil(jobs / (ROWS * COLS)) * pe_cycles(R, E, p)
            if best is None or cyc < best[1]:
                best = (p, cyc)
        tot += best[1]
        print(f"  {name}: p={best[0]:2d} cycles={best[1]:>10,d}")
    return tot


def main():
    print("=" * 100)
    print("conv1 stride-4: direct sweep vs polyphase")
    for poly in (False, True):
        r = plan(*LAYERS[0][:4], LAYERS[0][4], *LAYERS[0][5:], polyphase=poly)
        tag = "polyphase" if poly else "direct   "
        print(f"  {tag}: S={r['S_u']:2d} units={r['units']:3d} PE windows/job={r['E_job']:3d} "
              f"p={r['p']:2d}  cycles={r['total']:>10,d}  u={r['util']*100:5.1f}%")

    print("=" * 100)
    hdr = (f"{'layer':6}{'S':>3}{'p':>4}{'units':>6}{'m-grp':>6}{'u-grp':>6}{'e-grp':>6}"
           f"{'job cyc':>9}{'flt ld':>7}{'cycles':>12}{'MACs':>13}{'row%':>6}{'col%':>6}"
           f"{'u%':>6}{'ms':>7}{'acc kb':>8}{'ifm w/c':>8}")
    print(hdr)
    print("-" * len(hdr))
    tot_c = tot_m = 0
    rows = []
    for L in LAYERS:
        name, C, M, R, U, pad, H, E = L
        r = plan(name, C, M, R, U, pad, H, E, polyphase=True)
        rows.append(r)
        tot_c += r["total"]
        tot_m += r["macs"]
        print(f"{name:6}{r['S_u']:3d}{r['p']:4d}{r['units']:6d}{r['n_m']:6d}{r['n_u']:6d}"
              f"{r['n_e']:6d}{r['job']:9,d}{r['filt_load']:7d}{r['total']:12,d}"
              f"{r['macs']:13,d}{r['row_fill']*100:6.0f}{r['col_fill']*100:6.0f}"
              f"{r['util']*100:6.1f}{r['total']/F_CLK*1e3:7.1f}{r['acc_kbit']:8.0f}"
              f"{r['ifmap_bw']:8.2f}")
    u_all = tot_m / (ROWS * COLS * tot_c)
    print("-" * len(hdr))
    print(f"total  cycles={tot_c:,d}  MACs={tot_m:,d}  u={u_all*100:.1f}%  "
          f"compute time={tot_c/F_CLK*1e3:.1f} ms per image")
    print(f"brief formula T = M/(P f u) = {tot_m:,d}/(64 * 100e6 * {u_all:.3f}) "
          f"= {tot_m/(64*F_CLK*u_all)*1e3:.1f} ms")

    print("=" * 100)
    print("Ideal-packing lower bound (perfect PE packing):")
    t = ideal_packing()
    print(f"  total {t:,d} cycles = {t/F_CLK*1e3:.1f} ms; "
          f"u = {tot_m/(ROWS*COLS*t)*100:.1f}%")
    print(f"  gap to this plan: {tot_c/t:.2f}x = column fill (13 rows on 8 columns), "
          f"filter loads, and conv1 polyphase (S=3) vs an S=11 stride-4 PE")

    # ------------------------------------------------------------------ memory
    print("=" * 100)
    print("DDR2 traffic per image: weights read once, ifmap read once")
    print("(conv1 streams 39 input rows per e-group; conv2-5 hold the whole ifmap")
    print("in BRAM), pooled ofmap written once")
    POOL = {"conv1": 27, "conv2": 13, "conv5": 6}
    rates = {"Lab 7 single-word path": (5.68e6, 11.11e6),
             "8-word bursts (all 8 used)": (5.68e6 * 8, 11.11e6 * 8)}
    tot_rd = tot_wr = 0
    for L, r in zip(LAYERS, rows):
        name, C, M, R, U, pad, H, E = L
        w_bytes = M * C * R * R * 2
        in_bytes = C * H * H * 2
        Eo = POOL.get(name, E)
        out_bytes = M * Eo * Eo * 2
        tot_rd += w_bytes + in_bytes
        tot_wr += out_bytes
        print(f"  {name}: weights {w_bytes/1e3:7.1f} kB  ifmap {in_bytes/1e3:6.1f} kB "
              f"= {in_bytes*8/1024:5.0f} kbit   ofmap(after pool) {out_bytes/1e3:6.1f} kB")
    print(f"  total read {tot_rd/1e6:.2f} MB, write {tot_wr/1e6:.2f} MB")
    for k, (rd_bw, wr_bw) in rates.items():
        t = tot_rd / rd_bw + tot_wr / wr_bw
        print(f"  {k:28}: {t*1e3:8.0f} ms per image")


if __name__ == "__main__":
    main()
