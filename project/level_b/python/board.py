"""
board.py - talk to accel_link_top: data over Ethernet (UDP), commands over UART.
Used by host_run.py-style scripts and board_run.py.
"""
import socket, struct, sys, time
import link_proto as lp


class Board:
    def __init__(self, com, baud=921600, host_ip="192.168.10.1", dest="192.168.10.255",
                 port=5005, gap_us=100):
        import serial                                   # pip install pyserial
        self.ser = serial.Serial(com, baud, timeout=2)
        self.ser.reset_input_buffer()
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 << 20)
        try:
            self.sock.bind((host_ip, 0))
        except OSError:
            sys.exit(f"cannot bind to {host_ip}: is the Ethernet adapter set to this IP and the cable in?")
        self.dest, self.port, self.gap = (dest, port), port, gap_us * 1e-6
        self.cfg = [None] * 16
        self.seq = 0
        self.resends = 0

    # ---------------- UART ----------------
    def cmd(self, c, nreply):
        self.ser.write(c)
        rep = self.ser.read(nreply)
        if len(rep) != nreply:
            raise IOError(f"no reply to {c[:1]!r} (got {rep!r}): COM port, baud rate, board programmed?")
        return rep

    def ping(self):
        return self.cmd(lp.cmd_ping(), 4)

    def status(self):
        return lp.decode_status(self.cmd(lp.cmd_status(), lp.STATUS_LEN))

    def set_cfg(self, words):
        """Send only the registers that changed."""
        for i, v in enumerate(words):
            if self.cfg[i] != v:
                if self.cmd(lp.cmd_cfg(i, v), 1) != b"K":
                    raise IOError("config not accepted")
                self.cfg[i] = v

    # ---------------- Ethernet ----------------
    def load(self, ifmap, w, b, tries=4):
        """Send the buffers (w=None: weights come from DDR2 instead); check the
        board's counters; resend if needed."""
        pk_i, s = lp.data_packets(lp.BUF_IFMAP, ifmap, 0)
        pk_w, s = lp.data_packets(lp.BUF_W, w, s) if w is not None else ([], s)
        pk_b, s = lp.data_packets(lp.BUF_BIAS, b, s)
        packets = pk_i + pk_w + pk_b
        exp = lp.data_checksum(packets)
        for t in range(tries):
            self.cmd(lp.cmd_clear(), 1)
            for p in packets:
                self.sock.sendto(p, self.dest)
                end = time.perf_counter() + self.gap
                while time.perf_counter() < end:
                    pass
            for _ in range(20):                      # the loader needs < 1 ms
                st = self.status()
                if st["packets"] >= len(packets) or st["dropped"] or st["crc_errors"]:
                    break
            if st["packets"] == len(packets) and st["checksum"] == exp and st["dropped"] == 0:
                return
            self.resends += 1
        raise IOError(f"data did not arrive after {tries} tries: {st}")

    # ---------------- DDR2 ----------------
    def wait_ddr_ready(self, secs=2.0):
        end = time.time() + secs
        while time.time() < end:
            st = self.status()
            if st["ddr_ready"]:
                return st
        raise IOError(f"DDR2 never calibrated (LED10 off): {st}")

    def load_ddr(self, words, base, gap_us=400, batch=48, tries=4, progress=None):
        """Write words to DDR2[base..] over Ethernet (buffer id 3), in batches.
        The FPGA queues each word in a 1024-entry FIFO and writes DDR2 one word
        at a time (~0.4 us/word), so packets are paced (gap_us) and every batch is
        checked: packet count, checksum, FIFO overflows = 0. On a failure the
        batch is resent more slowly. DDR2 rewrites are harmless."""
        pk, _ = lp.data_packets(lp.BUF_DDR, list(words), 0, base=base)
        gap = gap_us * 1e-6
        for i in range(0, len(pk), batch):
            part = pk[i:i + batch]
            exp = lp.data_checksum(part)
            for t in range(tries):
                self.cmd(lp.cmd_clear(), 1)
                for p in part:
                    self.sock.sendto(p, self.dest)
                    end = time.perf_counter() + gap
                    while time.perf_counter() < end:
                        pass
                for _ in range(200):
                    st = self.status()
                    if st["packets"] >= len(part) and st["ddr_fifo"] == 0:
                        break
                    time.sleep(0.001)
                if (st["packets"] == len(part) and st["checksum"] == exp and st["dropped"] == 0
                        and st["ddr_overflows"] == 0 and st["ddr_fifo"] == 0 and not st["ddr_timeout"]):
                    break
                if st["ddr_timeout"]:
                    raise IOError(f"DDR2 access timed out (LED9): {st}")
                self.resends += 1
                gap *= 1.5
            else:
                raise IOError(f"DDR2 batch {i // batch} did not arrive after {tries} tries: {st}")
            if progress:
                progress(min(i + batch, len(pk)), len(pk))

    def copy(self, dst, src, n):
        """'D': copy n words DDR2[src..] into the ifmap (dst 0) or weight (dst 1) buffer."""
        if self.cmd(lp.cmd_copy(dst, src, n), 1) != b"K":
            raise IOError("DDR2 copy not accepted")

    def read_buf(self, buf, n):
        out, a = [], 0
        while a < n:
            k = min(n - a, 4096)
            out += lp.decode_words(self.cmd(lp.cmd_read(buf, a, k), 2 * k), buf)
            a += k
        return out

    def run(self):
        if self.cmd(lp.cmd_run(), 1) != b"K":
            raise IOError("engine busy")
        while True:
            st = self.status()
            if st["done"]:
                return st["cycles"]

    def read_out(self, n):
        """n post-processed outputs (ReLU, >> out_shift, saturate) from buffer 3."""
        out, a = [], 0
        while a < n:
            k = min(n - a, 4096)
            out += lp.decode_words(self.cmd(lp.cmd_read(lp.BUF_OUT, a, k), 2 * k), lp.BUF_OUT)
            a += k
        return out
