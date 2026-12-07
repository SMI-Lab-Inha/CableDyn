#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""The element at a clamped, moving end damps the rate of its own twist.

The 80 m Gulf of Mexico power cable of ``examples/lozon_gomex80_power_cable_motion.dat`` with
torsion (GJ = 50 kN m^2, a torque-tension coupling K = 3.0 MN m, K/GJ = 60, and a torsional
damping Bt = 500 N m^2 s), clamped and restrained in torsion at the hang-off on 0.5 m elements.
The hang-off surges and heaves along a record sampled every 0.05 s and interpolated by cubic
Hermite polynomials at the 0.0125 s step, so that the prescribed acceleration jumps at every
fourth step, as a spline through a sampled vessel record or a host's extrapolated inputs do.

Along the cable's stretch, its stiffest motion, the free nodes' velocities are those of the
generalised-alpha recursion, which rings after each jump, while the hang-off node carried the
host's exact velocity. The end element's stretch rate g . q_dot kept the ringing of its free
node, and the coupling put (K/GJ) Bt/l0 times it into the element's torsional damping, which
its twist then cancelled: the hang-off element's twist was not the one its torque and tension
give. Its departure from the section law was 9 times the next element's (9.7 N m against
1.1 N m); with the hang-off node run through the same recursion the two agree within 2 %.

Gate, on the driver's output: each of the two elements at the hang-off satisfies the section law
M = GJ tau + K eps, T = EA eps + K tau up to its damping torque, and the departure (its
standard deviation over the run) is at most 1.5 times larger in the hang-off element than in
the next one.

usage: test_clamped_twist_rate.py --exe <cabledyn> --examples <examples> --output <dir>
"""

from __future__ import annotations

import argparse
import math
import subprocess
import sys
from pathlib import Path

GJ, K, EA = 5.0e4, 3.0e6, 4.69e8
L0 = 0.5  # the hang-off elements
DT, KNOT, TMAX, T0 = 0.0125, 0.05, 8.0, 3.0
POINT = (5.0, 0.0, -14.0)


def deck_text(base: str) -> str:
    out = []
    for line in base.split("\n"):
        f = line.split()
        if f[:1] == ["TypeName"]:
            line = ("TypeName  Diam   MassDenInAir  EA       BA   EI       GAs      GJ|K|Bt"
                    "              Irt     Irn     Cd_n Cd_t Ca_n Ca_t")
        elif f[:1] == ["(-)"] and "(kg/m)" in f:
            line = ("(-)       (m)    (kg/m)        (N)      (-)  (N-m2)   (N)      (N-m2|N-m|N-m2-s)"
                    "    (kg-m)  (kg-m)  (-)  (-)  (-)  (-)")
        elif f[:1] in (["bare"], ["buoy"]) and len(f) == 10:
            irt = "0.0587" if f[0] == "bare" else "0.3129"
            line = " ".join(f[:6] + ["9.02e7", "5.0e4|3.0e6|500", irt, f"{2 * float(irt):.4f}"] + f[6:])
        elif f[:4] == ["1", "bare", "68.114", "28"]:
            line = "1       bare      8.0      16\n1       bare      60.114   24"
        elif line.startswith("--------------------- OPTIONS"):
            line = (
                "--------------------- END CONNECTIONS ---------------------------------------\n"
                "LineID  End  Stiffness  EzX      EzY  EzZ       TorsStiffness  NxX  NxY  NxZ  Pretwist\n"
                "(-)     (-)  (N-m/rad)  (-)      (-)  (-)       (N-m/rad)      (-)  (-)  (-)  (deg)\n"
                "1       A    Rigid      0.14641  0.0  -0.98922  Rigid          0.0  1.0  0.0  0.0\n" + line
            )
        elif f[1:2] == ["dtM"]:
            line = f"{DT} dtM"
        elif f[1:2] == ["TMax"]:
            line = f"{TMAX} TMax"
        elif f[1:2] == ["motionFile"]:
            line = "clamped_twist_rate_motion.txt motionFile"
        elif f[:1] == ["dynamic_solver"]:
            line = "dynamic_solver 1.0e-8 1.0e-14 60 12"
        elif line.startswith("--------------------- OUTPUTS"):
            line += "\n" + "\n".join(
                f'"{c}"' for c in ("Twist1N1", "Twist1N2", "Twist1N3", "Torq1N1", "Torq1N2", "Ten1N1", "Ten1N2")
            )
        out.append(line)
    return "\n".join(out)


def record(t: float) -> tuple[float, float]:
    """Surge and heave of the sampled record (smooth start over 2 s)."""
    s = min(t / 2.0, 1.0)
    ramp = s**3 * (10.0 - 15.0 * s + 6.0 * s * s)
    x = 0.2 * math.sin(2 * math.pi * t / 3.1) + 0.01 * math.sin(2 * math.pi * t / 0.9 + 1.0)
    z = 0.4 * math.sin(2 * math.pi * t / 4.3 + 0.5) + 0.01 * math.sin(2 * math.pi * t / 0.7)
    return ramp * x, ramp * z


def motion_text() -> str:
    """Cubic Hermite interpolation of the record's 0.05 s samples (finite-difference slopes):
    position and velocity continuous, the acceleration jumping at the samples."""
    n = round(TMAX / KNOT) + 2
    samp = [record(KNOT * i) for i in range(n + 1)]
    slope = [
        tuple((samp[min(i + 1, n)][j] - samp[max(i - 1, 0)][j]) / (KNOT * (min(i + 1, n) - max(i - 1, 0)))
                for j in (0, 1))
        for i in range(n + 1)
    ]
    slope[0] = (0.0, 0.0)
    rows = ["# time point x y z vx vy vz ax ay az"]
    for k in range(round(TMAX / DT) + 1):
        t = DT * k
        i = min(int(t / KNOT + 1e-9), n - 1)
        u = (t - KNOT * i) / KNOT
        h = KNOT
        val = []
        for j in (0, 1):
            f0, f1, g0, g1 = samp[i][j], samp[i + 1][j], slope[i][j], slope[i + 1][j]
            x = (2 * u**3 - 3 * u**2 + 1) * f0 + (u**3 - 2 * u**2 + u) * h * g0 + (-2 * u**3 + 3 * u**2) * f1 \
                + (u**3 - u**2) * h * g1
            v = ((6 * u**2 - 6 * u) * f0 + (3 * u**2 - 4 * u + 1) * h * g0 + (-6 * u**2 + 6 * u) * f1
                 + (3 * u**2 - 2 * u) * h * g1) / h
            a = ((12 * u - 6) * f0 + (6 * u - 4) * h * g0 + (-12 * u + 6) * f1 + (6 * u - 2) * h * g1) / h**2
            val.append((x, v, a))
        (x, vx, ax), (z, vz, az) = val
        rows.append(
            f"{t:.4f} 1 {POINT[0] + x:.12e} {POINT[1]:.12e} {POINT[2] + z:.12e} {vx:.12e} 0.0 {vz:.12e} "
            f"{ax:.12e} 0.0 {az:.12e}"
        )
    return "\n".join(rows) + "\n"


def std(xs: list[float]) -> float:
    m = sum(xs) / len(xs)
    return math.sqrt(sum((x - m) ** 2 for x in xs) / len(xs))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", required=True)
    ap.add_argument("--examples", required=True)
    ap.add_argument("--output", required=True)
    args = ap.parse_args()
    out = Path(args.output)
    out.mkdir(parents=True, exist_ok=True)
    base = (Path(args.examples) / "lozon_gomex80_power_cable_motion.dat").read_text(encoding="utf-8")
    text = deck_text(base)
    for needle in ("5.0e4|3.0e6|500", "END CONNECTIONS", "clamped_twist_rate_motion.txt", "8.0      16",
                   '"Twist1N3"'):
        if needle not in text:
            print(f"FAIL: the deck edit did not place {needle!r}")
            return 1
    deck = out / "clamped_twist_rate.dat"
    deck.write_text(text, encoding="utf-8", newline="\n")
    (out / "clamped_twist_rate_motion.txt").write_text(motion_text(), encoding="utf-8", newline="\n")
    # run in the output folder, where the deck names its motion file
    cmd = [str(Path(args.exe).resolve()), str(deck.resolve()), str((out / "clamped_twist_rate").resolve())]
    p = subprocess.run(cmd, capture_output=True, text=True, check=False, cwd=out)
    if p.returncode != 0:
        print("FAIL: the deck stopped: " + (p.stdout + p.stderr)[-600:])
        return 1
    lines = (out / "clamped_twist_rate.out").read_text(encoding="utf-8").splitlines()
    head = next(i for i, ln in enumerate(lines) if ln.startswith("Time"))
    names = lines[head].split("\t")
    col = {n.strip(): i for i, n in enumerate(names)}
    rows = [[float(v) for v in ln.split()] for ln in lines[head + 1:] if ln.strip()]
    rows = [r for r in rows if r[0] >= T0]
    dev: dict[int, list[float]] = {1: [], 2: []}
    for r in rows:
        tw = [math.radians(r[col[f"Twist1N{j}"]]) for j in (1, 2, 3)]
        # element torques: an end node takes its element's, an interior node the mean of two
        m1 = r[col["Torq1N1"]]
        m2 = 2.0 * r[col["Torq1N2"]] - m1
        t1 = r[col["Ten1N1"]]
        t2 = r[col["Ten1N2"]]
        for e, (m, ten, d) in ((1, (m1, t1, tw[1] - tw[0])), (2, (m2, t2, tw[2] - tw[1]))):
            tau = d / L0
            eps = (ten - K * tau) / EA
            dev[e].append(m - GJ * tau - K * eps)
    s1, s2 = std(dev[1]), std(dev[2])
    print(f"section-law departure (std) over {len(rows)} outputs: hang-off element {s1:.4g} N m, next {s2:.4g} N m")
    if not s1 <= 1.5 * s2:
        print("FAIL: the hang-off element's damping torque is not that of its own twist rate")
        return 1
    print("PASS: the element at a clamped, moving end damps the rate of its own twist")
    return 0


if __name__ == "__main__":
    sys.exit(main())
