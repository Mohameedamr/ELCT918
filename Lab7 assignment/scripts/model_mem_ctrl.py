#!/usr/bin/env python3
"""
model_mem_ctrl.py -- cycle-accurate Python model of mem_ctrl + bram_if + bram
ELCT918 Lab Assignment 7

Every register in the three RTL modules is modelled, and all next-state values
are computed from the current state before any of them is committed, so this
reproduces the non-blocking semantics of the Verilog exactly.

Why bother: it predicts the cycle count and the mismatch count before ModelSim
is ever opened, which means the numbers printed by the testbench and the
numbers on the board's seven-segment display can be checked against something
instead of simply believed. It also catches handshake deadlocks, which are the
classic way a req/ack controller fails.

    python model_mem_ctrl.py
"""

S_IDLE, S_WR_REQ, S_WR_ACK, S_WR_FIN, S_RD_REQ, S_RD_ACK, S_RD_FIN, S_DONE = range(8)
NAMES = "IDLE WR_REQ WR_ACK WR_FIN RD_REQ RD_ACK RD_FIN DONE".split()

LFSR_SEED = 0xACE12345


def lfsr_next(s):
    fb = ((s >> 31) ^ (s >> 21) ^ (s >> 1) ^ s) & 1
    return ((s << 1) | fb) & 0xFFFFFFFF


def pattern_val(addr, sel, lfsr, data_w):
    mask = (1 << data_w) - 1
    if sel == 0:
        return 0
    if sel == 1:
        return mask
    if sel == 2:
        return mask if (addr & 1) else 0
    if sel == 3:
        half = data_w // 2
        return (int("10" * half, 2) if (addr & 1) else int("01" * half, 2)) & mask
    if sel == 4:
        return lfsr & mask
    return addr & mask


class Sim:
    def __init__(self, data_w=32, depth=1024, init=None):
        self.DW, self.DEPTH = data_w, depth
        self.AW = max(1, (depth - 1).bit_length())
        self.mask = (1 << data_w) - 1
        self.mem = dict(init) if init else {}

        # bram / bram_if registers
        self.data_out = 0
        self.ack = 0
        # mem_ctrl registers
        self.st = S_IDLE
        self.a = 0
        self.lfsr = LFSR_SEED
        self.check = 0
        self.req = self.we = 0
        self.addr = self.wdata = 0
        self.busy = self.done = self.passf = 0
        self.err = self.wrc = self.rdc = 0

        self.cycles = 0
        self.max_state_run = {}

    def step(self, start, pattern, op_write, op_read, loop, a_start, a_end):
        # ---- combinational, from current register values ----
        w_en = self.req and self.we and not self.ack
        rdata = self.data_out
        ack = self.ack

        # ---- next values ----
        n_data_out = self.mem.get(self.addr, 0)   # read-first: old contents
        n_ack = self.req
        n_mem_write = (self.addr, self.wdata) if w_en else None

        st, a, lfsr, check = self.st, self.a, self.lfsr, self.check
        req, we, addr, wdata = self.req, self.we, self.addr, self.wdata
        busy, done, passf = self.busy, self.done, self.passf
        err, wrc, rdc = self.err, self.wrc, self.rdc
        last = (a == a_end)

        if st == S_IDLE:
            req, busy = 0, 0
            if start:
                a, lfsr = a_start, LFSR_SEED
                err = wrc = rdc = 0
                done = passf = 0
                busy = 1
                check = 1 if (op_write and op_read) else 0
                st = S_WR_REQ if op_write else S_RD_REQ

        elif st == S_WR_REQ:
            wrc += 1
            addr, wdata, we, req = a, pattern_val(a, pattern, lfsr, self.DW), 1, 1
            if ack:
                req, st = 0, S_WR_ACK

        elif st == S_WR_ACK:
            wrc += 1
            req = 0
            if not ack:
                st = S_WR_FIN

        elif st == S_WR_FIN:
            wrc += 1
            lfsr = lfsr_next(lfsr)
            if last:
                a, lfsr = a_start, LFSR_SEED
                st = S_RD_REQ if op_read else (S_WR_REQ if loop else S_DONE)
            else:
                a, st = a + 1, S_WR_REQ

        elif st == S_RD_REQ:
            rdc += 1
            addr, we, req = a, 0, 1
            if ack:
                if check and rdata != pattern_val(a, pattern, lfsr, self.DW):
                    err += 1
                req, st = 0, S_RD_ACK

        elif st == S_RD_ACK:
            rdc += 1
            req = 0
            if not ack:
                st = S_RD_FIN

        elif st == S_RD_FIN:
            rdc += 1
            lfsr = lfsr_next(lfsr)
            if last:
                a, lfsr = a_start, LFSR_SEED
                if loop:
                    st = S_WR_REQ if op_write else S_RD_REQ
                else:
                    st = S_DONE
            else:
                a, st = a + 1, S_RD_REQ

        elif st == S_DONE:
            busy, done, req = 0, 1, 0
            passf = 1 if err == 0 else 0
            if start:
                a, lfsr = a_start, LFSR_SEED
                err = wrc = rdc = 0
                done = passf = 0
                busy = 1
                check = 1 if (op_write and op_read) else 0
                st = S_WR_REQ if op_write else S_RD_REQ

        # ---- commit ----
        self.data_out, self.ack = n_data_out, n_ack
        if n_mem_write:
            self.mem[n_mem_write[0]] = n_mem_write[1]
        (self.st, self.a, self.lfsr, self.check) = st, a, lfsr, check
        (self.req, self.we, self.addr, self.wdata) = req, we, addr, wdata
        (self.busy, self.done, self.passf) = busy, done, passf
        (self.err, self.wrc, self.rdc) = err, wrc, rdc
        self.cycles += 1


def run(pattern, data_w=32, depth=1024, limit=4_000_000):
    s = Sim(data_w, depth)
    args = dict(pattern=pattern, op_write=1, op_read=1, loop=0,
                a_start=0, a_end=depth - 1)
    s.step(start=1, **args)                     # one-cycle start pulse
    while not s.done and s.cycles < limit:
        s.step(start=0, **args)
    return s


def main():
    DW, DEPTH = 32, 1024
    print("=" * 74)
    print(f" mem_ctrl + bram_if + bram   DATA_W={DW}  DEPTH={DEPTH}")
    print("=" * 74)
    names = ["zeros", "ones", "alternating", "55/AA", "LFSR", "address"]
    ok = True
    for p, nm in enumerate(names):
        s = run(p, DW, DEPTH)
        if not s.done:
            print(f" pattern {p} ({nm}): DEADLOCK after {s.cycles} cycles "
                  f"in state {NAMES[s.st]}")
            ok = False
            continue
        per_word = s.rdc / DEPTH
        bw = DEPTH * (DW // 8) * 100e6 / s.rdc / 1e6
        verdict = "PASS" if s.passf else f"FAIL ({s.err} mismatches)"
        print(f" pattern {p} ({nm:11s}): {verdict:8s} "
              f"wr={s.wrc:6d} rd={s.rdc:6d} "
              f"{per_word:.1f} cyc/word  read BW {bw:6.1f} MB/s")
        ok &= bool(s.passf)

    print("-" * 74)
    s = run(5, DW, DEPTH)
    print(f" total cycles for one full sweep (write+read): {s.wrc + s.rdc}")
    print(f" cycles per access: {s.rdc / DEPTH:.1f}  "
          f"-> peak with this handshake = {DW / (s.rdc / DEPTH) * 100 / 8:.1f} MB/s at 100 MHz")
    print("=" * 74)
    print(" ALL PATTERNS PASS" if ok else " SOMETHING FAILED")

    # scale to the board configuration
    s = run(5, 32, 16384)
    print(f"\n board run (DATA_W=32, DEPTH=16384): wr={s.wrc} rd={s.rdc} "
          f"-> seven-segment should read {s.wrc:08X} / {s.rdc:08X} hex")


if __name__ == "__main__":
    main()


def restart_test():
    """One start pulse per run, twice in a row -- catches the S_DONE quirk
    where the board would have needed two button presses."""
    s = Sim(32, 256)
    args = dict(pattern=5, op_write=1, op_read=1, loop=0, a_start=0, a_end=255)
    results = []
    for _ in range(2):
        s.step(start=1, **args)
        n0 = s.cycles
        while not s.done and s.cycles - n0 < 100000:
            s.step(start=0, **args)
        results.append((s.done, s.passf, s.wrc, s.rdc))
    return results
