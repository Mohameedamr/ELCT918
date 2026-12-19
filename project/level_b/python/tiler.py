"""
tiler.py - split one AlexNet conv layer into calls that fit the on-chip buffers.

A call is one run of the 64-PE engine on
    a channel chunk  (Cc input channels),
    a filter chunk   (Mc = p filters),
    a square output tile (Ec x Ec outputs, at output row/col oy, ox).
The host pads the input itself and sends the exact input window the tile needs
(Hc = (Ec-1)*U + R rows and columns), so the engine runs with pad = 0.

Channel chunks of one (filter chunk, tile) are summed in the FPGA output buffer:
the first call overwrites (with the bias), the later calls add (zero bias,
cfg[15] = 1 "continue"). The accumulator wraps mod 2^20, so the order of the
additions does not change the result: the chunked layer is bit-exact.
The host reads the tile back once, after its last channel chunk, already
post-processed (ReLU, >> out_shift, saturate) by the FPGA's read path.
"""
import math
import numpy as np

DEPTH = 4096          # words per on-chip buffer (ifmap, weights, output)
ACC_DEPTH = 1024      # engine accumulator words per column (p * E)
IBUF_DEPTH = 64       # engine per-PE ifmap buffer (E + Su - 1)


def plan(C, M, R, U, pad, H, p, shift=0, out_shift=0, depth=DEPTH):
    """Pick (Cc, Mc, Ec) and return a dict with the tiling."""
    Hp = H + 2 * pad
    E = (Hp - R) // U + 1
    nph = U if U > 1 else 1
    Su = math.ceil(R / nph)
    Mc = min(p, M)
    best = None
    for Ec in range(min(E, 64), 0, -1):
        Hc = (Ec - 1) * U + R
        if Mc * Ec * Ec > depth or p * Ec > ACC_DEPTH or Ec + Su - 1 > IBUF_DEPTH:
            continue
        cc_max = min(C, depth // (Hc * Hc), depth // (Mc * R * R))
        if cc_max < 1:
            continue
        n_c = math.ceil(C / cc_max)
        Cc = math.ceil(C / n_c)                     # even chunks
        n_t = math.ceil(E / Ec) ** 2
        calls = n_t * n_c * math.ceil(M / Mc)
        # cost ~ calls (overhead) + recomputed tile overlap
        cost = calls * (1 + 0.0) + n_t * Ec * Ec / (E * E)
        if best is None or cost < best[0]:
            best = (cost, Ec, Hc, Cc, n_c)
    _, Ec, Hc, Cc, n_c = best
    starts = list(range(0, E - Ec + 1, Ec))
    if starts[-1] != E - Ec:
        starts.append(E - Ec)                       # last tile overlaps, same size
    return dict(C=C, M=M, R=R, U=U, pad=pad, H=H, E=E, p=p, nph=nph, Su=Su,
                shift=shift, out_shift=out_shift,
                Ec=Ec, Hc=Hc, Cc=Cc, Mc=Mc, starts=starts,
                chunks=[(c0, min(C, c0 + Cc)) for c0 in range(0, C, Cc)],
                mgroups=[(m0, min(M, m0 + Mc)) for m0 in range(0, M, Mc)])


def calls(pl, x, w, b):
    """Yield one dict per engine call, in execution order.

    Each yields: cfg (16 words), ifmap/weight/bias word lists, 'cont' flag,
    and 'read' = (m0, m1, oy, ox) when the tile is finished and must be read.
    """
    pad, R, U, Ec, Hc = pl["pad"], pl["R"], pl["U"], pl["Ec"], pl["Hc"]
    xp = np.pad(np.asarray(x, np.int64), ((0, 0), (pad, pad), (pad, pad)))
    for (m0, m1) in pl["mgroups"]:
        for oy in pl["starts"]:
            for ox in pl["starts"]:
                win = xp[:, oy * U: oy * U + Hc, ox * U: ox * U + Hc]
                for i, (c0, c1) in enumerate(pl["chunks"]):
                    first, last = i == 0, i == len(pl["chunks"]) - 1
                    Cc = c1 - c0
                    cfg = [Cc, m1 - m0, R, U, pl["nph"], 0, Hc, Ec, pl["p"], pl["Su"],
                           Ec + pl["Su"] - 1, pl["shift"], pl["out_shift"], 0, 0, 0 if first else 1]
                    yield dict(cfg=cfg,
                               ifmap=win[c0:c1].ravel().tolist(),
                               w=np.asarray(w)[m0:m1, c0:c1].ravel().tolist(),
                               b=(np.asarray(b)[m0:m1] if first else np.zeros(m1 - m0, np.int64)).tolist(),
                               cont=not first, key=(m0, c0),
                               read=(m0, m1, oy, ox) if last else None)


def summary(pl):
    n = len(pl["mgroups"]) * len(pl["starts"]) ** 2 * len(pl["chunks"])
    return (f"C={pl['C']} M={pl['M']} E={pl['E']}: tiles {len(pl['starts'])}x{len(pl['starts'])} "
            f"of {pl['Ec']}x{pl['Ec']} (input window {pl['Hc']}), channel chunks "
            f"{len(pl['chunks'])} x {pl['Cc']}, filter chunks {len(pl['mgroups'])} x {pl['Mc']} "
            f"-> {n} calls")


def weight_blocks(pl, w):
    """DDR2 mode: every distinct weight block (filter chunk x channel chunk) once,
    in call order. Returns (flat word list, {(m0, c0): (offset, length)})."""
    flat, where = [], {}
    w = np.asarray(w)
    for (m0, m1) in pl["mgroups"]:
        for (c0, c1) in pl["chunks"]:
            blk = w[m0:m1, c0:c1].ravel().tolist()
            where[(m0, c0)] = (len(flat), len(blk))
            flat += blk
    return flat, where
