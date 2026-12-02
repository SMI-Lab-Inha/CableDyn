#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Compare a WaterKin SEASTATE_SPECTRAL run with a reference run on a converged SeaState grid.

Both runs are the same coupled OpenFAST case and sea (same seed); the reference takes its line
kinematics from a SeaState grid refined until halving its spacing changes nothing, the other from
the wave components at the nodes. For each named channel of the two CableDyn records
(<root>.CD.out) the script compares, after the start-up transient:

* the standard deviation (pass: within --std-tol, 1 %);
* the damage-equivalent range of the rainflow cycles for the Wohler exponent --wohler (pass:
  within --del-tol, 2 %);
* for the channels named with --p99, the 99th percentile of the absolute value (pass: within
  --p99-tol, 3 %).

The thresholds are those fixed before the runs. It exits with 1 when a comparison fails and
writes the table as CSV with --csv.

usage: openfast_wavekin_compare.py --reference <grid>.CD.out --spectral <spectral>.CD.out
       --channels FairTen1,L4HangTen,L4MaxCurv [--p99 L4MaxCurv] [--t-start 600] [--csv out.csv]
"""

from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "python"))
from cabledyn import read_output  # noqa: E402
from cabledyn.fatigue import damage_equivalent_range, rainflow_cycles  # noqa: E402


def window(path: Path, channel: str, t_start: float) -> np.ndarray:
    table = read_output(path)
    time = np.asarray(table.time)
    values = np.asarray(table.column(channel), dtype=float)
    keep = time >= t_start - 1e-9
    if not keep.any():
        raise SystemExit(f"{path}: no rows from t = {t_start} s")
    return values[keep]


def del_range(values: np.ndarray, wohler: float) -> float:
    return damage_equivalent_range(rainflow_cycles(values), wohler_exponent=wohler, reference_cycles=1.0e6)


def rel(a: float, b: float) -> float:
    return abs(a - b) / abs(b) if b != 0.0 else (0.0 if a == 0.0 else float("inf"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--reference", type=Path, required=True, help="CableDyn record of the converged-grid run")
    parser.add_argument("--spectral", type=Path, required=True, help="CableDyn record of the node-wise run")
    parser.add_argument("--channels", required=True, help="comma-separated channels to compare")
    parser.add_argument("--p99", default="", help="comma-separated channels whose 99th percentile is compared")
    parser.add_argument("--t-start", type=float, default=0.0, help="start of the compared window (s)")
    parser.add_argument("--wohler", type=float, default=3.0)
    parser.add_argument("--std-tol", type=float, default=0.01)
    parser.add_argument("--del-tol", type=float, default=0.02)
    parser.add_argument("--p99-tol", type=float, default=0.03)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args(argv)
    channels = [c.strip() for c in args.channels.split(",") if c.strip()]
    p99 = {c.strip() for c in args.p99.split(",") if c.strip()}
    rows = []
    failed = False
    for channel in channels + sorted(p99 - set(channels)):
        ref = window(args.reference, channel, args.t_start)
        spe = window(args.spectral, channel, args.t_start)
        if ref.size != spe.size:
            raise SystemExit(f"{channel}: {ref.size} reference rows against {spe.size} spectral rows")
        measures = []
        if channel in channels:
            measures += [("std", float(np.std(ref)), float(np.std(spe)), args.std_tol),
                         ("DEL", del_range(ref, args.wohler), del_range(spe, args.wohler), args.del_tol)]
        if channel in p99:
            measures.append(("p99|x|", float(np.percentile(np.abs(ref), 99.0)),
                             float(np.percentile(np.abs(spe), 99.0)), args.p99_tol))
        for name, a, b, tol in measures:
            r = rel(b, a)
            ok = r <= tol
            failed |= not ok
            rows.append({"channel": channel, "measure": name, "reference": a, "spectral": b,
                         "relative_difference": r, "tolerance": tol, "pass": ok})
            print(f"{channel:>16} {name:>7}: reference {a:.6e}, spectral {b:.6e}, "
                  f"{100 * r:.3f} % (<= {100 * tol:g} %) {'ok' if ok else 'FAIL'}")
    if args.csv:
        with args.csv.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
            writer.writeheader()
            writer.writerows(rows)
    print("FAIL" if failed else "PASS: the node-wise run agrees with the converged grid")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
