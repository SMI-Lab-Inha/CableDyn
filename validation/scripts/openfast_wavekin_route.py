#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Coupled checks of the node-wise wave route (WaterKin SEASTATE_SPECTRAL) in OpenFAST.

The IEA-15 MW UMaine model of the OpenFAST tutorial (the r-test ``MD_Shared`` turbine-1 files, pose
reset) with ``examples/openfast/CableDyn_UMaine.dat``, short runs on small SeaState grids
(``WaveTMax`` 200 s):

  agree        the tutorial grid (900 m half-widths, 25 m spacing, waves along x), where the grid
               route is valid, run on both routes for 60 s: the fairlead tensions agree in mean and
               standard deviation (reported; within 2 % required, a smoke check, not validation);
  oblique      waves at 30 deg on the platform-only MD_Shared grid: the spectral route runs (the
               grid route stops there, see openfast_wave_grid_guard.py);
  restart      the spectral route (also in a CurrMod 1 current on two grid levels), and the grid
               route under waveGridCheck warn on the platform-only grid, checkpointed at 10 s and
               restarted: from 10 s to 20 s the output rows equal those of the uninterrupted run,
               byte for byte, and the provenance records (<root>.CD.provenance.json) are the same
               but for restarted_from;
  current      in a 1 m/s CurrMod 1 current on a full-depth grid of two levels, the spectral route
               starts in the current profile: its line tensions at t = 0 are within 0.25 % of the
               grid route's on 81 levels, while the grid route on the two levels is 1 % or more off;
  refused      second-order kinematics (WvDiffQTF) and wave-current interaction (WvCrntMod 1 with a
               current) stop at initialisation with a message naming SEASTATE_GRID;
  record       the grid route on the platform-only grid, which the wave-grid guard stops at
               initialisation, leaves a provenance record "stopped" with every line out of the grid.

usage: openfast_wavekin_route.py --exe <openfast.exe> --case-dir <MD_Shared files> --work <dir>
"""

from __future__ import annotations

import argparse
import json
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
LIGHT = {"WaveTMax": "200"}
COVER = {"X_HalfWidth": "900", "Y_HalfWidth": "900", "Z_Depth": '"default"', "NX": "37", "NY": "2", "NZ": "11"}
# a 1 m/s CurrMod 1 current (the 1/7 power law) under small waves, on a full-depth grid
CURRENT = {**LIGHT, "Z_Depth": '"default"', "WaveHs": "0.1", "CurrMod": "1", "CurrSSV0": "1.0", "CurrSSDir": "0",
           "CurrNSRef": "20", "CurrNSV0": "0", "CurrNSDir": "0", "CurrDIV": "0", "CurrDIDir": "0"}


def set_value(path: Path, key: str, value: str) -> None:
    lines = path.read_text(encoding="latin-1").splitlines()
    pattern = re.compile(rf"^(\s*)(\S+)(\s+{re.escape(key)}\b)")
    hits = [i for i, line in enumerate(lines) if pattern.match(line)]
    if len(hits) != 1:
        raise SystemExit(f"{path.name}: expected one {key} row, found {len(hits)}")
    lines[hits[0]] = pattern.sub(lambda m: f"{m.group(1)}{value}{m.group(3)}", lines[hits[0]])
    path.write_text("\n".join(lines) + "\n", encoding="latin-1")


def prepare(case_dir: Path, folder: Path, seastate: dict[str, str], tmax: float, waterkin: str,
            fst: dict[str, str] | None = None, deck_rows: str = "") -> Path:
    if folder.exists():
        shutil.rmtree(folder)
    shutil.copytree(case_dir, folder)
    for key in ("PtfmSurge", "PtfmSway", "PtfmHeave", "PtfmRoll", "PtfmPitch", "PtfmYaw"):
        set_value(folder / ED, key, "0")
    set_value(folder / HD, "PtfmRefY", "0")
    for key, value in seastate.items():
        set_value(folder / SS, key, value)
    shutil.copy(ROOT / "examples/openfast/IEA-15-UMaine_CompMooring5_CableDyn.fst", folder / FST)
    set_value(folder / FST, "TMax", str(tmax))
    for key, value in (fst or {}).items():
        set_value(folder / FST, key, value)
    deck = (ROOT / "examples/openfast" / DECK).read_text(encoding="utf-8")
    deck = re.sub(r"(?m)^0(\s+)WaterKin\b", waterkin + r"\1WaterKin", deck, count=1)
    if deck_rows:
        deck = re.sub(r"(?m)^(\S+\s+dtM\b.*)$", lambda m: m.group(1) + "\n" + deck_rows, deck, count=1)
    (folder / DECK).write_text(deck, encoding="ascii")
    return folder


def run(exe: Path, folder: Path, args: list[str]) -> tuple[int, str]:
    proc = subprocess.run([str(exe), *args], cwd=folder, capture_output=True, text=True, errors="replace")
    log = proc.stdout + proc.stderr
    (folder / ("run.log" if args == [FST] else "restart.log")).write_text(log, encoding="utf-8")
    return proc.returncode, log


def table(path: Path) -> tuple[list[str], list[list[float]]]:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    start = next(i for i, line in enumerate(lines) if line.split()[:1] == ["Time"])
    header = lines[start].split()
    rows = []
    for line in lines[start + 2:]:
        parts = line.split()
        if len(parts) == len(header):
            rows.append([float(v) for v in parts])
    return header, rows


def rows_from(path: Path, t0: float) -> list[str]:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    start = next(i for i, line in enumerate(lines) if line.split()[:1] == ["Time"])
    out = []
    for line in lines[start + 2:]:
        parts = line.split()
        try:
            if float(parts[0]) > t0 + 1.0e-9:
                out.append(line)
        except (IndexError, ValueError):
            continue
    return out


def stats(values: list[float]) -> tuple[float, float]:
    mean = sum(values) / len(values)
    return mean, math.sqrt(sum((v - mean) ** 2 for v in values) / len(values))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--case-dir", type=Path, required=True)
    parser.add_argument("--work", type=Path, required=True)
    args = parser.parse_args()
    args.work.mkdir(parents=True, exist_ok=True)
    failures: list[str] = []

    # agree: both routes on a grid that is valid for the lines
    results = {}
    for route in ("SEASTATE_GRID", "SEASTATE_SPECTRAL"):
        folder = prepare(args.case_dir, args.work / f"agree_{route.lower()}", {**COVER, **LIGHT}, 60.0, route)
        code, log = run(args.exe, folder, [FST])
        if code != 0:
            failures.append(f"agree {route}")
            print(f"agree {route}: FAIL exit {code}\n    ..." + " ".join(log.split())[-1500:])
            continue
        header, rows = table(folder / "case.out")
        results[route] = {
            name: stats([r[header.index(name)] for r in rows if r[0] >= 10.0])
            for name in ("FairTen1", "FairTen2", "FairTen3")
        }
    if len(results) == 2:
        for name in ("FairTen1", "FairTen2", "FairTen3"):
            (mg, sg), (ms, ss) = results["SEASTATE_GRID"][name], results["SEASTATE_SPECTRAL"][name]
            dm, ds = abs(ms - mg) / abs(mg), abs(ss - sg) / max(sg, 1e-30)
            ok = dm <= 0.02 and ds <= 0.02
            print(f"agree {name}: mean {mg:.6e} / {ms:.6e} ({dm:.2%}), std {sg:.6e} / {ss:.6e} ({ds:.2%})"
                  f" {'ok' if ok else 'FAIL'}")
            if not ok:
                failures.append(f"agree {name}")

    # oblique on the platform-only grid
    folder = prepare(args.case_dir, args.work / "oblique", {**LIGHT, "WaveDir": "30"}, 5.0, "SEASTATE_SPECTRAL")
    code, log = run(args.exe, folder, [FST])
    ok = code == 0 and "OpenFAST terminated normally" in log and "SEASTATE_SPECTRAL" in log
    print(f"oblique 30 deg on the platform grid: {'runs' if ok else 'FAIL'}")
    if not ok:
        failures.append("oblique")
        print("    ..." + " ".join(log.split())[-1500:])

    # restart: the node-wise route, and the grid route under waveGridCheck warn on the platform-only
    # grid (out-of-grid events before and after the checkpoint in the provenance record)
    for tag, seastate, waterkin, rows in (
        ("spectral", {**COVER, **LIGHT, "WaveDir": "0"}, "SEASTATE_SPECTRAL", ""),
        ("spectral current", {**COVER, **CURRENT, "NZ": "2"}, "SEASTATE_SPECTRAL", ""),
        ("grid warn", {**LIGHT, "WaveDir": "0"}, "SEASTATE_GRID", "warn waveGridCheck"),
    ):
        name = tag.replace(" ", "_")
        base = prepare(args.case_dir, args.work / f"restart_ref_{name}", seastate, 20.0, waterkin,
                       deck_rows=rows)
        code_a, _ = run(args.exe, base, [FST])
        rst = prepare(args.case_dir, args.work / f"restart_run_{name}", seastate, 20.0, waterkin,
                      {"ChkptTime": "10.0"}, deck_rows=rows)
        code_b, _ = run(args.exe, rst, [FST])
        chk = sorted(rst.glob("case.*.chkp"))
        ok = code_a == 0 and code_b == 0 and bool(chk)
        same_record = False
        if ok:
            first = chk[0].name[: -len(".chkp")]
            for out in ("case.out", "case.CD.out"):
                shutil.copy(rst / out, rst / f"full_{out}")
            code_c, _ = run(args.exe, rst, ["-restart", first])
            ok = code_c == 0
            t0 = float(first.split(".")[-1]) * 0.025
            for out in ("case.out", "case.CD.out"):
                # OpenFAST appends the restarted rows to its .out after those of the first run;
                # CableDyn starts its .CD.out afresh at the checkpoint: compare the last rows
                ref_rows = rows_from(base / out, t0)
                ok = ok and rows_from(rst / out, t0)[-len(ref_rows) :] == ref_rows
                ok = ok and rows_from(base / out, t0) == rows_from(rst / f"full_{out}", t0)
            # the provenance records agree but for the one key restarted_from
            ref = json.loads((base / "case.CD.provenance.json").read_text(encoding="utf-8"))
            new = json.loads((rst / "case.CD.provenance.json").read_text(encoding="utf-8"))
            same_record = (
                ref.pop("restarted_from") is None
                and abs(new.pop("restarted_from") - t0) < 1.0e-9
                and ref == new
                and ref["status"] == "complete"
            )
            if tag == "grid warn":
                same_record = same_record and any(line["out_of_grid"] for line in ref["lines"])
            else:
                same_record = same_record and all(
                    line["dropped_velocity_variance_max"] is not None for line in ref["lines"]
                )
        print(f"restart at 10 s ({tag}): {'continues bit for bit' if ok else 'FAIL'}, provenance record "
              f"{'the same' if same_record else 'FAIL'}")
        if not (ok and same_record):
            failures.append(f"restart {tag}")

    # current start: in a CurrMod 1 current on a full-depth grid of two levels (the seabed and the
    # surface), the spectral route starts in the current profile itself, as the grid route does on
    # a fine grid (NZ 81), and not in the straight line the two levels give the grid route
    starts = {}
    for tag, route, nz in (("spectral NZ 2", "SEASTATE_SPECTRAL", "2"), ("grid NZ 2", "SEASTATE_GRID", "2"),
                           ("grid NZ 81", "SEASTATE_GRID", "81")):
        folder = prepare(args.case_dir, args.work / f"current_start_{tag.replace(' ', '_')}",
                         {**CURRENT, "NZ": nz}, 0.1, route,
                         deck_rows="warn waveGridCheck" if route == "SEASTATE_GRID" else "")
        code, log = run(args.exe, folder, [FST])
        if code != 0:
            print(f"current start {tag}: FAIL exit {code}\n    ..." + " ".join(log.split())[-1500:])
            continue
        header, rows = table(folder / "case.CD.out")
        starts[tag] = {name: rows[0][header.index(name)] for name in ("FairTen1", "AnchTen1", "FairTen2", "AnchTen2")}
    ok = len(starts) == 3
    if ok:
        ref = starts["grid NZ 81"]
        dev = {tag: max(abs(v - ref[k]) / ref[k] for k, v in starts[tag].items()) for tag in starts}
        ok = dev["spectral NZ 2"] <= 0.0025 and dev["grid NZ 2"] >= 0.01
        print(f"current start: the line tensions at t = 0 differ from those of the grid route on NZ 81 by at most "
              f"{dev['spectral NZ 2']:.3%} on the spectral route with NZ 2 (grid route with NZ 2: "
              f"{dev['grid NZ 2']:.3%}) {'ok' if ok else 'FAIL'}")
    if not ok:
        failures.append("current start")

    # refused
    for tag, edits in (
        ("second order", {**COVER, **LIGHT, "WvDiffQTF": "TRUE"}),
        ("wave-current", {**COVER, **LIGHT, "WvCrntMod": "1", "CurrMod": "1", "CurrDIV": "0.5"}),
    ):
        folder = prepare(args.case_dir, args.work / f"refused_{tag.replace(' ', '_')}", edits, 1.0,
                         "SEASTATE_SPECTRAL")
        code, log = run(args.exe, folder, [FST])
        flat = " ".join(log.split())
        ok = code != 0 and "SEASTATE_SPECTRAL" in flat and "SEASTATE_GRID" in flat
        print(f"refused {tag}: {'stops by name' if ok else 'FAIL'}")
        if not ok:
            failures.append(f"refused {tag}")
            print("    ..." + flat[-1500:])

    # the provenance record of a run the guard stops at initialisation: the grid route on the
    # platform-only grid (default waveGridCheck error)
    folder = prepare(args.case_dir, args.work / "record_stopped", {**LIGHT, "WaveDir": "0"}, 1.0, "SEASTATE_GRID")
    code, _ = run(args.exe, folder, [FST])
    record_path = folder / "case.CD.provenance.json"
    record = json.loads(record_path.read_text(encoding="utf-8")) if record_path.exists() else {}
    lines = record.get("lines") or []
    ok = (code != 0 and record.get("status") == "stopped" and bool(lines)
          and all(entry.get("out_of_grid") for entry in lines))
    print(f"record of a run the guard stops: {'stopped, lines out of the grid' if ok else 'FAIL'}")
    if not ok:
        failures.append("record stopped")
        print(f"    exit {code}, record {record}")

    if failures:
        print("FAIL: " + ", ".join(failures))
        return 1
    print("PASS: the node-wise wave route runs, agrees, restarts and refuses as required")
    return 0


if __name__ == "__main__":
    sys.exit(main())
