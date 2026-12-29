#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""The OpenFAST pre-flight checker and log scanner (integration/openfast), on synthetic cases.

* pre-flight: a grid that covers the lines with NY = 2 under waves along x passes; the same grid
  under waves at 30 deg stops (NY = 2 across the sea) unless the deck sets waveGridCheck warn; a
  grid of 100 m half-widths stops on the line ends outside it, but not on the node-wise route;
  the node-wise route refuses WvCrntMod 1; the stored memory follows the documented formula and the
  Catmull-Rom amplitude midway between grid points is 9/8 cos(phi/2) - 1/8 cos(3 phi/2);
  DLL_DT and OLAF's DTfvw stop the run unless they are whole multiples of DT when OpenFAST may
  repeat a step (NumCrctn > 0 or ModCoupling 3), and a file that is missing is a note;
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
import shutil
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


DEFAULT_POINTS = ("1 Coupled -58 0 -14", "2 Fixed -837.6 0 -200", "3 Coupled 29 50.2 -14", "4 Fixed 418.8 725.4 -200")
# every line end above the still-water level
DRY_POINTS = ("1 Coupled -58 0 14", "2 Fixed -837.6 0 5", "3 Coupled 29 50.2 14", "4 Fixed 418.8 725.4 5")


def write_case(folder: Path, seastate: dict[str, str], deck_extra: str = "", waterkin: str = "0",
               points: tuple[str, ...] = DEFAULT_POINTS) -> Path:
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
        POINT_ROWS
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
    deck = deck.replace("POINT_ROWS", "\n".join(points))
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
    # CableDyn checks the resolution only when a line node samples the water: with every line end
    # above it the checker notes the coarse axis rather than stopping
    dry = out / "oblique_dry.json"
    check(pre.main([str(write_case(out / "oblique_dry", {"WaveDir": "30"}, points=DRY_POINTS)), "--margin", "0",
                    "--json", str(dry)]) == 0, "NY = 2 under 30 deg with every line end dry is a note")
    check(any("above the still-water level" in n for n in json.loads(dry.read_text(encoding="utf-8"))["notes"]),
          "the dry-ends note is reported")
    small = {"X_HalfWidth": "100", "Y_HalfWidth": "100", "Z_Depth": "40", "NX": "2", "NZ": "2"}
    check(pre.main([str(write_case(out / "small", small))]) == 1, "line ends outside a 100 m grid stop")
    report = out / "small_spectral.json"
    check(pre.main([str(write_case(out / "small_spectral", small, waterkin="SEASTATE_SPECTRAL")),
                    "--json", str(report)]) == 0, "the node-wise route needs no grid over the lines")
    data = json.loads(report.read_text(encoding="utf-8"))
    check(data["spectral_supported"] is True and data["route"] == "seastate_spectral", "spectral route reported")
    doppler = write_case(out / "doppler", {"WvCrntMod": "1", "CurrMod": "1"}, waterkin="SEASTATE_SPECTRAL")
    check(pre.main([str(doppler)]) == 1, "the node-wise route refuses WvCrntMod 1 with a current")
    # stored memory: 73 x 3 x 11 points, 1000 + 1 steps, 7 values, the surface and its spectrum
    expected = 4 * ((73 * 3 * 11 * 7 + 73 * 3) * 1001 + 73 * 3 * 2 * 501)
    check(abs(pre.grid_memory(37, 2, 11, 1000, 0, False) - expected) < 1.0, "the stored-memory formula")
    phi = 2 * math.pi * 0.1
    check(abs(pre.kept_amplitude(10.0, 100.0) - (9 / 8 * math.cos(phi / 2) - 1 / 8 * math.cos(1.5 * phi))) < 1e-12,
          "the Catmull-Rom mid-cell amplitude")
    check(abs(pre.kept_amplitude(10.0, 100.0) - 0.99647) < 1e-4, "0.35 % lost at a tenth of the wavelength")
    check(pre.kept_amplitude(100.0, 40.9) == 0.0, "nothing kept beyond half a wavelength (aliased)")

    # OpenFAST 5.0.1 may repeat a step with NumCrctn > 0 or ModCoupling 3: DLL_DT and DTfvw
    # must then be whole multiples of DT
    def repeats(name: str, servo: str | None = None, olaf: str | None = None, coupling: str = "3",
                crctn: str = "0") -> tuple[int, dict]:
        """The exit code and report of a case with DT 0.025 s; servo: the rows of its ServoDyn file,
        olaf: its DTfvw."""
        case = write_case(out / f"repeat_{name}", {})
        rows = ["0.025  DT - x", f"{coupling}  ModCoupling - x", f"{crctn}  NumCrctn - x"]
        for stale in ("ServoDyn.dat", "AeroDyn.dat", "OLAF.dat"):
            (case.parent / stale).unlink(missing_ok=True)
        if servo is not None:
            rows += ["1  CompServo - x", '"ServoDyn.dat"  ServoFile - x']
            if servo:
                (case.parent / "ServoDyn.dat").write_text("ServoDyn\n" + servo, encoding="ascii")
        if olaf is not None:
            rows += ["2  CompAero - x", '"AeroDyn.dat"  AeroFile - x']
            (case.parent / "AeroDyn.dat").write_text(
                'AeroDyn\n"default"  DTAero - x\n3  Wake_Mod - x\n"OLAF.dat"  OLAFInputFileName - x\n',
                encoding="ascii")
            (case.parent / "OLAF.dat").write_text(
                f"--- OLAF\nfree wake\n--- GENERAL OPTIONS\n5  IntMethod - x\n{olaf}  DTfvw - x\n",
                encoding="ascii")
        case.write_text(case.read_text(encoding="ascii") + "\n".join(rows) + "\n", encoding="ascii")
        report = case.parent / "report.json"
        code = pre.main([str(case), "--margin", "0", "--json", str(report)])
        return code, json.loads(report.read_text(encoding="utf-8"))

    dll = "{dt}  DT - x\n5  PCMode - x\n{dll_dt}  DLL_DT - x\n"
    default = dll.format(dt='"default"', dll_dt='"default"')
    finer = dll.format(dt="0.0125", dll_dt="0.0125")
    check(repeats("dll_default", default)[0] == 0, "DLL_DT default passes")
    check(repeats("dll_multiple", dll.format(dt="0.0125", dll_dt="0.05"))[0] == 0, "DLL_DT = 2 DT passes")
    code, data = repeats("dll_finer", finer)
    check(code == 1 and any("DLL_DT" in stop for stop in data["stops"]), "DLL_DT = DT/2 stops with ModCoupling 3")
    check(repeats("dll_1p5", dll.format(dt="0.0125", dll_dt="0.0375"))[0] == 1, "DLL_DT = 1.5 DT stops")
    check(repeats("dll_loose", finer, coupling="1")[0] == 0, "a step that is not repeated takes any DLL_DT")
    check(repeats("dll_corrected", finer, coupling="1", crctn="1")[0] == 1, "NumCrctn 1 stops on DLL_DT = DT/2")
    check(repeats("no_dll", finer.replace("5  PCMode", "3  PCMode"))[0] == 0, "without the DLL its interval is unused")
    code, data = repeats("no_servo_file", "")
    check(code == 0 and any("ServoDyn" in note for note in data["notes"]), "a missing ServoDyn file is a note")
    check(repeats("olaf_default", olaf='"default"')[0] == 0, "DTfvw default passes")
    check(repeats("olaf_multiple", olaf="0.1")[0] == 0, "DTfvw = 4 DT passes")
    code, data = repeats("olaf_1p2", olaf="0.03")
    check(code == 1 and any("DTfvw" in stop for stop in data["stops"]), "DTfvw = 1.2 DT stops")

    # the shortest wavelength is judged on the band SeaState keeps, WvLowCOff to WvHiCOff
    band = {"WaveMod": "2", "WaveHs": "6", "WaveTp": "12", "WavePkShp": "DEFAULT", "WvLowCOff": "0", "WvHiCOff": "6.28"}
    full = pre.shortest_wavelength(band, 200.0, 0.0)
    band["WvLowCOff"] = "2"
    cut = pre.shortest_wavelength(band, 200.0, 0.0)
    check(full is not None and abs(full - 22.8) < 0.1 and cut is not None and abs(cut - 2.44) < 0.01,
          f"a low cut above the peak judges the kept band (22.8 m whole, 2.44 m from 2 rad/s): {full}, {cut}")
    band["WvLowCOff"] = "7"
    check(pre.shortest_wavelength(band, 200.0, 0.0) is None, "a band that keeps nothing has no shortest wavelength")
    comps = [(0.5, 3.0, 0.0), (3.0, 1.0, 0.0)]
    user = {"WaveMod": "7", "WvLowCOff": "0", "WvHiCOff": "6.28"}
    both = pre.shortest_wavelength(user, 200.0, 0.0, comps)
    user["WvHiCOff"] = "2"
    below = pre.shortest_wavelength(user, 200.0, 0.0, comps)
    check(both is not None and below is not None and both < 7.0 and below > 200.0,
          f"user components above WvHiCOff are not judged: {both}, {below}")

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
    deck_path.write_text("x\n--- OPTIONS ---\n0.025 dtM\nSEASTATE WaterKin\nerror waveGridCheck\n"
                         "error  wave_grid_check\n", encoding="latin-1")
    conv.set_waterkin(deck_path, "SEASTATE_GRID", "warn      waveGridCheck\n")
    guard_rows = [r for r in deck_path.read_text(encoding="latin-1").splitlines() if "grid_check" in r.lower()
                  or "gridcheck" in r.lower()]
    check(guard_rows == ["warn      waveGridCheck"], f"one guard row, warn: {guard_rows}")

    # a cable submerged below the waves (every node under z_cut, no hull joint) still gets a grid:
    # the margin about the origin, at least one spacing, with every node outside it
    deep = write_case(out / "deep_size", {"WtrDpth": "1000", "Z_Depth": '"default"'})
    wavekin = deep.parent / "deep.CD.wavekin.out"
    wavekin.write_text("Object\tNode\tX\tY\tZ\tKept\nLine1\t1\t-300\t0\t-900\t1\nLine1\t2\t-310\t5\t-920\t1\n",
                       encoding="utf-8")
    grid_json = deep.parent / "deep_grid.json"
    rc = conv.main(["size", "--fst", str(deep), "--wavekin", str(wavekin), "--margin", "20",
                    "--json", str(grid_json)])
    deep_grid = json.loads(grid_json.read_text(encoding="utf-8"))["seastate"] if rc == 0 else {}
    check(rc == 0 and float(deep_grid.get("X_HalfWidth", 0)) >= 20.0 and float(deep_grid.get("Y_HalfWidth", 0)) >= 20.0
          and int(deep_grid.get("NX", 0)) >= 2, f"a grid for a cable below the waves: {deep_grid}")
    # its two-point x axis lies along the waves (WaveDir 0), so the halving check refines it; y lies
    # across a long-crested sea and keeps its two points
    deep_halved = json.loads(grid_json.read_text(encoding="utf-8"))["halved"] if rc == 0 else {}
    check(deep_grid.get("NX") == "2" and deep_halved.get("NX") == "3" and deep_halved.get("NY") == deep_grid.get("NY"),
          f"a two-point axis along the waves is halved: {deep_grid} -> {deep_halved}")
    # the same sea with a CurrMod 1 current: the current varies down to the seabed, so the grid
    # keeps the whole depth (not z_cut) and the halving check refines its levels too
    deep_cur = write_case(out / "deep_current", {"WtrDpth": "1000", "Z_Depth": '"default"', "CurrMod": "1",
                                                  "CurrSSV0": "1", "CurrSSDir": "0", "CurrNSRef": "20",
                                                  "CurrNSV0": "0", "CurrNSDir": "0", "CurrDIV": "0", "CurrDIDir": "0"})
    (deep_cur.parent / "deep.CD.wavekin.out").write_text(wavekin.read_text(encoding="utf-8"), encoding="utf-8")
    cur_json = deep_cur.parent / "deep_grid.json"
    rc = conv.main(["size", "--fst", str(deep_cur), "--wavekin", str(deep_cur.parent / "deep.CD.wavekin.out"),
                    "--margin", "20", "--json", str(cur_json)])
    cur_out = json.loads(cur_json.read_text(encoding="utf-8")) if rc == 0 else {"seastate": {}, "halved": {}}
    check(rc == 0 and cur_out["seastate"].get("Z_Depth") == '"default"'
          and int(cur_out["halved"].get("NZ", 0)) == 2 * int(cur_out["seastate"].get("NZ", 0)) - 1,
          f"with a current the grid keeps the whole depth and halves z: {cur_out}")
    # a near-surface current only (zero below CurrNSRef) and a depth-independent one need no full
    # depth: the grid stops at z_cut (326 m here), or at CurrNSRef when that lies deeper, and z is
    # not halved by default
    for ns_ref, div, expect in (("20", "0", "326"), ("500", "0", "500"), ("20", "0.5", "326")):
        near = write_case(out / f"near_current_{ns_ref}_{div}",
                          {"WtrDpth": "1000", "Z_Depth": '"default"', "CurrMod": "1", "CurrSSV0": "0",
                           "CurrSSDir": "0", "CurrNSRef": ns_ref, "CurrNSV0": "0.08", "CurrNSDir": "0",
                           "CurrDIV": div, "CurrDIDir": "0"})
        (near.parent / "deep.CD.wavekin.out").write_text(wavekin.read_text(encoding="utf-8"), encoding="utf-8")
        near_json = near.parent / "deep_grid.json"
        rc = conv.main(["size", "--fst", str(near), "--wavekin", str(near.parent / "deep.CD.wavekin.out"),
                        "--margin", "20", "--json", str(near_json)])
        near_out = json.loads(near_json.read_text(encoding="utf-8")) if rc == 0 else {"seastate": {}, "halved": {}}
        check(rc == 0 and near_out["seastate"].get("Z_Depth") == expect
              and near_out["halved"].get("NZ") == near_out["seastate"].get("NZ"),
              f"near-surface current (CurrNSRef {ns_ref}, CurrDIV {div}): Z_Depth {expect}, z not halved: {near_out}")

    # a hull joint shallower than every node sets the spacing: the grid serves the hull too
    hull_size = write_case(out / "hull_size", {})
    hull_kin = hull_size.parent / "hull.CD.wavekin.out"
    hull_kin.write_text("Object\tNode\tX\tY\tZ\tKept\nLine1\t1\t-300\t0\t-100\t1\nLine1\t2\t-310\t5\t-120\t1\n",
                        encoding="utf-8")
    spacings = []
    for joints_table in ("             0   NJoints   - x\n", " 1   NJoints   - x\nh\n(-)\n 1  0.0  0.0  -5.0\n"):
        (hull_size.parent / "HydroDyn.dat").write_text("HydroDyn\n" + joints_table, encoding="ascii")
        hull_json = hull_size.parent / "hull_grid.json"
        rc_hull = conv.main(["size", "--fst", str(hull_size), "--wavekin", str(hull_kin), "--json", str(hull_json)])
        spacings.append(json.loads(hull_json.read_text(encoding="utf-8"))["spacing_m"] if rc_hull == 0 else math.nan)
    check(spacings[1] < 0.5 * spacings[0],
          f"a joint at -5 m spaces the grid finer than nodes at -100 m alone: {spacings}")
    # waves along y (WaveDir 90): by default the halving refines y, which they vary along, not the
    # uniform x; a --halve that refines nothing stops rather than compare a grid with itself
    rc_y = conv.main(["size", "--fst", str(hull_size), "--wavekin", str(hull_kin), "--wave-dir", "90",
                      "--json", str(hull_json)])
    y_out = json.loads(hull_json.read_text(encoding="utf-8")) if rc_y == 0 else {"seastate": {}, "halved": {}}
    check(rc_y == 0 and y_out["seastate"].get("NX") == "2" and y_out["halved"].get("NX") == "2"
          and int(y_out["halved"].get("NY", 0)) == 2 * int(y_out["seastate"].get("NY", 0)) - 1,
          f"waves along y: the default halving refines y: {y_out}")
    try:
        conv.main(["size", "--fst", str(hull_size), "--wavekin", str(hull_kin), "--wave-dir", "90", "--halve", "x"])
        check(False, "a halving along x alone under waves along y is refused")
    except SystemExit as stop:
        check("refines no axis" in str(stop), f"the refusal names the cause: {stop}")

    # an indented dtM row still takes the options, and a deck without one is a named error
    deck_path.write_text("x\n--- OPTIONS ---\n   0.025   dtM\n", encoding="latin-1")
    conv.set_waterkin(deck_path, "SEASTATE_SPECTRAL", "")
    check("SEASTATE_SPECTRAL      WaterKin" in deck_path.read_text(encoding="latin-1"),
          "the WaterKin row is added after an indented dtM")
    # a quoted WaterKin file name with a space is replaced whole
    deck_path.write_text('x\n--- OPTIONS ---\n0.025 dtM\n"water kin.dat"   WaterKin\n', encoding="latin-1")
    conv.set_waterkin(deck_path, "SEASTATE_GRID", "")
    rows = [pre.value_key(r) for r in deck_path.read_text(encoding="latin-1").splitlines()]
    check(("SEASTATE_GRID", "WaterKin") in rows and not any(r and "kin.dat" in r[0] for r in rows),
          f"a quoted WaterKin file name is replaced whole: {rows}")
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

    # --- the tools read cases as CableDyn and OpenFAST do (each check failed before its fix) ---
    def runs(case: Path, *extra: str) -> tuple[int, dict]:
        report = case.parent / "report.json"
        report.unlink(missing_ok=True)
        code = pre.main([str(case), "--json", str(report), *extra])
        return code, json.loads(report.read_text(encoding="utf-8")) if report.exists() else {}

    def waterkin_file(folder: Path, wavekinmod: str, currentmod: str) -> None:
        rows = ["MoorDyn v2 water kinematics", "x", "--- waves ---", f"{wavekinmod}  WaveKinMod", '""  WaveKinFile',
                "0.25  dtWave", "0  WaveDir", "- x", "1", "- y", "1", "- z", "1", "--- current ---",
                f"{currentmod}  CurrentMod", "z ux uy", "(m) (m/s) (m/s)", "0 0.5 0", "-200 0 0"]
        (folder / "kin.dat").write_text("\n".join(rows) + "\n", encoding="ascii")

    def item_A() -> None:
        # A: a WaterKin file decides what the lines take; neither waves nor current: the grid is not read
        wk = write_case(out / "waterkin_file", small, waterkin="kin.dat")
        waterkin_file(wk.parent, "0", "1")
        code, data = runs(wk)
        check(code == 0 and not data["line_waves"] and not data["line_current"],
              f"a WaterKin file without SeaState waves or current: the lines read no grid ({code})")
        waterkin_file(wk.parent, "SEASTATE", "1")
        check(runs(wk)[0] == 1, "a WaterKin file taking SeaState's waves: the grid coverage counts")

    def item_B() -> None:
        # B: WaveMod 6 is judged from the supplied data, WaveMod 7 from its component directions
        ext = write_case(out / "external", {"WaveMod": "6", "WaveDir": "30", "WvKinFile": "ext", "NX": "2", "NY": "2",
                                            "X_HalfWidth": "900", "Y_HalfWidth": "900", "NZ": "2"})

        def external_data(folder: Path, along_y: bool) -> None:
            header = ["x"] * 13
            for ext_name in (".Vxi", ".Vyi", ".Vzi", ".Axi", ".Ayi", ".Azi"):
                rows = []
                for step in range(3):
                    for _ in range(2):          # z levels
                        for j in range(3):      # y points
                            base = math.cos(0.3 * step + (0.5 * j if along_y else 0.0))
                            rows.append(" ".join(f"{base + (0.0 if along_y else 0.2 * i):.6e}" for i in range(3)))
                (folder / f"ext{ext_name}").write_text("\n".join(header + rows) + "\n", encoding="ascii")

        external_data(ext.parent, along_y=False)
        code, data = runs(ext, "--margin", "0")
        check(code == 1 and any("NX" in s and "NY" not in s for s in data["stops"]),
              f"WaveMod 6 varying along x only: NX = 2 stops, NY = 2 does not, whatever WaveDir says ({data.get('stops')})")
        comp = write_case(out / "components", {"WaveMod": "7", "WaveDir": "30", "WvKinFile": "comp.txt"})
        (comp.parent / "comp.txt").write_text("omega H dir phase\n0.5 2.0 0.0 0.0\n0.7 1.0 0.0 30.0\n", encoding="ascii")
        check(runs(comp, "--margin", "0")[0] == 0, "WaveMod 7 components along x on NY = 2 pass, WaveDir ignored")
        (comp.parent / "comp.txt").write_text("omega H dir phase\n0.5 2.0 0.0 0.0\n0.7 1.0 45.0 30.0\n", encoding="ascii")
        check(runs(comp, "--margin", "0")[0] == 1, "WaveMod 7 with a component at 45 deg on NY = 2 stops")
        # a component SeaState removes (above WvHiCOff = 1.57 rad/s) does not count
        (comp.parent / "comp.txt").write_text("omega H dir phase\n0.5 2.0 0.0 0.0\n2.0 1.0 45.0 30.0\n", encoding="ascii")
        check(runs(comp, "--margin", "0")[0] == 0, "WaveMod 7: an oblique component above WvHiCOff does not stop NY = 2")
        # components at 0 and 180 deg are uniform in y, as CableDyn's check judges them (modulo 180)
        (comp.parent / "comp.txt").write_text("omega H dir phase\n0.5 2.0 0.0 0.0\n0.7 1.0 180.0 30.0\n", encoding="ascii")
        check(runs(comp, "--margin", "0")[0] == 0, "WaveMod 7: components at 0 and 180 deg pass NY = 2")
        # at 90 and 270 deg they are uniform in x: NX = 2 passes there, NY = 2 (along the waves) stops
        (comp.parent / "comp.txt").write_text("omega H dir phase\n0.5 2.0 90.0 0.0\n0.7 1.0 270.0 30.0\n", encoding="ascii")
        code, data = runs(comp, "--margin", "0")
        check(code == 1 and not any("NX" in s for s in data.get("stops", [])),
              f"WaveMod 7: components at 90 and 270 deg stop NY = 2 only, not NX: {data.get('stops')}")

    def item_1() -> None:
        # 1: MSL2SWL with SeaState waves stops CableDyn's initialisation
        check(runs(write_case(out / "msl", {"MSL2SWL": "1.5"}), "--margin", "0")[0] == 1, "MSL2SWL = 1.5 m stops")

    def item_3() -> None:
        # 3: spreading counts only for WaveMod 2, 3 or 4 and more than one direction
        spread = {"WaveDirMod": "1", "WaveDirRange": "60", "WaveNDir": "5"}
        check(runs(write_case(out / "spread_regular", {"WaveMod": "1", **spread}), "--margin", "0")[0] == 0,
              "WaveDirMod 1 on a regular wave (WaveMod 1) is not short-crested")
        check(runs(write_case(out / "spread_one", {**spread, "WaveNDir": "1"}), "--margin", "0")[0] == 0,
              "WaveDirMod 1 with one direction is not short-crested")
        check(runs(write_case(out / "spread", spread), "--margin", "0")[0] == 1, "a short-crested sea on NY = 2 stops")

    def item_4() -> None:
        # 4: WvCrntMod without a current is off in SeaState
        code, data = runs(write_case(out / "wvcrnt_still", {"WvCrntMod": "1"}, waterkin="SEASTATE_SPECTRAL"))
        check(code == 0 and data["spectral_supported"], "WvCrntMod 1 with CurrMod 0 is not refused")

    def item_5() -> None:
        # 5: Fortran spellings of a logical
        for spelling in (".TRUE.", ".T.", "t", "True"):
            code, data = runs(write_case(out / "qtf", {"WvDiffQTF": spelling}, waterkin="SEASTATE_SPECTRAL"))
            check("second-order kinematics" in data.get("spectral_refusals", []), f"WvDiffQTF {spelling} is true")

    def item_6() -> None:
        # 6: OpenFAST takes the name from either word, without regard to case, commas and semicolons separating
        for row in ("WaveDir 30", "30 wavedir", "30, WaveDir", "30;WAVEDIR"):
            case = write_case(out / "words", {})
            text = (case.parent / "SeaState.dat").read_text(encoding="ascii")
            (case.parent / "SeaState.dat").write_text(text.replace("           0   WaveDir   - x", row), encoding="ascii")
            check(runs(case, "--margin", "0")[0] == 1, f"'{row}' sets WaveDir 30 (NY = 2 stops)")

    def item_7() -> None:
        # 7: the two spellings of an option are one option, the last row winning
        check(runs(write_case(out / "alias_last", {"WaveDir": "30"}, "warn waveGridCheck\nerror wave_grid_check"),
                   "--margin", "0")[0] == 1, "error wave_grid_check after warn waveGridCheck: the guard stops")

    def item_8() -> None:
        # 8: CableDyn's section names and its header rule
        named = write_case(out / "section_names", small)
        text = (named.parent / "deck.dat").read_text(encoding="ascii")
        text = text.replace("--------------------- POINTS -------------------------------",
                            "------- CONNECTION PROPERTIES ------- # MoorDyn v1 name")
        text = text.replace("--------------------- LINES --------------------------------", "- - --- LINE PROPERTIES")
        (named.parent / "deck.dat").write_text(text, encoding="ascii")
        code, data = runs(named)
        check(code == 1 and len(data["lines"]) == 2 and all(e["outside_axes"] for e in data["lines"]),
              f"CONNECTION PROPERTIES and LINE PROPERTIES sections are read ({data.get('lines')})")

    def item_9() -> None:
        # 9: a Body<N> point is an offset from its body
        body = write_case(out / "body_point", {"X_HalfWidth": "300", "Y_HalfWidth": "300", "Z_Depth": "40",
                                               "NX": "2", "NZ": "2"})
        text = (body.parent / "deck.dat").read_text(encoding="ascii")
        text = text.replace("--------------------- POINTS", "--------------------- BODIES ---\nID Type X Y Z r p y M V\n"
                            "1 Coupled 500 0 0 0 0 0 1e6 0 0 0 0 0 0\n--------------------- POINTS")
        text = text.replace("1 Coupled -58 0 -14\n2 Fixed -837.6 0 -200\n", "1 Body1 0 0 -10\n2 Fixed -100 0 -30\n")
        text = text.replace("2 3 4 -\n", "")
        (body.parent / "deck.dat").write_text(text, encoding="ascii")
        code, data = runs(body, "--margin", "0")
        check(data.get("lines", [{}])[0].get("outside_axes") == ["x"],
              f"a Body1 point at 500 m lies outside a 300 m grid ({data.get('lines')})")

    def item_11() -> None:
        # 11: a missing log is reported, and no readable log is an input error
        check(scan.main([str(out / "no_such.log")]) == 2, "a missing log exits 2")

    def item_12() -> None:
        # 12: the converged-grid script edits the OPTIONS rows only, never a comment
        deck_path.write_text("--- OPTIONS ---\n# 0.1 dtM\n! SEASTATE WaterKin\n0.025 dtM\n--- OUTPUTS ---\n"
                             "SEASTATE WaterKin\n", encoding="latin-1")
        conv.set_waterkin(deck_path, "SEASTATE_SPECTRAL", "warn waveGridCheck\n")
        rows = deck_path.read_text(encoding="latin-1").splitlines()
        check(rows[1:3] == ["# 0.1 dtM", "! SEASTATE WaterKin"] and rows[3:6] == ["0.025 dtM",
              "SEASTATE_SPECTRAL      WaterKin", "warn waveGridCheck"] and rows[-1] == "SEASTATE WaterKin",
              f"comments and other sections are left alone: {rows}")

    def item_13() -> None:
        # 13: the module files resolve from the .fst folder and stay inside the copy
        nested = out / "nested_case"
        inner = write_case(nested / "run", {})
        (nested / "grid.json").write_text(json.dumps({"seastate": {"NX": "41"}, "halved": {"NX": "81"}}), encoding="utf-8")
        conv.prepare(argparse.Namespace(grid=nested / "grid.json", case_dir=nested, fst="run/case.fst",
                                        out=out / "nested_out", tmax=None))
        check("41   NX" in (out / "nested_out" / "reference" / "run" / "SeaState.dat").read_text(encoding="ascii"),
              "prepare edits the SeaState file next to the .fst")
        text = inner.read_text(encoding="ascii").replace('"SeaState.dat"', '"../../outside.dat"')
        inner.write_text(text, encoding="ascii")
        try:
            conv.prepare(argparse.Namespace(grid=nested / "grid.json", case_dir=nested, fst="run/case.fst",
                                            out=out / "nested_out", tmax=None))
            check(False, "a SeaState file outside the case is refused")
        except SystemExit:
            pass
        inner.write_text(text.replace('"../../outside.dat"', '"SeaState.dat"'), encoding="ascii")
        # an output folder that is the case, holds it or lies inside it is refused before anything is
        # deleted: a case folder named "reference" under --out, and --out inside the case
        named = out / "overlap" / "reference"
        if named.exists():
            shutil.rmtree(named)
        shutil.copytree(nested, named)
        for case_dir, out_dir, what in ((named, named.parent, "the case is an output folder"),
                                        (named, named / "sub", "the output lies inside the case")):
            try:
                conv.prepare(argparse.Namespace(grid=nested / "grid.json", case_dir=case_dir, fst="run/case.fst",
                                                out=out_dir, tmax=None))
                check(False, f"overlapping folders are refused: {what}")
            except SystemExit as stop:
                check("overlaps" in str(stop), f"the refusal names the overlap ({what}): {stop}")
            check((named / "run" / "case.fst").exists(), f"the case survives a refused prepare ({what})")

    def item_S() -> None:
        # own sweep: another mooring module is not checked; without SeaState nothing reads a grid;
        # an end above the still-water level carries no fluid load and the guard skips it
        other = write_case(out / "moordyn", small)
        other.write_text(other.read_text(encoding="ascii") + "3  CompMooring - x\n", encoding="ascii")
        check(pre.main([str(other)]) == 2, "CompMooring 3 is not a CableDyn case")
        still = write_case(out / "no_seastate", small)
        still.write_text(still.read_text(encoding="ascii") + "0  CompSeaSt - x\n", encoding="ascii")
        check(pre.main([str(still)]) == 0, "CompSeaSt 0: no grid is read")
        # nor the SeaState file, which a case without SeaState need not have
        unused = write_case(out / "no_seastate_file", small)
        unused.write_text(unused.read_text(encoding="ascii").replace('"SeaState.dat"', '"unused"')
                          + "0  CompSeaSt - x\n", encoding="ascii")
        check(pre.main([str(unused)]) == 0, "CompSeaSt 0: a SeaStFile that does not exist is not opened")
        dry = write_case(out / "dry_end", {"X_HalfWidth": "100", "Y_HalfWidth": "100"})
        text = (dry.parent / "deck.dat").read_text(encoding="ascii")
        text = text.replace("2 Fixed -837.6 0 -200\n", "2 Fixed -837.6 0 5\n").replace("2 3 4 -\n", "")
        (dry.parent / "deck.dat").write_text(text, encoding="ascii")
        check(runs(dry, "--margin", "0")[1].get("lines", [{}])[0].get("outside_axes") == [],
              "a line end above the still-water level is not checked against the grid")

    for tag, item in (("S", item_S), ("A", item_A), ("B", item_B), ("1", item_1), ("3", item_3), ("4", item_4), ("5", item_5),
                      ("6", item_6), ("7", item_7), ("8", item_8), ("9", item_9), ("11", item_11), ("12", item_12),
                      ("13", item_13)):
        try:
            item()
        except Exception as error:  # an item that raises fails, the others still run
            failures.append(f"item {tag} raised {type(error).__name__}: {error}")

    if failures:
        print("FAIL: " + "; ".join(failures))
        return 1
    print("PASS: pre-flight checker and log scanner")
    return 0


if __name__ == "__main__":
    sys.exit(main())
