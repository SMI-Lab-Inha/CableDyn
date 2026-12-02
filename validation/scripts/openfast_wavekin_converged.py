#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Set up the converged-grid reference for a node-wise wave validation (WaterKin SEASTATE_SPECTRAL).

The reference is the same coupled case on the SeaState grid, refined until halving its spacing
changes nothing. A grid that fine over a whole mooring does not fit in memory, but the waves die
out with depth: the grid needs to span horizontally only the nodes where they still matter, and
the deeper nodes outside it get SeaState's boundary values, which are as small there. The node
positions come from a node-wise run of the case (its <root>.CD.wavekin.out lists every sampling
node at the static position).

  size     the reference grid: the spacing a --fraction of the shortest wavelength that matters at
           the shallowest node (the highest frequency whose spectral density there is at least 1 %
           of the peak); half-widths over the hull joints and the nodes above z_cut, where the
           horizontal wave-velocity variance of the sea falls to --decay of its surface value, plus
           --margin; Z_Depth at z_cut (deeper nodes take the values of the grid bottom, whose
           variance is under --decay), with as many cosine depth levels as keep every interval
           within the spacing; a long-crested sea along x (or y) keeps NY (or NX) = 2. It prints the
           SeaState rows and the memory SeaState stores (and its start-up peak, 3 times that).
  prepare  three copies of the case: reference (SEASTATE_GRID on that grid, waveGridCheck warn for
           the deep nodes outside it), halved (the same at half the spacing in every refined axis)
           and spectral (SEASTATE_SPECTRAL on the same grid, so the hull sees the same waves in all
           three). Compare reference with halved (convergence) and spectral with reference
           (validation) with openfast_wavekin_compare.py.

usage: openfast_wavekin_converged.py size --fst <case.fst> --wavekin <root>.CD.wavekin.out
           [--fraction 20] [--margin 20] [--decay 1e-4] [--json grid.json]
       openfast_wavekin_converged.py prepare --case-dir <dir> --fst <name.fst> --grid grid.json
           --out <dir> [--tmax T]
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import math
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load_preflight():
    spec = importlib.util.spec_from_file_location(
        "cabledyn_preflight", ROOT / "integration" / "openfast" / "cabledyn_preflight.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


pf = load_preflight()


def read_nodes(path: Path) -> list[tuple[float, float, float]]:
    """The sampling-node positions of a <root>.CD.wavekin.out (Object Node X Y Z Kept ...)."""
    nodes = []
    for line in path.read_text(encoding="utf-8").splitlines():
        parts = line.split("\t")
        if line.startswith("#") or len(parts) < 5 or parts[0] == "Object":
            continue
        nodes.append((float(parts[2]), float(parts[3]), float(parts[4])))
    if not nodes:
        raise SystemExit(f"{path}: no node rows")
    return nodes


def velocity_variance_depth(ss: dict[str, str], depth: float, decay: float) -> float | None:
    """The depth z_cut (m, negative) below which the horizontal wave-velocity variance of the sea
    stays under `decay` of its value at the still-water level: sum of S(omega) omega^2
    (cosh k(z + h) / cosh k h)^2 over the spectrum (JONSWAP, WvLowCOff to WvHiCOff)."""
    hs = pf.number(ss.get("WaveHs"), 0.0)
    tp = pf.number(ss.get("WaveTp"), 0.0)
    if hs <= 0.0 or tp <= 0.0:
        return None
    lo = pf.number(ss.get("WvLowCOff"), 0.0)
    hi = pf.number(ss.get("WvHiCOff"), 2.0 * math.pi)
    gamma = pf.peak_shape(ss, hs, tp)
    comps = [(pf.jonswap(w, hs, tp, gamma) * w * w, pf.wavenumber(w, depth))
             for w in (0.05 + 0.005 * i for i in range(2000)) if lo <= w <= hi]

    def ratio(z: float) -> float:
        top = sum(s for s, _ in comps)
        # (cosh k(z + h) / cosh k h)^2 without overflow: exp(2kz) (1 + e^{-2k(z+h)})^2 / (1 + e^{-2kh})^2
        return sum(s * math.exp(2.0 * k * z) * ((1.0 + math.exp(-2.0 * k * (z + depth)))
                                                / (1.0 + math.exp(-2.0 * k * depth))) ** 2
                   for s, k in comps) / top

    if ratio(-depth) > decay:
        return -depth
    lo_z, hi_z = -depth, 0.0
    for _ in range(60):
        mid = 0.5 * (lo_z + hi_z)
        # the ratio grows towards the surface: above the cut it exceeds decay
        lo_z, hi_z = (lo_z, mid) if ratio(mid) > decay else (mid, hi_z)
    return lo_z


def depth_levels(nz: int, z_depth: float) -> list[float]:
    """SeaState's cosine depth levels, from the still-water level down to -z_depth."""
    theta = math.pi / (2 * (nz - 1))
    return [(math.cos(k * theta) - 1.0) * z_depth for k in range(nz)]


def size(args: argparse.Namespace) -> int:
    fst = args.fst
    f = pf.values(fst)
    ss = pf.values(fst.parent / f["SeaStFile"])
    joints = pf.hull_joints(fst.parent / f["HydroFile"]) if (fst.parent / f["HydroFile"]).exists() else []
    nodes = read_nodes(args.wavekin)
    depth = pf.number(ss.get("WtrDpth"), pf.number(f.get("WtrDpth"), 0.0)) + pf.number(ss.get("MSL2SWL"), 0.0)
    z_top = min(0.0, max(z for _, _, z in nodes))
    lam_short = pf.shortest_wavelength(ss, depth, z_top)
    z_cut = velocity_variance_depth(ss, depth, args.decay)
    if not lam_short or z_cut is None:
        raise SystemExit("the sea has no spectrum to size a grid for (WaveMod 2 with WaveHs and WaveTp)")
    spacing = lam_short / args.fraction
    near = [(x, y) for x, y, z in nodes if z >= z_cut] + [(x, y) for x, y, _ in joints]
    x_half = max(abs(x) for x, _ in near) + args.margin
    y_half = max(abs(y) for _, y in near) + args.margin
    wave_dir = pf.number(ss.get("WaveDir"), 0.0)
    multi = ss.get("WaveDirMod", "0") != "0"
    along_x = not multi and pf.along(wave_dir, 1)
    along_y = not multi and pf.along(wave_dir, 2)
    nx = 2 if along_y else math.ceil(x_half / spacing) + 1
    ny = 2 if along_x else math.ceil(y_half / spacing) + 1
    # the grid reaches z_cut: deeper nodes take its bottom values, whose variance is under decay
    z_depth = min(depth, math.ceil(-z_cut))
    nz = 2
    while max(a - b for a, b in zip(depth_levels(nz, z_depth), depth_levels(nz, z_depth)[1:])) > spacing:
        nz += 1
    dt = pf.number(ss.get("WaveDT"), 0.25)
    tmax = pf.number(ss.get("WaveTMax"), 0.0)
    nsteps = max(2, math.ceil(tmax / dt) + (math.ceil(tmax / dt) % 2))
    stmod = int(pf.number(ss.get("WaveStMod"), 0))
    mcf = pf.number(ss.get("MCFD"), 0.0) > 0.0
    memory = pf.grid_memory(nx, ny, nz, nsteps, stmod, mcf)
    halved = pf.grid_memory(nx if along_y else 2 * nx - 1, ny if along_x else 2 * ny - 1, 2 * nz - 1, nsteps,
                            stmod, mcf)
    outside = sum(1 for x, y, z in nodes if abs(x) > x_half or abs(y) > y_half or z < -z_depth)
    grid = {"X_HalfWidth": f"{x_half:.1f}", "Y_HalfWidth": f"{y_half:.1f}",
            "Z_Depth": f"{z_depth:g}" if z_depth < depth else '"default"',
            "NX": str(nx), "NY": str(ny), "NZ": str(nz)}
    print(f"shortest wavelength that matters at z = {z_top:.1f} m: {lam_short:.1f} m; spacing {spacing:.2f} m "
          f"(1/{args.fraction:g})")
    print(f"the wave-velocity variance falls to {args.decay:g} of its surface value at z = {z_cut:.1f} m; "
          f"{outside} of {len(nodes)} nodes lie outside the grid, all below that depth")
    print("SeaState rows: " + ", ".join(f"{k} {v}" for k, v in grid.items()))
    print(f"stored {memory / 1e9:.2f} GB (start-up peak about {pf.PEAK_RATIO * memory / 1e9:.2f} GB); halved "
          f"{halved / 1e9:.2f} GB (peak about {pf.PEAK_RATIO * halved / 1e9:.2f} GB)")
    if args.json:
        args.json.write_text(json.dumps({"seastate": grid, "halved": {
            "NX": str(nx if along_y else 2 * nx - 1), "NY": str(ny if along_x else 2 * ny - 1), "NZ": str(2 * nz - 1)},
            "spacing_m": spacing, "z_cut_m": z_cut, "memory_gb": memory / 1e9, "halved_memory_gb": halved / 1e9},
            indent=2), encoding="utf-8")
    return 0


def set_value(path: Path, key: str, value: str) -> None:
    lines = path.read_text(encoding="latin-1").splitlines()
    pattern = re.compile(rf"^(\s*)(\S+)(\s+{re.escape(key)}\b)")
    hits = [i for i, line in enumerate(lines) if pattern.match(line)]
    if len(hits) != 1:
        raise SystemExit(f"{path.name}: expected one {key} row, found {len(hits)}")
    lines[hits[0]] = pattern.sub(lambda m: f"{m.group(1)}{value}{m.group(3)}", lines[hits[0]])
    path.write_text("\n".join(lines) + "\n", encoding="latin-1")


def set_waterkin(deck: Path, value: str, extra: str = "") -> None:
    """The deck's WaterKin row set to value (added after dtM when there is none), plus extra rows."""
    text = deck.read_text(encoding="latin-1")
    row = re.compile(r"(?mi)^(\s*)\S+(\s+(?:WaterKin|WaveKin)\b)")
    if row.search(text):
        text = row.sub(lambda m: f"{m.group(1)}{value}{m.group(2)}", text, count=1)
    else:
        extra = f"{value}      WaterKin\n" + extra
    if extra:
        text = re.sub(r"(?m)^(\S+\s+dtM\b.*)$", lambda m: m.group(1) + "\n" + extra.rstrip("\n"), text, count=1)
    deck.write_text(text, encoding="latin-1")


def prepare(args: argparse.Namespace) -> int:
    grid = json.loads(args.grid.read_text(encoding="utf-8"))
    f = pf.values(args.case_dir / args.fst)
    for tag, rows, waterkin, extra in (
        ("reference", grid["seastate"], "SEASTATE_GRID", "warn      waveGridCheck\n"),
        ("halved", {**grid["seastate"], **grid["halved"]}, "SEASTATE_GRID", "warn      waveGridCheck\n"),
        ("spectral", grid["seastate"], "SEASTATE_SPECTRAL", ""),
    ):
        folder = args.out / tag
        if folder.exists():
            shutil.rmtree(folder)
        shutil.copytree(args.case_dir, folder)
        for key, value in rows.items():
            set_value(folder / f["SeaStFile"], key, value)
        if args.tmax is not None:
            set_value(folder / args.fst, "TMax", str(args.tmax))
        set_waterkin(folder / f["MooringFile"], waterkin, extra)
        print(f"prepared {folder} ({waterkin}; " + ", ".join(f"{k} {v}" for k, v in rows.items()) + ")")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    s = sub.add_parser("size")
    s.add_argument("--fst", type=Path, required=True)
    s.add_argument("--wavekin", type=Path, required=True)
    s.add_argument("--fraction", type=float, default=20.0)
    s.add_argument("--margin", type=float, default=20.0)
    s.add_argument("--decay", type=float, default=1e-6)
    s.add_argument("--json", type=Path)
    p = sub.add_parser("prepare")
    p.add_argument("--case-dir", type=Path, required=True)
    p.add_argument("--fst", required=True)
    p.add_argument("--grid", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--tmax", type=float)
    args = parser.parse_args(argv)
    return size(args) if args.command == "size" else prepare(args)


if __name__ == "__main__":
    sys.exit(main())
