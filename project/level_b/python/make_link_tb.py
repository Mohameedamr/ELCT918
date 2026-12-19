"""
make_link_tb.py - inputs for tb_accel_link.v (the whole Level B link in simulation)

Takes a layer prepared by Day 3's prep_layer_tb.py (tb_cfg/in/w/b/ref_out.hex),
turns it into the Ethernet frames host_run.py would send, and adds trouble:
an ARP frame, a packet with a flipped bit (CRC error) that is then sent again,
and a frame for another UDP port.

    python ..\\..\\elct918_day3\\python\\prep_layer_tb.py --synthetic stride4 --out ref
    python make_link_tb.py --ref ref --out .
"""
import argparse, os
from eth_frames import udp_frame, arp_request
import link_proto as lp

DDR_BASE = 0x1230          # DDR2 word address used by the test


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", required=True, help="folder with tb_*.hex from prep_layer_tb.py")
    ap.add_argument("--out", default=".")
    ap.add_argument("--ddr", action="store_true", help="send the weights to DDR2 (buffer 3) instead")
    a = ap.parse_args()
    r = lambda n: lp.read_hex(os.path.join(a.ref, n))
    cfg, xin, w, b, ref = r("tb_cfg.hex"), r("tb_in.hex"), r("tb_w.hex"), r("tb_b.hex"), r("tb_ref_out.hex")
    C, M, R, U, nph, pad, H, E = cfg[:8]
    n_in, n_w, n_out = C * H * H, M * C * R * R, M * E * E
    xin, w, b, ref = xin[:n_in], w[:n_w], b[:M], ref[:n_out]

    pk_in, s = lp.data_packets(lp.BUF_IFMAP, xin, 0)
    if a.ddr:
        pk_w, s = lp.data_packets(lp.BUF_DDR, w, s, base=DDR_BASE)
    else:
        pk_w, s = lp.data_packets(lp.BUF_W, w, s)
    pk_b, s = lp.data_packets(lp.BUF_BIAS, b, s)
    good = pk_in + pk_w + pk_b

    frames = [arp_request()]
    for i, p in enumerate(good):
        if i == 2:                                    # corrupt the 3rd packet once
            bad = bytearray(udp_frame(p)); bad[60] ^= 0x10
            frames.append(bytes(bad))
        frames.append(udp_frame(p))
        if i == 4:
            frames.append(udp_frame(p[:100], dst_port=1900))   # not for us

    with open(os.path.join(a.out, "link_frames.hex"), "w") as fh, \
         open(os.path.join(a.out, "link_flen.hex"), "w") as fl:
        for f in frames:
            fl.write(f"{len(f):04x}\n")
            fh.write("".join(f"{x:02x}\n" for x in f))
    with open(os.path.join(a.out, "link_cfg.hex"), "w") as f:
        f.write("".join(f"{v:04x}\n" for v in cfg))
    with open(os.path.join(a.out, "link_ref_out.hex"), "w") as f:
        f.write("".join(f"{v:04x}\n" for v in ref))
    with open(os.path.join(a.out, "link_ref_w.hex"), "w") as f:
        f.write("".join(f"{v & 0xFFFF:04x}\n" for v in w))
    with open(os.path.join(a.out, "link_expected.vh"), "w") as f:
        f.write(f"localparam N_FRAMES    = {len(frames)};\n")
        f.write(f"localparam TOTAL_BYTES = {sum(len(x) for x in frames)};\n")
        f.write(f"localparam EXP_PKTS    = {len(good)};\n")
        f.write(f"localparam EXP_CSUM    = 32'h{lp.data_checksum(good):08x};\n")
        f.write(f"localparam N_OUT       = {n_out};\n")
        f.write(f"localparam N_W         = {n_w};\n")
        f.write(f"localparam USE_DDR     = {1 if a.ddr else 0};\n")
        f.write(f"localparam FRAME_GAP   = {20000 if a.ddr else 0};   // idle clocks after a frame (DDR2 writes are slower than Ethernet)\n")
        f.write(f"localparam [23:0] DDR_BASE = 24'h{DDR_BASE:06x};\n")
    print(f"{len(good)} data packets ({n_in} ifmap + {n_w} weight words + {M} biases), "
          f"{len(frames)} frames incl. 1 ARP, 1 CRC error, 1 other port; {n_out} outputs expected")


if __name__ == "__main__":
    main()
