#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Vertex exactness of the node-wise wave kinematics (WaterKin SEASTATE_SPECTRAL), no coupled run.

For each case a SeaState input is derived from a base file (the r-test ``MD_Shared``
``SeaState.dat`` of the OpenFAST tutorial) and given to ``cabledyn_wavekin_check`` (built in the
OpenFAST tree with CableDyn, target ``cabledyn_wavekin_check``). The checker initialises SeaState,
builds the node-wise field from its components as the CableDyn module does, and compares the
velocity, acceleration, dynamic pressure and elevation with SeaState's grid at the grid vertices and
a set of wave steps; with stretching (WaveStMod 1 to 3) also the stretched values with SeaState's own
sampler where it reads grid levels only. At points on and up to 5 m below the seabed, where a grounded
line rests, it compares the fluid of both routes at the seabed. It fails when a difference exceeds
1e-5 of the largest grid value of that quantity (the single-precision round-off of SeaState's FFT).

Cases: long-crested JONSWAP at 0, 30 and 90 deg in 50 m and 200 m of water and in 1000 m (deep
components, k h > 89.4); a short-crested sea (WaveDirMod 1); a regular wave (WaveMod 1); a
constrained wave (ConstWaveMod 1); WaveStMod 1, 2 and 3; FAST.Farm's Mod_WaveField = 2 phase shift
(a turbine at (500, -300) m); a WaveTimeShift with and without stretching.
The grids are small (WaveTMax 200 s, 13 x 13 x 10 points).

Use a checker built in double precision. In a single-precision build the WaveStMod 3 cases differ by
about 6e-4 at the still-water level: the Wheeler depth of a node there is rounded to 1e-5 m below it,
which SeaState's stretched vertical coordinate, steep at the surface, reads as part of a grid cell.

usage: openfast_wavekin_vertex.py --check <cabledyn_wavekin_check> --seastate <SeaState.dat>
                                  --work <dir>
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

BASE = {
    "WaveMod": "2",
    "WaveStMod": "0",
    "WvCrntMod": "0",
    "WaveTMax": "200",
    "WaveDT": "0.2",
    "WaveHs": "6.0",
    "WaveTp": "10",
    "WaveDir": "0",
    "WaveDirMod": "0",
    "X_HalfWidth": "120",
    "Y_HalfWidth": "120",
    "Z_Depth": '"default"',
    "NX": "7",
    "NY": "7",
    "NZ": "10",
    "CurrMod": "0",
    "WvDiffQTF": "FALSE",
    "WvSumQTF": "FALSE",
    "ConstWaveMod": "0",
}

# name: (SeaState edits, water depth, extra checker arguments)
CASES: dict[str, tuple[dict[str, str], float, list[str]]] = {
    "lc0_h50": ({}, 50.0, []),
    "lc30_h200": ({"WaveDir": "30"}, 200.0, []),
    "lc90_h200": ({"WaveDir": "90"}, 200.0, []),
    "lc30_h1000": ({"WaveDir": "30", "WvHiCOff": "2.5"}, 1000.0, []),
    "short_h200": (
        {"WaveDirMod": "1", "WaveDirSpread": "2", "WaveNDir": "5", "WaveDirRange": "90"},
        200.0,
        [],
    ),
    "regular_h200": ({"WaveMod": "1", "WaveHs": "4", "WaveDir": "45"}, 200.0, []),
    "constrained_h200": (
        {"ConstWaveMod": "1", "CrestHmax": "14", "CrestTime": "60", "WaveDir": "30"},
        200.0,
        [],
    ),
    "stretch1_h200": ({"WaveStMod": "1", "WaveDir": "30"}, 200.0, []),
    "stretch2_h200": ({"WaveStMod": "2", "WaveDir": "30"}, 200.0, []),
    "stretch3_h200": ({"WaveStMod": "3", "WaveDir": "30"}, 200.0, []),
    "farm_shift_h200": ({"WaveDir": "30"}, 200.0, ["500", "-300"]),
    "time_shift_h200": ({"WaveDir": "30"}, 200.0, ["0", "0", "0.6"]),
    "time_shift_long_h200": ({"WaveDir": "30"}, 200.0, ["0", "0", "37.45"]),
    "time_shift_stretch1_h200": ({"WaveStMod": "1", "WaveDir": "30"}, 200.0, ["0", "0", "0.6"]),
    "time_shift_stretch3_h200": ({"WaveStMod": "3", "WaveDir": "30"}, 200.0, ["0", "0", "0.6"]),
}


def set_value(text: str, key: str, value: str, name: str) -> str:
    pattern = re.compile(rf"(?m)^(\s*)(\S+)(\s+{re.escape(key)}\b)")
    if len(pattern.findall(text)) != 1:
        raise SystemExit(f"{name}: expected one {key} row in the base SeaState file")
    return pattern.sub(lambda m: f"{m.group(1)}{value}{m.group(3)}", text)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", type=Path, required=True)
    parser.add_argument("--seastate", type=Path, required=True)
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--only", nargs="*", default=None)
    args = parser.parse_args()
    args.work.mkdir(parents=True, exist_ok=True)
    base = args.seastate.read_text(encoding="latin-1")
    failures = []
    for name, (edits, depth, extra) in CASES.items():
        if args.only and name not in args.only:
            continue
        text = base
        for key, value in {**BASE, **edits}.items():
            text = set_value(text, key, value, name)
        folder = args.work / name
        folder.mkdir(exist_ok=True)
        (folder / "SeaState.dat").write_text(text, encoding="latin-1")
        proc = subprocess.run(
            [str(args.check), "SeaState.dat", str(depth), *extra],
            cwd=folder,
            capture_output=True,
            text=True,
            errors="replace",
        )
        log = proc.stdout + proc.stderr
        (folder / "check.log").write_text(log, encoding="utf-8")
        rows = [line for line in log.splitlines() if "relative" in line or "SeaState grid" in line]
        verdict = "PASS" if proc.returncode == 0 and "PASS:" in log else "FAIL"
        print(f"{name:20s} {verdict}")
        for row in rows:
            print("    " + row.strip())
        if verdict != "PASS":
            failures.append(name)
            print("    " + "\n    ".join(log.splitlines()[-8:]))
    if failures:
        print("FAIL: " + ", ".join(failures))
        return 1
    print("PASS: the node-wise kinematics equal the SeaState grid at its vertices in every case")
    return 0


if __name__ == "__main__":
    sys.exit(main())
