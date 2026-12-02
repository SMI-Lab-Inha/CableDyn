#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Scan OpenFAST logs of coupled CableDyn runs for the wave route and the wave-grid guard.

For every log (files, or folders searched for *.log; standard library only) it reports the wave
route the run took (SeaState grid or WaterKin SEASTATE_SPECTRAL), whether the run ended normally or
stopped, and, per line, the guard's findings: nodes outside the SeaState grid (count, time, deepest
and shallowest node) and the NX or NY = 2 resolution stop or warning. The provenance record of the
same run is read too and preferred for the per-line findings (under waveGridCheck warn the log shows
only the first warning, the record the whole run): <stem>.CD.provenance.json (or .FarmCD.) for a
log named after the run's root, else the only record in the log's folder unless another log there
is named after its root.

usage: cabledyn_logscan.py <log or folder>... [--csv out.csv]
exit code: 0 when no run has a guard finding, 1 when one has, 2 when no log could be read (a missing
or unreadable path is reported and skipped).
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from pathlib import Path

OUTSIDE = re.compile(
    r"CableDyn mooring module: (\d+) of the (\d+) CableDyn sampling nodes in the water lie outside the "
    r"SeaState wave-kinematics grid at t = ([0-9.Ee+-]+) s"
)
RESOLUTION = re.compile(r"the SeaState wave-kinematics grid has (N[XY] = 2 .*?) under (.*?), which vary")
BY_LINE = re.compile(
    r"line (\d+), (\d+) nodes?, (?:deepest at|at) \(x, y, z\) = \(([^)]*)\) m"
    r"(?:, shallowest at \(x, y, z\) = \(([^)]*)\) m)?"
)
SECTION_END = re.compile(r"(?: Farthest:| A grid with| In the SeaState| To run on| \(OPTIONS)")


def flat(text: str) -> str:
    """The log as one line: OpenFAST wraps its messages at about 100 columns."""
    return " ".join(text.split())


def scan(path: Path) -> dict[str, object]:
    text = flat(path.read_text(encoding="utf-8", errors="replace"))
    run: dict[str, object] = {"log": str(path), "lines": {}}
    if "SEASTATE_SPECTRAL, waveKinTol" in text:
        run["route"] = "seastate_spectral"
    elif "interpolated on the SeaState grid" in text:
        run["route"] = "seastate_grid"
    else:
        run["route"] = "unknown"
    # OpenFAST and FAST.Farm end their logs alike
    ended = re.search(r"(?:OpenFAST|FAST\.Farm) terminated normally|Aborting (?:OpenFAST|FAST\.Farm)", text)
    if ended is None:
        run["ended"] = "unknown"
    else:
        run["ended"] = "stopped" if ended.group(0).startswith("Aborting") else "normally"
    lines: dict[int, dict[str, object]] = {}
    for kind, pattern in (("outside", OUTSIDE), ("resolution", RESOLUTION)):
        for match in pattern.finditer(text):
            tail = text[match.end():]
            cut = SECTION_END.search(tail)
            section = tail[: cut.start()] if cut else tail[:4000]
            if kind == "outside":
                run.setdefault("first_outside_time", float(match.group(3)))
            else:
                run["resolution"] = f"{match.group(1)} under {match.group(2)}"
            for entry in BY_LINE.finditer(section):
                line = lines.setdefault(int(entry.group(1)), {})
                if kind == "outside":
                    line.setdefault("outside_first_time", float(match.group(3)))
                    line["outside_nodes"] = max(int(entry.group(2)), int(line.get("outside_nodes", 0)))
                    line.setdefault("deepest", entry.group(3))
                    line.setdefault("shallowest", entry.group(4) or entry.group(3))
                else:
                    line["resolution"] = "grid_coarse_across_waves"
    # the provenance record of this run, when it left one beside its log
    record_path = record_for(path)
    record = None
    if record_path is not None:
        try:
            record = json.loads(record_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            record = None
    if isinstance(record, dict):
        run["record"] = str(record_path)
        run["record_status"] = record.get("status")
        waves = record.get("waves") or {}
        if run["route"] == "unknown" and waves.get("route"):
            # a restarted run does not repeat the route line of its initialisation
            run["route"] = waves["route"]
        entries = record.get("lines")
        for entry in entries if isinstance(entries, list) else []:
            if not isinstance(entry, dict):
                continue
            try:
                lid = int(entry["id"])
            except (KeyError, TypeError, ValueError):
                continue  # a line entry without a usable id
            line = lines.setdefault(lid, {})
            oog = entry.get("out_of_grid")
            if isinstance(oog, dict):
                line["outside_nodes"] = oog.get("n_nodes_max")
                line["outside_first_time"] = oog.get("first_time")
                line["deepest"] = xyz_text(oog.get("deepest_xyz"))
                line["shallowest"] = xyz_text(oog.get("shallowest_xyz"))
                if isinstance(oog.get("weighted_velocity_ratio_max"), (int, float)):
                    line["velocity_ratio"] = oog["weighted_velocity_ratio_max"]
            flags = entry.get("resolution_flags")
            if isinstance(flags, list) and flags:
                line["resolution"] = ",".join(str(f) for f in flags)
            if all(isinstance(entry.get(k), (int, float)) for k in (
                    "dropped_velocity_variance_max", "dropped_acceleration_variance_max")):
                line["dropped_vel_var"] = entry["dropped_velocity_variance_max"]
                line["dropped_acc_var"] = entry["dropped_acceleration_variance_max"]
    run["lines"] = lines
    return run


def xyz_text(values: object) -> str:
    """A position of the record as text (a null coordinate, a non-finite one, as null)."""
    if not isinstance(values, list):
        return ""
    return ", ".join(f"{v:g}" if isinstance(v, (int, float)) else "null" for v in values)


RECORD_SUFFIXES = (".CD.provenance.json", ".FarmCD.provenance.json")


def record_for(log: Path) -> Path | None:
    """The provenance record of the run a log belongs to: <stem>.CD.provenance.json (or
    .FarmCD.) when the log is named after the run's root; else the only record in the folder,
    unless another log there is named after its root (that record is that log's). None when
    neither holds: a log of another run never takes a record."""
    for suffix in RECORD_SUFFIXES:
        named = log.with_name(log.stem + suffix)
        if named.is_file():
            return named
    records = [p for suffix in RECORD_SUFFIXES for p in sorted(log.parent.glob("*" + suffix))]
    if len(records) != 1:
        return None
    root = records[0].name
    for suffix in RECORD_SUFFIXES:
        if root.endswith(suffix):
            root = root[: -len(suffix)]
    if any(other.stem == root for other in log.parent.glob("*.log")):
        return None
    return records[0]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("paths", nargs="+", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args(argv)
    logs: list[Path] = []
    for p in args.paths:
        if p.is_dir():
            logs.extend(sorted(p.rglob("*.log")))
        elif p.is_file():
            logs.append(p)
        else:
            print(f"{p}: no such log or folder")
    runs = []
    for log in logs:
        try:
            runs.append(scan(log))
        except OSError as error:
            print(f"{log}: cannot be read ({error})")
    if not runs:
        # exit 1 means a guard finding; nothing read is an input error
        print("no log could be read")
        return 2
    flagged = 0
    rows = []
    for run in runs:
        lines = run["lines"]
        assert isinstance(lines, dict)
        # a run-level finding counts on its own: the guard also names rods, bodies and points
        # outside the grid, which are not deck lines
        run_level = "first_outside_time" in run or "resolution" in run
        bad = run_level or any("outside_nodes" in v or "resolution" in v for v in lines.values())
        flagged += bad
        print(f"{run['log']}: route {run['route']}, ended {run['ended']}"
              + (f", record {run.get('record_status')}" if "record" in run else "")
              + (": guard findings" if bad else ": no guard finding"))
        if "first_outside_time" in run:
            print(f"  run: nodes outside the grid from t = {run['first_outside_time']} s")
        if "resolution" in run:
            print(f"  run: {run['resolution']}")
        if run_level:
            rows.append({"log": run["log"], "route": run["route"], "ended": run["ended"], "line": "",
                         "outside_first_time": run.get("first_outside_time"),
                         "resolution": run.get("resolution")})
        for lid in sorted(lines):
            v = lines[lid]
            parts = []
            if "outside_nodes" in v:
                parts.append(f"{v['outside_nodes']} nodes outside the grid from t = {v['outside_first_time']} s, "
                             f"deepest ({v['deepest']}), shallowest ({v['shallowest']})"
                             + (f", weighted velocity ratio {v['velocity_ratio']:.3g}" if "velocity_ratio" in v else ""))
            if "resolution" in v:
                parts.append(str(v["resolution"]))
            if "dropped_acc_var" in v:
                parts.append(f"drops at most {v['dropped_vel_var']:.2e} / {v['dropped_acc_var']:.2e} of the "
                             "velocity / acceleration variance")
            if parts:
                print(f"  line {lid}: " + "; ".join(parts))
            rows.append({"log": run["log"], "route": run["route"], "ended": run["ended"], "line": lid, **v})
    if args.csv:
        keys = ["log", "route", "ended", "line", "outside_nodes", "outside_first_time", "deepest", "shallowest",
                "velocity_ratio", "resolution", "dropped_vel_var", "dropped_acc_var"]
        with args.csv.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=keys, extrasaction="ignore")
            writer.writeheader()
            writer.writerows(rows)
    return 1 if flagged else 0


if __name__ == "__main__":
    sys.exit(main())
