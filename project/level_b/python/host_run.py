"""
host_run.py - run one conv layer on the board through the Level B link and
check the result bit-exact against the Python reference.

    data    PC --UDP broadcast, port 5005--> FPGA buffers  (Ethernet, Lab 6 setup)
    control PC <--UART 115200 8N1--> cmd_unit               (USB cable, COM port)

PC setup: the same as Lab 6 (Ethernet adapter 192.168.10.1 / 255.255.255.0),
plus  pip install pyserial.  Program the board with accel_link_top first.

    python ..\\..\\elct918_day3\\python\\prep_layer_tb.py --synthetic stride4 --out ref
    python host_run.py --ref ref --com COM5

The on-chip buffers hold 4096 words each, so use the synthetic layers (stride4,
stride1, k5p24). Real AlexNet layers need the DDR2 step.
"""
import argparse, os, socket, sys, time
import link_proto as lp

DEPTH = 4096
F_CLK = 50e6


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ref", required=True, help="folder with tb_*.hex (prep_layer_tb.py)")
    ap.add_argument("--com", required=True, help="COM port of the board, e.g. COM5")
    ap.add_argument("--baud", type=int, default=921600)
    ap.add_argument("--host-ip", default="192.168.10.1")
    ap.add_argument("--dest", default="192.168.10.255")
    ap.add_argument("--port", type=int, default=5005)
    ap.add_argument("--gap-us", type=float, default=200, help="pause between packets")
    ap.add_argument("--tries", type=int, default=3)
    a = ap.parse_args()

    import serial                                    # pip install pyserial
    r = lambda n: lp.read_hex(os.path.join(a.ref, n))
    cfg, xin, w, b, ref = r("tb_cfg.hex"), r("tb_in.hex"), r("tb_w.hex"), r("tb_b.hex"), r("tb_ref_out.hex")
    C, M, R, U, nph, pad, H, E = cfg[:8]
    n_in, n_w, n_out = C * H * H, M * C * R * R, M * E * E
    if max(n_in, n_w, n_out) > DEPTH or M > 512:
        sys.exit(f"layer too big for the on-chip buffers ({n_in} / {n_w} / {n_out} words, max {DEPTH})")
    xin, w, b, ref = xin[:n_in], w[:n_w], b[:M], ref[:n_out]

    ser = serial.Serial(a.com, a.baud, timeout=2)
    ser.reset_input_buffer()

    def cmd(c, nreply):
        ser.write(c)
        rep = ser.read(nreply)
        if len(rep) != nreply:
            sys.exit(f"no reply to {c[:1]!r} (got {rep!r}). Right COM port? Board programmed?")
        return rep

    def status():
        return lp.decode_status(cmd(lp.cmd_status(), lp.STATUS_LEN))

    print("ping:", cmd(lp.cmd_ping(), 4))

    # ---- data over Ethernet, checked with the board's counters
    pk_in, s = lp.data_packets(lp.BUF_IFMAP, xin, 0)
    pk_w, s = lp.data_packets(lp.BUF_W, w, s)
    pk_b, s = lp.data_packets(lp.BUF_BIAS, b, s)
    packets = pk_in + pk_w + pk_b
    exp_sum = lp.data_checksum(packets)

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.bind((a.host_ip, 0))
    for t in range(1, a.tries + 1):
        cmd(lp.cmd_clear(), 1)
        t0 = time.perf_counter()
        for p in packets:
            sock.sendto(p, (a.dest, a.port))
            end = time.perf_counter() + a.gap_us * 1e-6
            while time.perf_counter() < end:
                pass
        dt = time.perf_counter() - t0
        time.sleep(0.05)
        st = status()
        nbytes = sum(len(p) for p in packets)
        print(f"try {t}: sent {len(packets)} packets ({nbytes} B) in {dt*1e3:.1f} ms; board got "
              f"{st['packets']} packets, CRC errors {st['crc_errors']}, dropped {st['dropped']}, "
              f"checksum {st['checksum']:08X} (expected {exp_sum:08X})")
        if st["packets"] == len(packets) and st["checksum"] == exp_sum and st["dropped"] == 0:
            break
    else:
        sys.exit("data did not arrive complete; try a larger --gap-us")

    # ---- configuration and run over UART
    for i in range(13):
        assert cmd(lp.cmd_cfg(i, cfg[i]), 1) == b"K"
    assert cmd(lp.cmd_cfg(15, 0), 1) == b"K"          # overwrite the output buffer (no channel-chunk sum)
    assert cmd(lp.cmd_run(), 1) == b"K"
    while True:
        st = status()
        if st["done"]:
            break
        time.sleep(0.01)
    print(f"layer done: {st['cycles']} cycles = {st['cycles'] / F_CLK * 1e3:.3f} ms at 50 MHz")

    # ---- read the output and compare
    t0 = time.perf_counter()
    raw = cmd(lp.cmd_read(lp.BUF_OUT, 0, n_out), 2 * n_out)
    out = lp.decode_words(raw, lp.BUF_OUT)
    bad = [i for i in range(n_out) if out[i] != ref[i]]
    print(f"read {n_out} outputs in {time.perf_counter() - t0:.2f} s over UART")
    for i in bad[:10]:
        print(f"  MISMATCH [{i}] got {out[i]:04x} expected {ref[i]:04x}")
    print("BOARD PASS (bit-exact)" if not bad else f"BOARD FAIL: {len(bad)} mismatches of {n_out}")


if __name__ == "__main__":
    main()
