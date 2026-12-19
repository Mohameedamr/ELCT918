"""Run board_run.py's whole flow against a software model of the board (no hardware)."""
import sys, numpy as np
sys.path.insert(0, sys.argv[1])
import fastconv
import board, board_run

class FakeBoard:
    def __init__(self, *a, **k):
        self.cfg = [0] * 16; self.acc = None; self.resends = 0
    def ping(self): return b"E918"
    def load(self, ifmap, w, b):
        self.x, self.b = ifmap, b
        if w is not None: self.w = w
        else: self.w = None                     # must come from a DDR2 copy now
    # DDR2 model: 16-bit words, as the real board stores them
    ddr = {}
    def wait_ddr_ready(self): return {"ddr_ready": 1}
    def load_ddr(self, words, base, **k):
        for i, v in enumerate(words): self.ddr[base + i] = int(v) & 0xFFFF
    def copy(self, dst, src, n):
        assert dst == 1
        u = np.array([self.ddr[src + i] for i in range(n)], np.int64)
        self.w = np.where(u >= 1 << 15, u - (1 << 16), u).tolist()
    def read_buf(self, buf, n): return [int(v) & 0xFFFF for v in self.w[:n]]
    def set_cfg(self, words): self.cfg = list(words)
    def run(self):
        C, M, R, U, nph, pad, H, E = self.cfg[:8]
        x = np.array(self.x).reshape(C, H, H); w = np.array(self.w).reshape(M, C, R, R)
        part, _ = fastconv.conv2d_hw(x, w, self.cfg[11], U, pad, 20, np.array(self.b))
        if self.cfg[15] & 1:
            a = (self.acc + part) & 0xFFFFF
            self.acc = np.where(a >= 1 << 19, a - (1 << 20), a)
        else:
            self.acc = part
        return 1000
    def read_out(self, n):
        y = np.maximum(self.acc, 0) >> self.cfg[12]
        return np.minimum(y, 32767).ravel()[:n].tolist()

board_run.Board = FakeBoard
sys.argv = ["board_run.py", "--com", "X", "--build", sys.argv[2], "--images", "1"] + sys.argv[3:]
board_run.main()
