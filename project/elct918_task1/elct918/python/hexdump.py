"""Hex export helpers: the format the Verilog testbench reads with $readmemh."""

import numpy as np


def to_hex16(arr):
    """int16-valued array -> list of 4-digit two's-complement hex strings."""
    a = np.asarray(arr, dtype=np.int64).ravel()
    return [f"{int(v) & 0xFFFF:04x}" for v in a]


def to_hex32(arr):
    a = np.asarray(arr, dtype=np.int64).ravel()
    return [f"{int(v) & 0xFFFFFFFF:08x}" for v in a]


def write_mem(path, arr, width=16, header=None):
    """Write a $readmemh-compatible file. One value per line, no addresses."""
    lines = to_hex16(arr) if width == 16 else to_hex32(arr)
    with open(path, "w") as f:
        if header:
            for h in header.splitlines():
                f.write(f"// {h}\n")
        f.write("\n".join(lines))
        f.write("\n")
    return len(lines)


def write_layer_config(path, specs, acc_width):
    """Human- and testbench-readable summary of every layer's constants."""
    with open(path, "w") as f:
        f.write("// ELCT918 project - per-layer hardware constants\n")
        f.write(f"// accumulator width = {acc_width} bits\n")
        f.write("// accumulator wraps; PE psums are row units (conv1: stride-4 polyphase, 3 taps)\n")
        f.write("// name stride pad w_frac x_frac shift out_shift out_frac pool\n")
        for s in specs:
            f.write(f"{s.name} {s.stride} {s.pad} {s.w_frac} {s.x_frac} "
                    f"{s.shift} {s.out_shift} {s.out_frac} {int(s.pool_after)}\n")
