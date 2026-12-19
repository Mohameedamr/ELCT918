"""
ddr2_dram_power.py -- ELCT918 Lab 7, Task 3 bonus: DDR2 chip power (TN-47-04)

Micron TN-47-04 "Calculating Memory System Power for DDR2": build the DRAM
core power from the datasheet IDD currents, weighted by how often the
controller actually does each thing, then derate from the datasheet test
point (VDD max 1.9 V, tCK 2.5 ns = 400 MHz for -25E) to this board
(VDD 1.8 V, 300 MHz memory clock).

Currents: MT47H64M16 (x16), speed grade -25E, Micron 1Gb DDR2 datasheet.
The die revision of the board's chip is not known, so two sets are used:
    die H   Table 10, Rev. Y 02/14 (pp. 29-30)  -- the current datasheet
    E/G/H   Table 10, Rev. T 02/10 (pp. 28-29)  -- older, more conservative
IDD0 for die H is from the same table.

Usage pattern, from the Task 1 measurements:
    write-only: one access every 180.0 ns  = 54.0 tCK at 300 MHz
    read-only : one access every 352.4 ns  = 105.7 tCK
    each access is one BL8 burst = 4 tCK of data on the bus
    refresh tREFI 7.8 us, tRFC 127.5 ns (1Gb); a refresh precharges all
    banks, so a row is (re)activated about once per tREFI. Within a
    refresh interval the sequential sweep stays in one 1024-column row.

Run:  python -I scripts/ddr2_dram_power.py
"""

VDD_SPEC, VDD_USE = 1.9, 1.8           # TN-47-04 uses VDD max for datasheet power
F_SPEC, F_USE = 400.0, 300.0            # MHz
TCK = 1e3 / F_USE                       # ns
T_RC, T_RAS = 55.0, 40.0                # ns, -25E
T_RFC, T_REFI = 127.5, 7800.0           # ns, 1Gb

IDD = {   # mA, x16, -25E
    "die H (Rev Y)":   dict(IDD0=80,  IDD2N=30, IDD3N=35, IDD4W=160, IDD4R=150, IDD5=150),
    "E/G/H (Rev T)":   dict(IDD0=150, IDD2N=80, IDD3N=85, IDD4W=315, IDD4R=320, IDD5=280),
}
OPS = {"write": 180.0, "read": 352.4}   # ns per access, measured

v2 = (VDD_USE / VDD_SPEC) ** 2          # voltage derating
fs = F_USE / F_SPEC                     # frequency derating (background, burst terms)


def power(i, op, t_acc):
    burst_frac = (4 * TCK) / t_acc      # fraction of clocks with data on the bus
    # background: a row is open nearly all the time (open-page controller)
    p_bg = i["IDD3N"] * VDD_SPEC * v2 * fs
    # activate: once per refresh interval
    i_act = i["IDD0"] - (i["IDD3N"] * T_RAS + i["IDD2N"] * (T_RC - T_RAS)) / T_RC
    p_act = i_act * VDD_SPEC * v2 * (T_RC / T_REFI)
    # read or write bursts, above the active-standby floor
    i_burst = (i["IDD4W"] if op == "write" else i["IDD4R"]) - i["IDD3N"]
    p_rw = i_burst * VDD_SPEC * v2 * fs * burst_frac
    # refresh
    p_ref = (i["IDD5"] - i["IDD3N"]) * VDD_SPEC * v2 * (T_RFC / T_REFI)
    return dict(bg=p_bg, act=p_act, rw=p_rw, ref=p_ref,
                total=p_bg + p_act + p_rw + p_ref, burst_frac=burst_frac)


# termination on the 18 data-bus pins (16 DQ + 2 DM; DQS excluded):
# with ODT 75 ohm (= 150 ohm to VDDQ and 150 ohm to VSS, Thevenin 75 ohm to
# VTT = VDDQ/2) a driven line carries the same current whether it is a 1 or
# a 0 -- only its direction changes. Power per active pin, driver ~18 ohm:
#     I = (VDDQ/2) / (75 + 18);   P_line = VDDQ * I   (from the driver's rail)
VDDQ = 1.8
I_LINE = (VDDQ / 2) / (75 + 18)
P_PIN = VDDQ * I_LINE * 1e3                 # mW per pin while the burst is on
N_PINS = 18

print("TN-47-04 DRAM power, MT47H64M16-25E at %.1f V, %.0f MHz" % (VDD_USE, F_USE))
print("bus utilisation: write %.1f %%, read %.1f %%\n" %
      (100 * 4 * TCK / OPS["write"], 100 * 4 * TCK / OPS["read"]))
print("%-15s %-6s %8s %8s %8s %8s %9s" % ("IDD set", "op", "backgr", "activ", "rd/wr", "refresh", "core mW"))
for name, i in IDD.items():
    for op, t in OPS.items():
        p = power(i, op, t)
        print("%-15s %-6s %8.1f %8.2f %8.2f %8.2f %9.1f" % (
            name, op, p["bg"], p["act"], p["rw"], p["ref"], p["total"]))

print("\ntermination, per data pin while driven: %.1f mW (same for a 0 or a 1)" % P_PIN)
for op, t in OPS.items():
    frac = 4 * TCK / t
    print("  %-5s: %d pins x %.1f mW x %.1f %% of the time = %.2f mW" % (
        op, N_PINS, P_PIN, 100 * frac, N_PINS * P_PIN * frac))
