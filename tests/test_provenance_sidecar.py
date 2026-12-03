#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""The standalone provenance record <root>.CD.provenance.json is valid JSON of schema 1.

Gate, on the driver's own output: a static deck without waves gives route "none" and its line ids;
the same deck with a JONSWAP waves row and a WaveSeed gives route "deck" with the row's height,
period and direction and the seed as a number; a deck that fails after parsing leaves the record
with status "stopped". Every key of schema "cabledyn.provenance/1" is present, unknown values are
null, and no temporary file is left.

usage: test_provenance_sidecar.py --exe <cabledyn> --output <dir>
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DECK = ROOT / "examples" / "chain_catenary_r3_100m.dat"
WAVE_KEYS = {
    "route", "wave_mod", "wave_seed", "wave_hs", "wave_tp", "wave_dir_deg", "wave_dir_mod",
    "n_components", "component_fingerprint", "wave_dt", "wave_tmax", "effective_water_depth",
    "wave_kin_tol", "source_file",
}
LINE_KEYS = {
    "id", "n_nodes", "out_of_grid", "resolution_flags", "dropped_velocity_variance_max",
    "dropped_acceleration_variance_max",
}


def run(exe: Path, deck: Path, root: Path) -> int:
    proc = subprocess.run([str(exe), str(deck), str(root)], capture_output=True, text=True)
    return proc.returncode


def record(root: Path) -> dict:
    path = Path(str(root) + ".CD.provenance.json")
    if Path(str(path) + ".tmp").exists():
        raise AssertionError("a temporary provenance file was left")
    data = json.loads(path.read_text(encoding="utf-8"))
    top = {
        "schema", "cabledyn_version", "host", "host_version", "waves", "grid", "lines",
        "restarted_from", "status",
    }
    if set(data) != top or set(data["waves"]) != WAVE_KEYS:
        raise AssertionError(f"keys differ from schema 1: {sorted(data)} {sorted(data['waves'])}")
    if any(set(line) != LINE_KEYS for line in data["lines"]):
        raise AssertionError("a line entry has other keys than schema 1")
    if data["schema"] != "cabledyn.provenance/1" or data["host"] != "standalone":
        raise AssertionError(f"schema or host: {data['schema']} {data['host']}")
    return data


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    failures = []
    text = DECK.read_text(encoding="utf-8")

    still = args.output / "still"
    if run(args.exe, DECK, still) != 0:
        failures.append("the still-water deck runs")
    else:
        data = record(still)
        if data["waves"]["route"] != "none" or data["grid"] is not None or data["status"] != "complete":
            failures.append(f"still water: {data['waves']['route']} {data['status']}")
        if [line["id"] for line in data["lines"]] != [1] or data["waves"]["wave_hs"] is not None:
            failures.append("still water: line ids and null wave values")

    wavy = args.output / "wavy.dat"
    deck = re.sub(r"(?m)^(\S+\s+WtrDpth\b.*)$", r"\1\n0.1 dtM\n2.0 TMax\n7 WaveSeed", text, count=1)
    deck = re.sub(r"(?m)^none\s+waves\b.*$", "jonswap 2.0 8.0 3.3 30.0 waves", deck, count=1)
    wavy.write_text(deck, encoding="utf-8")
    if run(args.exe, wavy, args.output / "wavy") != 0:
        failures.append("the JONSWAP deck runs")
    else:
        data = record(args.output / "wavy")
        waves = data["waves"]
        if (waves["route"], waves["wave_hs"], waves["wave_tp"], waves["wave_dir_deg"], waves["wave_seed"],
                waves["wave_dir_mod"]) != ("deck", 2.0, 8.0, 30.0, [7, None], 0):
            failures.append(f"JONSWAP deck: {waves}")

    broken = args.output / "broken.dat"
    # a bathymetry file that does not exist: the deck parses, the run then fails loading it
    broken.write_text(
        re.sub(r"(?m)^\S+\s+WtrDpth\b.*$", "missing.txt bathymetryFile", text, count=1),
        encoding="utf-8",
    )
    if run(args.exe, broken, args.output / "broken") == 0:
        failures.append("the deck with a missing bathymetry file fails")
    elif record(args.output / "broken")["status"] != "stopped":
        failures.append("a run that fails after parsing leaves status stopped")

    if failures:
        print("FAIL: " + "; ".join(failures))
        return 1
    print("PASS: the standalone provenance record follows schema 1 (route none, deck sea, stopped run)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
