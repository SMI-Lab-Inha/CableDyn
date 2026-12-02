#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Coupled check of the SeaState wave-grid guard (OPTIONS waveGridCheck) in OpenFAST.

The IEA-15 MW UMaine model of the OpenFAST tutorial (the r-test ``MD_Shared`` turbine-1 files,
pose reset as in doc/tutorial_openfast.rst) runs with ``examples/openfast/CableDyn_UMaine.dat``
under SeaState grids that do and do not serve its lines. Every case is short (``TMax`` 1 s, the
mid-run case 60 s) and its grid small (``WaveTMax`` 200 s), so the whole set needs well under
1 GB.

Cases that must STOP by default (``waveGridCheck error``) and RUN with ``waveGridCheck warn``:

  outside      the MD_Shared grid (100 m half-widths, 40 m deep): nodes outside at t = 0;
  ny2_oblique  a grid covering the lines with NY = 2 under long-crested waves at 30 deg (line 1, which
               lies along y = 0, is reported with the others);
  ny2_short    the same grid under a short-crested sea (WaveDirMod 1, 5 directions over 60 deg);
  midrun       one 178 m chain from a platform point at x = 58 m to an anchor 176 m below and
               18 m inboard, the platform's only line, on a grid 2 m wider in x than that point:
               the platform drifts down-wave (+x, about 8 m in 60 s) and carries nodes out during
               the run, which stops at t > 0.

  ext_oblique  the covering grid with NY = 2 under supplied kinematics (WaveMod 6, HydroDyn PotMod 0)
               of a wave at 30 deg, with WaveDir left at 0 (unused in that mode): judged from the data.

Cases that must RUN by default, with no guard message:

  ny2_along_x  the covering grid with NY = 2 under waves at 0 deg (the tutorial grid);
  nx2_along_y  NX = 2, NY = 37 under waves at 90 deg;
  ext_along_x  the covering grid with NY = 2 under supplied kinematics of a wave at 0 deg.

Each stopping case's message must name the time, a line, the node count, the deepest and the
shallowest node, and the option that downgrades it. With ``--base-exe`` (a reference openfast.exe
with the same grid sampling: a build at or after the commit that samples the grid at the positions
of the sample time; an earlier build samples a mooring step behind and differs by design), the two
running cases and the ``outside`` and ``ny2_oblique`` cases under ``warn`` must give the same
``.out`` and ``.CD.out`` data rows as that build, byte for byte: the guard and its record do not
change a result.

usage: openfast_wave_grid_guard.py --exe <openfast.exe> --case-dir <MD_Shared files>
                                   --work <dir> [--base-exe <openfast.exe>]
"""

from __future__ import annotations

import argparse
import math
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ED = "IEA-15-240-RWT-UMaineSemi_ElastoDynT1.dat"
HD = "IEA-15-240-RWT-UMaineSemi_HydroDynT1.dat"
SS = "SeaState.dat"
FST = "case.fst"
DECK = "CableDyn_UMaine.dat"

COVER = {"X_HalfWidth": "900", "Y_HalfWidth": "900", "Z_Depth": '"default"', "NX": "37", "NY": "2", "NZ": "11"}
LIGHT = {"WaveTMax": "200"}
# WaveMod 6 reads WaveTMax/WaveDT + 1 records of the whole grid from text files; keep them small
EXTERNAL = {"WaveMod": "6", "WaveTMax": "20", "WaveDT": "0.25", "WvKinFile": '"ext/wave"'}

HANGING_DECK = """--------------------- CableDyn Input File ------------------------------------
One chain from a point of the IEA-15 MW UMaine platform at x = 58 m to an anchor below it (wave-grid guard)
--------------------------- LINE TYPES ----------------------------------------
Name  Diam   Mass    EA       BA    EI    Cdn   Cdt   Can   Cat
(-)   (m)    (kg/m)  (N)      (-)   (Nm2) (-)   (-)   (-)   (-)
main  0.333  685.00  3.27e9   -1.0  0.0   2.0   0.4   0.82  0.27
--------------------------- POINTS --------------------------------------------
ID   Type      X         Y        Z
(-)  (-)      (m)       (m)      (m)
1    Coupled   58.000     0.000  -14.000
2    Fixed     40.000     0.000  -190.000
--------------------------- LINES ---------------------------------------------
ID  NodeA  NodeB  Outputs
(-)  (-)    (-)    (-)
1    1      2      -
--------------------------- SECTIONS ------------------------------------------
LineID  LineType  Length  NumSegs
(-)     (-)       (m)     (-)
1       main      178.0   30
--------------------------- OPTIONS -------------------------------------------
3.0e6    kBot              - Seabed penalty stiffness base (Pa/m)
3.0e5    cBot              - Seabed normal damping base (Pa-s/m)
0.025    dtM               - CableDyn internal time step (s)
--------------------------- OUTPUTS -------------------------------------------
"FairTen1"
END
--------------------------- need this line ------------------------------------
"""

# case: (SeaState edits, deck, TMax, stops by default)
CASES = {
    "outside": ({**LIGHT}, DECK, 1.0, True),
    "ny2_oblique": ({**COVER, **LIGHT, "WaveDir": "30"}, DECK, 1.0, True),
    "ny2_short": (
        {**COVER, **LIGHT, "WaveDirMod": "1", "WaveDirSpread": "1", "WaveNDir": "5", "WaveDirRange": "60"},
        DECK,
        1.0,
        True,
    ),
    "midrun": (
        {**LIGHT, "X_HalfWidth": "60", "Y_HalfWidth": "60", "Z_Depth": '"default"', "NX": "7", "NY": "7", "NZ": "11"},
        "hanging.dat",
        60.0,
        True,
    ),
    "ny2_along_x": ({**COVER, **LIGHT}, DECK, 1.0, False),
    "nx2_along_y": ({**COVER, **LIGHT, "NX": "2", "NY": "37", "WaveDir": "90"}, DECK, 1.0, False),
    # supplied kinematics (WaveMod 6, written by write_external): SeaState does not use WaveDir in
    # this mode, so the guard judges the grid from the data; WaveDir is left at 0 on purpose
    "ext_oblique": ({**COVER, **EXTERNAL}, DECK, 1.0, True),
    "ext_along_x": ({**COVER, **EXTERNAL}, DECK, 1.0, False),
}
# the direction (deg) of the long-crested wave written into each WaveMod 6 case's files
EXTERNAL_DIR = {"ext_oblique": 30.0, "ext_along_x": 0.0}
BIT_IDENTICAL = [("ny2_along_x", "error"), ("nx2_along_y", "error"), ("outside", "warn"), ("ny2_oblique", "warn")]


def set_value(path: Path, key: str, value: str) -> None:
    """Replace the value of the one row ``<value> <key> ...`` of an OpenFAST input file."""
    lines = path.read_text(encoding="latin-1").splitlines()  # byte for byte
    pattern = re.compile(rf"^(\s*)(\S+)(\s+{re.escape(key)}\b)")
    hits = [i for i, line in enumerate(lines) if pattern.match(line)]
    if len(hits) != 1:
        raise SystemExit(f"{path.name}: expected one {key} row, found {len(hits)}")
    lines[hits[0]] = pattern.sub(lambda m: f"{m.group(1)}{value}{m.group(3)}", lines[hits[0]])
    path.write_text("\n".join(lines) + "\n", encoding="latin-1")


def write_external(folder: Path, direction_deg: float) -> None:
    """The WaveMod 6 files of a long-crested Airy wave (1 m amplitude, 10 s, travelling at
    ``direction_deg``) on the COVER grid, in SeaState's layout: 13 header lines, then for every
    time step, depth level (z = (cos(k dtheta) - 1) Z_Depth) and y, one row of the x values."""
    depth, half = 200.0, 900.0
    nx, ny, nz = int(COVER["NX"]), int(COVER["NY"]), int(COVER["NZ"])
    tmax, dt = float(EXTERNAL["WaveTMax"]), float(EXTERNAL["WaveDT"])
    xs = [-half + i * half / (nx - 1) for i in range(2 * nx - 1)]
    ys = [-half + j * half / (ny - 1) for j in range(2 * ny - 1)]
    dth = math.pi / (2 * (nz - 1))
    zs = [(math.cos(k * dth) - 1.0) * depth for k in range(nz)]
    omega = 2.0 * math.pi / 10.0
    k_wave = omega**2 / 9.80665  # omega^2 = g k tanh(k h), by fixed point
    for _ in range(50):
        k_wave = omega**2 / (9.80665 * math.tanh(k_wave * depth))
    cb, sb = math.cos(math.radians(direction_deg)), math.sin(math.radians(direction_deg))
    steps = round(tmax / dt)
    out = folder / "ext"
    out.mkdir()
    header = [f"wave-grid guard test: Airy wave at {direction_deg} deg"] + ["-"] * 12

    def phase(t: float, x: float, y: float) -> float:
        return omega * t - k_wave * (x * cb + y * sb)

    def rows(name: str) -> list[str]:
        lines = []
        for m in range(steps + 1):
            for z in zs:
                ch = math.cosh(k_wave * (z + depth)) / math.sinh(k_wave * depth)
                sh = math.sinh(k_wave * (z + depth)) / math.sinh(k_wave * depth)
                cp = 1025.0 * 9.80665 * math.cosh(k_wave * (z + depth)) / math.cosh(k_wave * depth)
                for y in ys:
                    values = []
                    for x in xs:
                        p = phase(m * dt, x, y)
                        # u = omega ch cos p (along the heading), w = omega sh sin p
                        value = {
                            "Vxi": omega * ch * math.cos(p) * cb,
                            "Vyi": omega * ch * math.cos(p) * sb,
                            "Vzi": omega * sh * math.sin(p),
                            "Axi": -(omega**2) * ch * math.sin(p) * cb,
                            "Ayi": -(omega**2) * ch * math.sin(p) * sb,
                            "Azi": omega**2 * sh * math.cos(p),
                            "DynP": cp * math.cos(p),
                        }[name]
                        values.append(f"{value:.7e}")
                    lines.append(" ".join(values))
        return lines

    for name in ("Vxi", "Vyi", "Vzi", "Axi", "Ayi", "Azi", "DynP"):
        (out / f"wave.{name}").write_text("\n".join(header + rows(name)) + "\n", encoding="ascii")
    elev = [
        " ".join(f"{math.cos(phase(m * dt, x, y)):.7e}" for x in xs) for m in range(steps + 1) for y in ys
    ]
    (out / "wave.Elev").write_text("\n".join(header + elev) + "\n", encoding="ascii")


def prepare(case_dir: Path, work: Path, name: str, mode: str, suffix: str = "") -> Path:
    """A case folder: the turbine files with the pose reset, the SeaState edits and the deck."""
    edits, deck, tmax, _ = CASES[name]
    folder = work / f"{name}_{mode}{suffix}"
    if folder.exists():
        shutil.rmtree(folder)
    shutil.copytree(case_dir, folder)
    for key in ("PtfmSurge", "PtfmSway", "PtfmHeave", "PtfmRoll", "PtfmPitch", "PtfmYaw"):
        set_value(folder / ED, key, "0")
    set_value(folder / HD, "PtfmRefY", "0")
    for key, value in edits.items():
        set_value(folder / SS, key, value)
    if name in EXTERNAL_DIR:  # SeaState refuses WaveMod 6 with potential flow
        set_value(folder / HD, "PotMod", "0")
        write_external(folder, EXTERNAL_DIR[name])
    shutil.copy(ROOT / "examples/openfast/IEA-15-UMaine_CompMooring5_CableDyn.fst", folder / FST)
    set_value(folder / FST, "TMax", str(tmax))
    if deck == DECK:
        text = (ROOT / "examples/openfast" / DECK).read_text(encoding="utf-8")
    else:
        text = HANGING_DECK
        set_value(folder / FST, "MooringFile", f'"{deck}"')
    if mode == "warn":
        text = re.sub(r"(?m)^(\S+\s+dtM\b.*)$", r"\1\nwarn      waveGridCheck    - downgrade the wave-grid guard", text, count=1)
    (folder / deck).write_text(text, encoding="ascii")
    return folder


def run(exe: Path, folder: Path) -> tuple[int, str]:
    proc = subprocess.run([str(exe), FST], cwd=folder, capture_output=True, text=True, errors="replace")
    return proc.returncode, proc.stdout + proc.stderr


def data_rows(path: Path) -> list[str]:
    """The rows of an output table from its 'Time' header on (the preamble names the build)."""
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    start = next((i for i, line in enumerate(lines) if line.split()[:1] == ["Time"]), 0)
    return lines[start:]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--case-dir", type=Path, required=True)
    parser.add_argument("--work", type=Path, required=True)
    parser.add_argument("--base-exe", type=Path)
    args = parser.parse_args()
    args.work.mkdir(parents=True, exist_ok=True)
    failures: list[str] = []

    for name, (_, deck, _, stops) in CASES.items():
        for mode in ("error", "warn") if stops else ("error",):
            folder = prepare(args.case_dir, args.work, name, mode)
            code, log = run(args.exe, folder)
            (folder / "run.log").write_text(log, encoding="utf-8")
            log = " ".join(log.split())  # OpenFAST wraps the messages
            guard = re.search(r"CableDyn mooring module: (\d+ of the \d+ CableDyn sampling nodes|the SeaState wave-kin)", log)
            tag = f"{name} [{mode}]"
            if stops and mode == "error":
                ok = code != 0 and guard is not None and "waveGridCheck warn" in log
                ok = ok and re.search(r"line \d+, \d+ nodes?, (deepest at|at) \(x, y, z\)", log) is not None
                if name != "midrun" and "lie outside" in log:
                    ok = ok and "at t = 0 s" in log
                if name == "midrun":
                    times = [float(t) for t in re.findall(r"wave-kinematics grid at t = ([0-9.Ee+-]+) s", log)]
                    ok = ok and bool(times) and times[0] > 0.0
                if name.startswith("ny2") or name == "ext_oblique":
                    # every line sampling the grid in the water counts, line 1 along y = 0 too
                    ok = ok and "NY = 2 (3 points" in log and "line 1, 51 nodes" in log
                if name == "ext_oblique":
                    ok = ok and "externally supplied wave kinematics (WaveMod 6)" in log
                if name == "outside":
                    ok = ok and "shallowest at" in log
                print(f"{tag:22s} exit {code}: {'stops as required' if ok else 'FAIL'}")
            elif stops:
                ok = code == 0 and "OpenFAST terminated normally" in log and guard is not None
                print(f"{tag:22s} exit {code}: {'runs with the warning' if ok else 'FAIL'}")
            else:
                ok = code == 0 and "OpenFAST terminated normally" in log and guard is None
                print(f"{tag:22s} exit {code}: {'runs, no guard message' if ok else 'FAIL'}")
            if not ok:
                failures.append(tag)
                print("    ..." + log[-2000:])

    if args.base_exe:
        for name, mode in BIT_IDENTICAL:
            new = args.work / f"{name}_{mode}"
            base = prepare(args.case_dir, args.work, name, mode, "_base")
            code, log = run(args.base_exe, base)
            if mode == "warn" and "unknown OPTION keyword" in log:
                # a build before the guard knows no waveGridCheck and only warned: drop the row
                deck_path = base / CASES[name][1]
                deck_path.write_text(
                    re.sub(r"(?m)^warn\s+waveGridCheck.*\n", "", deck_path.read_text(encoding="ascii")),
                    encoding="ascii",
                )
                code, log = run(args.base_exe, base)
            (base / "run.log").write_text(log, encoding="utf-8")
            same = code == 0
            for suffix in (".out", ".CD.out"):
                a, b = new / f"case{suffix}", base / f"case{suffix}"
                same = same and a.exists() and b.exists() and data_rows(a) == data_rows(b)
            tag = f"{name} [{mode}] vs base"
            print(f"{tag:22s} {'bit-identical data rows' if same else 'FAIL: differs'}")
            if not same:
                failures.append(tag)

    if failures:
        print("FAIL: " + ", ".join(failures))
        return 1
    print("PASS: the wave-grid guard stops, warns and passes as required")
    return 0


if __name__ == "__main__":
    sys.exit(main())
