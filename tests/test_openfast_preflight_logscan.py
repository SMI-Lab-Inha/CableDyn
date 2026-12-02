#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""The OpenFAST pre-flight checker and log scanner (integration/openfast), on synthetic cases.

* pre-flight: a grid that covers the lines with NY = 2 under waves along x passes; the same grid
  under waves at 30 deg stops (NY = 2 across the sea) unless the deck sets waveGridCheck warn; a
  grid of 100 m half-widths stops on the line ends outside it, but not on the node-wise route;
  the node-wise route refuses WvCrntMod 1; the stored memory follows the documented formula and the
  Catmull-Rom amplitude midway between grid points is 9/8 cos(phi/2) - 1/8 cos(3 phi/2);
* log scanner: the guard messages of a stopped run (wrapped at 100 columns, as OpenFAST prints
  them) give the per-line count, time and nodes, and a provenance record beside the log is read;
  a FAST.Farm log ends normally and takes its route from its record.

usage: test_openfast_preflight_logscan.py --output <dir>
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import math
import sys
import textwrap
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load(name: str):
    return load_path(ROOT / "integration" / "openfast" / f"{name}.py", name)


def load_path(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    # registered first: its dataclasses look their module up while being defined
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def write_case(folder: Path, seastate: dict[str, str], deck_extra: str = "", waterkin: str = "0") -> Path:
    folder.mkdir(parents=True, exist_ok=True)
    base = {
        "WtrDpth": "200", "MSL2SWL": "0", "X_HalfWidth": "900", "Y_HalfWidth": "900", "Z_Depth": '"default"',
        "NX": "37", "NY": "2", "NZ": "11", "WaveMod": "2", "WaveStMod": "0", "WvCrntMod": "0",
        "WaveTMax": "200", "WaveDT": "0.2", "WaveHs": "6", "WaveTp": "12", "WavePkShp": "DEFAULT",
        "WvLowCOff": "0.3", "WvHiCOff": "1.57", "WaveDir": "0", "WaveDirMod": "0", "WaveDirRange": "0",
        "WvDiffQTF": "FALSE", "WvSumQTF": "FALSE", "CurrMod": "0", "MCFD": "0",
    }
    base.update(seastate)
    (folder / "SeaState.dat").write_text(
        "SeaState\n" + "".join(f"{v:>12}   {k}   - x\n" for k, v in base.items()), encoding="ascii"
    )
    (folder / "HydroDyn.dat").write_text("HydroDyn\n             0   NJoints   - x\n", encoding="ascii")
    (folder / "case.fst").write_text(
        '"SeaState.dat"  SeaStFile - x\n"HydroDyn.dat"  HydroFile - x\n"deck.dat"  MooringFile - x\n'
        "200  WtrDpth - x\n",
        encoding="ascii",
    )
    deck = textwrap.dedent(
        f"""\
        --------------------- CableDyn Input File -----------------
        title
        --------------------- POINTS -------------------------------
        ID Type X Y Z
        (-) (-) (m) (m) (m)
        1 Coupled -58 0 -14
        2 Fixed -837.6 0 -200
        3 Coupled 29 50.2 -14
        4 Fixed 418.8 725.4 -200
        --------------------- LINES --------------------------------
        ID NodeA NodeB Outputs
        (-) (-) (-) (-)
        1 1 2 -
        2 3 4 -
        --------------------- OPTIONS ------------------------------
        0.025 dtM
        {waterkin} WaterKin
        {deck_extra}
        --------------------- OUTPUTS ------------------------------
        END
        """
    )
    (folder / "deck.dat").write_text(deck, encoding="ascii")
    return folder / "case.fst"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    pre = load("cabledyn_preflight")
    scan = load("cabledyn_logscan")
    out = args.output
    failures = []

    def check(ok: bool, what: str) -> None:
        if not ok:
            failures.append(what)

    check(pre.main([str(write_case(out / "aligned", {})), "--margin", "0"]) == 0, "aligned NY = 2 passes")
    check(pre.main([str(write_case(out / "oblique", {"WaveDir": "30"})), "--margin", "0"]) == 1,
          "NY = 2 under 30 deg stops")
    check(pre.main([str(write_case(out / "oblique_warn", {"WaveDir": "30"}, "warn waveGridCheck")),
                    "--margin", "0"]) == 0, "waveGridCheck warn turns it into a note")
    small = {"X_HalfWidth": "100", "Y_HalfWidth": "100", "Z_Depth": "40", "NX": "2", "NZ": "2"}
    check(pre.main([str(write_case(out / "small", small))]) == 1, "line ends outside a 100 m grid stop")
    report = out / "small_spectral.json"
    check(pre.main([str(write_case(out / "small_spectral", small, waterkin="SEASTATE_SPECTRAL")),
                    "--json", str(report)]) == 0, "the node-wise route needs no grid over the lines")
    data = json.loads(report.read_text(encoding="utf-8"))
    check(data["spectral_supported"] is True and data["route"] == "seastate_spectral", "spectral route reported")
    check(pre.main([str(write_case(out / "doppler", {"WvCrntMod": "1"}, waterkin="SEASTATE_SPECTRAL"))]) == 1,
          "the node-wise route refuses WvCrntMod 1")
    # stored memory: 73 x 3 x 11 points, 1000 + 1 steps, 7 values, the surface and its spectrum
    expected = 4 * ((73 * 3 * 11 * 7 + 73 * 3) * 1001 + 73 * 3 * 2 * 501)
    check(abs(pre.grid_memory(37, 2, 11, 1000, 0, False) - expected) < 1.0, "the stored-memory formula")
    phi = 2 * math.pi * 0.1
    check(abs(pre.kept_amplitude(10.0, 100.0) - (9 / 8 * math.cos(phi / 2) - 1 / 8 * math.cos(1.5 * phi))) < 1e-12,
          "the Catmull-Rom mid-cell amplitude")
    check(abs(pre.kept_amplitude(10.0, 100.0) - 0.99647) < 1e-4, "0.35 % lost at a tenth of the wavelength")
    check(pre.kept_amplitude(100.0, 40.9) == 0.0, "nothing kept beyond half a wavelength (aliased)")

    # log scanner
    log_dir = out / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    (log_dir / "a.CD.provenance.json").unlink(missing_ok=True)  # from an earlier run of this test
    message = (
        " FAST_Solution:CD_UpdateStates:sample_wavefield:check_wavefield_grid:CableDyn mooring module: 3 of the 31 "
        "CableDyn sampling nodes in the water lie outside the SeaState wave-kinematics grid at t = 4.175 s, "
        "where SeaState would give them the kinematics of the grid boundary, which are not physical there. "
        "By line: line 7, 3 nodes, deepest at (x, y, z) = (60.1, 0, -20) m, shallowest at (x, y, z) = "
        "(60.2, 0, -14.6) m. Farthest: x = 60.2 m (grid |x| <= X_HalfWidth = 60 m). Aborting OpenFAST."
    )
    (log_dir / "a.log").write_text("\n".join(textwrap.wrap(message, 100)) + "\n", encoding="utf-8")
    run = scan.scan(log_dir / "a.log")
    line = run["lines"].get(7, {})
    check(run["ended"] == "stopped" and line.get("outside_nodes") == 3 and line.get("outside_first_time") == 4.175,
          f"scanner reads the wrapped guard message: {run}")
    check(line.get("deepest") == "60.1, 0, -20" and line.get("shallowest") == "60.2, 0, -14.6",
          "scanner reads the deepest and shallowest node")
    record = {"status": "stopped", "lines": [{"id": 7, "out_of_grid": {"n_nodes_max": 5, "first_time": 4.175,
              "deepest_xyz": [60.1, 0.0, -25.0], "shallowest_xyz": [60.2, 0.0, -14.6]},
              "resolution_flags": [], "dropped_velocity_variance_max": None,
              "dropped_acceleration_variance_max": None}]}
    (log_dir / "a.CD.provenance.json").write_text(json.dumps(record), encoding="utf-8")
    run = scan.scan(log_dir / "a.log")
    check(run["lines"][7]["outside_nodes"] == 5 and run.get("record_status") == "stopped",
          "the provenance record beside the log is preferred")
    check(scan.main([str(log_dir)]) == 1, "the scanner exits 1 on a guard finding")
    farm_dir = out / "farm_logs"
    farm_dir.mkdir(parents=True, exist_ok=True)
    (farm_dir / "f.log").write_text(" CableDyn initialization completed.\n  FAST.Farm terminated normally.\n",
                                     encoding="utf-8")
    (farm_dir / "f.FarmCD.provenance.json").write_text(
        json.dumps({"status": "complete", "waves": {"route": "none"}, "lines": []}), encoding="utf-8")
    run = scan.scan(farm_dir / "f.log")
    check(run["ended"] == "normally" and run["route"] == "none" and run.get("record_status") == "complete",
          f"a FAST.Farm log and its record: {run}")
    check(scan.main([str(farm_dir)]) == 0, "the scanner exits 0 without a guard finding")
    # two runs in one folder: each log takes its own record, never the other's
    two_dir = out / "two_runs"
    two_dir.mkdir(parents=True, exist_ok=True)
    clean = " CableDyn initialization completed.\n OpenFAST terminated normally.\n"
    (two_dir / "A.log").write_text(clean, encoding="utf-8")
    (two_dir / "B.log").write_text(clean, encoding="utf-8")
    (two_dir / "A.CD.provenance.json").write_text(json.dumps(
        {"status": "complete", "lines": [{"id": 1, "out_of_grid": None, "resolution_flags": []}]}), encoding="utf-8")
    (two_dir / "B.CD.provenance.json").write_text(json.dumps(record), encoding="utf-8")
    run = scan.scan(two_dir / "A.log")
    check(run.get("record", "").endswith("A.CD.provenance.json") and "outside_nodes" not in run["lines"].get(1, {})
          and 7 not in run["lines"], f"a log takes the record of its own run: {run}")
    check(scan.main([str(two_dir / "A.log")]) == 0, "a clean run beside a stopped one exits 0")
    # one record and a log named after another root: not taken; a line entry without an id is skipped
    other_dir = out / "other_run"
    other_dir.mkdir(parents=True, exist_ok=True)
    (other_dir / "A.log").write_text(clean, encoding="utf-8")
    (other_dir / "B.log").write_text(clean, encoding="utf-8")
    (other_dir / "B.CD.provenance.json").write_text(json.dumps(
        {"status": "complete", "lines": [{"out_of_grid": None}, {"id": 2, "out_of_grid": None}]}), encoding="utf-8")
    check("record" not in scan.scan(other_dir / "A.log"), "another run's record is not taken")
    check(scan.scan(other_dir / "B.log").get("record_status") == "complete", "a line entry without an id is skipped")

    # SeaState's wave steps, quoted paths with spaces, malformed hull tables, refusals gated on waves
    check(pre.wave_steps(200.0, 0.2) == 1000 and pre.wave_steps(4200.0, 0.2) == 21000, "even products of small factors")
    check(pre.wave_steps(403.6, 0.2) == 2024, "NStepWave/2 = 1009 (prime) rounds up to 1012 = 4 x 11 x 23")
    check(pre.value_key('"my dir/SeaState.dat"   SeaStFile   - x') == ("my dir/SeaState.dat", "SeaStFile"),
          "a quoted path keeps its spaces")
    bad = write_case(out / "bad_hull", {})
    (bad.parent / "HydroDyn.dat").write_text("HydroDyn\n 2   NJoints   - x\nh\n(-)\n 1  0.0  0.0\n", encoding="ascii")
    check(pre.main([str(bad)]) == 2, "a malformed joint table is a named input error (exit 2)")
    report = out / "still_qtf.json"
    check(pre.main([str(write_case(out / "still_qtf", {"WaveMod": "0", "WvDiffQTF": "TRUE"},
                                   waterkin="SEASTATE_SPECTRAL")), "--json", str(report)]) == 0,
          "second-order flags without waves are not refused")

    # waveGridCheck warn lets line ends outside the grid run, as CableDyn does
    report = out / "small_warn.json"
    check(pre.main([str(write_case(out / "small_warn", small, "warn waveGridCheck")), "--json", str(report)]) == 0,
          "waveGridCheck warn turns line ends outside the grid into a note")
    data = json.loads(report.read_text(encoding="utf-8"))
    check(not data["stops"] and any("outside the SeaState grid" in n for n in data["notes"]),
          "the coverage finding is kept as a note")
    # the hull-only grid resolves the shallowest wetted joint (one above the water counts as the surface)
    hull = write_case(out / "hull_depths", {}, waterkin="SEASTATE_SPECTRAL")
    (hull.parent / "HydroDyn.dat").write_text(
        "HydroDyn\n 3   NJoints   - x\nh\n(-)\n 1  0.0  0.0  -50.0\n 2  0.0  0.0  -5.0\n 3  0.0  0.0  10.0\n",
        encoding="ascii")
    report = out / "hull_depths.json"
    check(pre.main([str(hull), "--json", str(report), "--margin", "0"]) == 0, "the hull-depth case runs")
    data = json.loads(report.read_text(encoding="utf-8"))
    grid, surface = data["hull_only_grid"], data["shortest_wavelength_m"]
    check(grid["NZ"] == max(2, math.ceil(grid["Z_Depth"] / (surface / 10.0)) + 1),
          "the hull-only grid is spaced for the surface wavelength, not the deepest joint's")

    # a guard finding that names no deck line (a rod outside the grid) still flags the run
    rod_dir = out / "rod_logs"
    rod_dir.mkdir(parents=True, exist_ok=True)
    rod = message.replace("line 7, 3 nodes", "rod 2, 3 nodes").replace(" Aborting OpenFAST.", "")
    (rod_dir / "r.log").write_text("\n".join(textwrap.wrap(rod, 100)) + "\n  OpenFAST terminated normally.\n",
                                   encoding="utf-8")
    check(scan.scan(rod_dir / "r.log")["lines"] == {}, "a rod is not a deck line")
    check(scan.main([str(rod_dir)]) == 1, "a run-level guard finding sets the exit status")

    # a signed value is read (a separator line is not), and both spellings of the guard option count
    check(pre.value_key("       -30   WaveDir   - x") == ("-30", "WaveDir"), "a negative value is read")
    check(pre.value_key("---------------------- SEA STATE ---") is None, "a separator line is skipped")
    check(pre.main([str(write_case(out / "oblique_neg", {"WaveDir": "-30"})), "--margin", "0"]) == 1,
          "NY = 2 under -30 deg stops")
    check(pre.main([str(write_case(out / "small_warn_alias", small, "warn wave_grid_check"))]) == 0,
          "warn wave_grid_check is the same option")
    # the converged-grid script's warn row replaces the deck's own guard setting
    conv = load_path(ROOT / "validation" / "scripts" / "openfast_wavekin_converged.py", "openfast_wavekin_converged")
    deck_path = out / "guard_deck.dat"
    deck_path.write_text("x\n0.025 dtM\nSEASTATE WaterKin\nerror waveGridCheck\nerror  wave_grid_check\n",
                         encoding="latin-1")
    conv.set_waterkin(deck_path, "SEASTATE_GRID", "warn      waveGridCheck\n")
    guard_rows = [r for r in deck_path.read_text(encoding="latin-1").splitlines() if "grid_check" in r.lower()
                  or "gridcheck" in r.lower()]
    check(guard_rows == ["warn      waveGridCheck"], f"one guard row, warn: {guard_rows}")

    # an indented dtM row still takes the options, and a deck without one is a named error
    deck_path.write_text("x\n   0.025   dtM\n", encoding="latin-1")
    conv.set_waterkin(deck_path, "SEASTATE_SPECTRAL", "")
    check("SEASTATE_SPECTRAL      WaterKin" in deck_path.read_text(encoding="latin-1"),
          "the WaterKin row is added after an indented dtM")
    deck_path.write_text("x\n", encoding="latin-1")
    try:
        conv.set_waterkin(deck_path, "SEASTATE_SPECTRAL", "")
        check(False, "a deck without dtM is refused")
    except SystemExit:
        pass
    # stock MoorDyn seven-column LINES rows are checked like CableDyn's own
    stock = write_case(out / "stock_lines", small)
    deck_text = (stock.parent / "deck.dat").read_text(encoding="ascii")
    deck_text = deck_text.replace("1 1 2 -\n", "1 main 1 2 850 50 -\n").replace("2 3 4 -\n", "2 main 3 4 850 50 -\n")
    (stock.parent / "deck.dat").write_text(deck_text, encoding="ascii")
    report = out / "stock_lines.json"
    pre.main([str(stock), "--json", str(report)])
    stock_lines = json.loads(report.read_text(encoding="utf-8"))["lines"]
    check(len(stock_lines) == 2 and all(entry["outside_axes"] for entry in stock_lines),
          f"seven-column LINES rows are read and checked: {stock_lines}")

    # still water without current reads no grid: a shallow Z_Depth is no finding (CableDyn skips it)
    shallow = {"Z_Depth": "40", "NZ": "2"}
    check(pre.main([str(write_case(out / "still_shallow", {"WaveMod": "0", **shallow})), "--margin", "0"]) == 0,
          "still water with a shallow grid passes")
    check(pre.main([str(write_case(out / "current_shallow", {"WaveMod": "0", "CurrMod": "1", **shallow})),
                    "--margin", "0"]) == 1, "a shallow grid under SeaState's current stops")

    if failures:
        print("FAIL: " + "; ".join(failures))
        return 1
    print("PASS: pre-flight checker and log scanner")
    return 0


if __name__ == "__main__":
    sys.exit(main())
