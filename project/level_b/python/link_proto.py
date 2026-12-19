"""
link_proto.py - the PC side of our Level B protocol (shared by host_run.py
and make_link_tb.py, so the simulation and the board use the same bytes).

DATA  (Ethernet, UDP to port 5005): one packet = 8-byte header + data words
    byte 0   0xE9 (magic)
    byte 1   buffer: 0 ifmap, 1 weights, 2 bias
    byte 2-3 sequence number, big endian
    byte 4-6 word address of the first word, big endian
    byte 7   0
    data     little-endian words: 2 bytes (ifmap, weights) or 4 bytes (bias)

CONTROL (UART 115200 8N1): opcode + arguments, every command gets a reply
    P            -> b"E918"
    S            -> 21 status bytes (decode_status)
    Z            -> b"K"   clear the counters
    C idx val16  -> b"K"   config register
    R            -> b"K"   run (b"B" if busy)
    M buf addr24 n16 -> n words
    D dst src24 n16  -> b"K" after copying n words DDR2[src..] -> ifmap (0) / weights (1)
"""
import struct

MAGIC = 0xE9
BUF_IFMAP, BUF_W, BUF_BIAS, BUF_OUT = 0, 1, 2, 3
BUF_DDR = 3                           # Ethernet: buffer id 3 = DDR2 (16-bit words)
WORD_BYTES = {BUF_IFMAP: 2, BUF_W: 2, BUF_BIAS: 4, BUF_OUT: 2}
MAX_PAYLOAD = 1472                    # no IP fragments
CFG_NAMES = ["C", "M", "R", "U", "nph", "pad", "H", "E", "p", "Su", "L",
             "shift", "out_shift", "pool", "Eo", "est_k"]


def data_packets(buf, words, seq0=0, max_payload=MAX_PAYLOAD, base=0):
    """Split a list of ints into packets. Returns (list of payload bytes, next seq)."""
    wb = WORD_BYTES[buf]
    per = (max_payload - 8) // wb
    fmt = "<h" if wb == 2 else "<i"
    mask = (1 << (8 * wb)) - 1
    out, seq = [], seq0
    for start in range(0, len(words), per):
        chunk = words[start:start + per]
        body = b"".join(struct.pack("<H" if wb == 2 else "<I", int(w) & mask) for w in chunk)
        hdr = bytes([MAGIC, buf]) + struct.pack(">H", seq & 0xFFFF) + \
            struct.pack(">I", base + start)[1:] + b"\x00"
        out.append(hdr + body)
        seq += 1
    return out, seq


def data_checksum(packets):
    """What the board's 'sum of data bytes' counter should show."""
    return sum(sum(p[8:]) for p in packets) & 0xFFFFFFFF


def cmd_ping():            return b"P"
def cmd_status():          return b"S"
def cmd_clear():           return b"Z"
def cmd_run():             return b"R"
def cmd_cfg(idx, val):     return b"C" + bytes([idx]) + struct.pack(">H", val & 0xFFFF)
def cmd_read(buf, addr, n): return b"M" + bytes([buf]) + struct.pack(">I", addr)[1:] + struct.pack(">H", n)
def cmd_copy(dst, src, n): return b"D" + bytes([dst]) + struct.pack(">I", src)[1:] + struct.pack(">H", n)


STATUS_LEN = 25


def decode_status(b):
    flags, pk, crc, hdr, gap, drop, cs, cyc, dflags, dfill, ovf = struct.unpack(">BIHHHHIIBBH", b)
    return dict(busy=flags & 1, done=(flags >> 1) & 1, packets=pk, crc_errors=crc,
                bad_header=hdr, seq_gaps=gap, dropped=drop, checksum=cs, cycles=cyc,
                ddr_ready=dflags & 1, ddr_timeout=(dflags >> 1) & 1, copy_busy=(dflags >> 2) & 1,
                ddr_fifo=dfill * 8, ddr_overflows=ovf)


def decode_words(b, buf):
    wb = WORD_BYTES[buf]
    fmt = "<%dH" % (len(b) // 2) if wb == 2 else "<%dI" % (len(b) // 4)
    return list(struct.unpack(fmt, b))


def read_hex(path, width=16):
    with open(path) as f:
        return [int(l, 16) for l in f if l.strip()]
