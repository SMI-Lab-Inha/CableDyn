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
           the shallowest node or hull joint (the highest frequency whose spectral density there is
           at least 1 % of the peak); half-widths over the hull joints and the nodes above z_cut, where the
           horizontal wave-velocity variance of the sea falls to --decay of its surface value, plus
           --margin; Z_Depth at z_cut (deeper nodes take the values of the grid bottom, whose
           variance is under --decay), at least down to CurrNSRef with a near-surface current
           (zero below it), the whole depth with a current that varies down to the seabed (CurrSSV0,
           or a CurrMod 2 user current); as many cosine depth levels as keep every interval within
           the spacing. A long-crested sea at direction beta has the wavelength lambda/|cos beta|
           along x and lambda/|sin beta| along y, so the spacing grows along each axis by that factor
           (2 points across a sea along x or y). It prints the SeaState rows and the memory SeaState
           stores (and its start-up peak, 3 times that), also for the halving check along --halve
           (by default every horizontal axis the waves vary along, and z with a current down to the
           seabed; an axis across a long-crested sea keeps its 2 points, any other is refined, and
           a choice that refines nothing stops); --wave-dir and --wave-tmax size for another
           heading or wave period.
  prepare  three copies of the case: reference (SEASTATE_GRID on that grid, waveGridCheck warn for
           the deep nodes outside it), halved (the same at half the spacing along the --halve axes)
           and spectral (SEASTATE_SPECTRAL on the same grid, so the hull sees the same waves in all
           three). Compare reference with halved (convergence) and spectral with reference
           (validation) with openfast_wavekin_compare.py.

usage: openfast_wavekin_converged.py size --fst <case.fst> --wavekin <root>.CD.wavekin.out
           [--fraction 20] [--margin 20] [--decay 1e-6] [--json grid.json]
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
    # registered first: its dataclasses look their module up while being defined
    sys.modules[spec.name] = module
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
    depth = pf.setting(ss, "WtrDpth", f, 0.0) + pf.setting(ss, "MSL2SWL", f, 0.0)
    if pf.wave_mod(ss) != 2:
        raise SystemExit(f"WaveMod {pf.wave_mod(ss)}: the sizing needs a JONSWAP or Pierson-Moskowitz sea (WaveMod 2)")
    # the grid serves the sampling nodes and the hull's Morison joints alike: the shallowest of
    # either sets the shortest wavelength (a joint above the water counts as the surface)
    z_top = min(0.0, max(z for _, _, z in nodes + joints))
    lam_short = pf.shortest_wavelength(ss, depth, z_top)
    z_cut = velocity_variance_depth(ss, depth, args.decay)
    if not lam_short or z_cut is None:
        raise SystemExit("the sea has no spectrum to size a grid for (WaveMod 2 with WaveHs and WaveTp)")
    near = [(x, y) for x, y, z in nodes if z >= z_cut] + [(x, y) for x, y, _ in joints]
    wave_dir = pf.number(ss.get("WaveDir"), 0.0) if args.wave_dir is None else args.wave_dir
    multi = pf.multi_directional(ss)   # SeaState's rule for a short-crested sea
    # along each axis a long-crested sea at direction beta has the wavelength lambda/|cos| (x) or
    # lambda/|sin| (y); a short-crested one is taken at lambda on both, as is the vertical
    spacing = lam_short / args.fraction
    # with no node above z_cut and no hull joint (a cable submerged below the waves) every node takes
    # the grid-bottom values: the grid keeps the margin about the origin, and at least one spacing
    x_half = max(max((abs(x) for x, _ in near), default=0.0) + args.margin, spacing)
    y_half = max(max((abs(y) for _, y in near), default=0.0) + args.margin, spacing)
    sx, sy = spacing, spacing
    if not multi:
        cx, cy = abs(math.cos(math.radians(wave_dir))), abs(math.sin(math.radians(wave_dir)))
        sx = spacing / cx if cx > 1e-6 else math.inf
        sy = spacing / cy if cy > 1e-6 else math.inf
    nx = 2 if math.isinf(sx) else math.ceil(x_half / sx) + 1
    ny = 2 if math.isinf(sy) else math.ceil(y_half / sy) + 1
    # the grid reaches z_cut: deeper nodes take its bottom values, whose variance is under decay.
    # A SeaState current must also be right below the grid, where the grid route gives the nodes
    # its bottom value and the spectral route the profile at their depth. Of CurrMod 1, the 1/7
    # power law (CurrSSV0) varies down to the seabed, as a CurrMod 2 user current may: such a grid
    # keeps the whole depth. The near-surface current (CurrNSV0) is zero below CurrNSRef, so the
    # grid reaches that depth; the depth-independent one (CurrDIV) is the same at every depth.
    curr_mod = int(pf.number(ss.get("CurrMod"), 0))
    full_depth = curr_mod == 2 or (curr_mod == 1 and pf.number(ss.get("CurrSSV0"), 0.0) != 0.0)
    z_need = -z_cut
    if curr_mod == 1 and pf.number(ss.get("CurrNSV0"), 0.0) != 0.0:
        z_need = max(z_need, pf.number(ss.get("CurrNSRef"), 0.0))
    z_depth = depth if full_depth else min(depth, math.ceil(z_need))
    nz = 2
    while max(a - b for a, b in zip(depth_levels(nz, z_depth), depth_levels(nz, z_depth)[1:])) > spacing:
        nz += 1
    dt = pf.number(ss.get("WaveDT"), 0.25)
    tmax = pf.number(ss.get("WaveTMax"), 0.0) if args.wave_tmax is None else args.wave_tmax
    nsteps = pf.wave_steps(tmax, dt)
    stmod = int(pf.number(ss.get("WaveStMod"), 0))
    mcf = pf.number(ss.get("MCFD"), 0.0) > 0.0
    memory = pf.grid_memory(nx, ny, nz, nsteps, stmod, mcf)
    # the halving check: half the spacing along the axes named in --halve; only an axis across a
    # long-crested sea (the waves uniform along it) keeps its two points, a two-point axis the
    # waves vary along is refined too
    # by default every horizontal axis the waves vary along, and z too with a current that varies
    # down to the seabed (the power law's levels are what the halving must show converge)
    if args.halve is not None:
        halve = args.halve
    else:
        halve = ("x" if not math.isinf(sx) else "") + ("y" if not math.isinf(sy) else "") + ("z" if full_depth else "")
    hx = 2 * nx - 1 if "x" in halve and not math.isinf(sx) else nx
    hy = 2 * ny - 1 if "y" in halve and not math.isinf(sy) else ny
    hz = 2 * nz - 1 if "z" in halve else nz
    if (hx, hy, hz) == (nx, ny, nz):
        raise SystemExit(f"--halve {halve or '(none)'} refines no axis the waves vary along (WaveDir {wave_dir:g}: "
                         f"{'x' if not math.isinf(sx) else ''}{'y' if not math.isinf(sy) else ''}), so the halved "
                         "grid would equal the reference")
    halved = pf.grid_memory(hx, hy, hz, nsteps, stmod, mcf)
    outside = sum(1 for x, y, z in nodes if abs(x) > x_half or abs(y) > y_half or z < -z_depth)
    grid = {"X_HalfWidth": f"{x_half:.1f}", "Y_HalfWidth": f"{y_half:.1f}",
            "Z_Depth": f"{z_depth:g}" if z_depth < depth else '"default"',
            "NX": str(nx), "NY": str(ny), "NZ": str(nz)}
    if args.wave_dir is not None:
        grid["WaveDir"] = f"{wave_dir:g}"
    if args.wave_tmax is not None:
        grid["WaveTMax"] = f"{tmax:g}"
    print(f"shortest wavelength that matters at z = {z_top:.1f} m: {lam_short:.1f} m; spacing {spacing:.2f} m "
          f"(1/{args.fraction:g}) along the waves, {sx:.2f} m in x, {sy:.2f} m in y")
    print(f"the wave-velocity variance falls to {args.decay:g} of its surface value at z = {z_cut:.1f} m; "
          f"{outside} of {len(nodes)} nodes lie outside the grid, all below that depth")
    if full_depth:
        print(f"SeaState has a current that varies down to the seabed (CurrMod {curr_mod}"
              f"{', CurrSSV0' if curr_mod == 1 else ''}): the grid keeps the whole depth, and the halving check "
              "refines z too unless --halve says otherwise")
    elif z_need > -z_cut:
        print(f"SeaState's near-surface current reaches CurrNSRef = {z_need:g} m, below z_cut: the grid reaches it")
    print("SeaState rows: " + ", ".join(f"{k} {v}" for k, v in grid.items()))
    print(f"NStepWave {nsteps}: stored {memory / 1e9:.2f} GB (start-up peak about {pf.PEAK_RATIO * memory / 1e9:.2f} "
          f"GB); halved in {halve} (NX {hx}, NY {hy}, NZ {hz}) {halved / 1e9:.2f} GB (peak about "
          f"{pf.PEAK_RATIO * halved / 1e9:.2f} GB)")
    if args.json:
        args.json.write_text(json.dumps({"seastate": grid, "halved": {"NX": str(hx), "NY": str(hy), "NZ": str(hz)},
                                         "spacing_m": spacing, "z_cut_m": z_cut, "memory_gb": memory / 1e9,
                                         "halved_memory_gb": halved / 1e9}, indent=2), encoding="utf-8")
    return 0


def set_value(path: Path, key: str, value: str) -> None:
    """Set an OpenFAST input value: the row whose first two words (separated by spaces, tabs,
    commas or semicolons) are the value and the name, in either order, the name without regard
    to case (OpenFAST's GetWords and ChkParseData)."""
    lines = path.read_text(encoding="latin-1").splitlines()
    name = re.escape(key)
    value_first = re.compile(rf"^(\s*)(\"[^\"]*\"|'[^']*'|[^\s,;]+)([\s,;]+{name})(?=[\s,;]|$)", re.I)
    name_first = re.compile(rf"^(\s*{name}[\s,;]+)(\"[^\"]*\"|'[^']*'|[^\s,;]+)", re.I)
    hits = []
    for i, line in enumerate(lines):
        if line.lstrip().startswith(("!", "#")):
            continue
        if value_first.match(line):
            hits.append((i, value_first, lambda m: f"{m.group(1)}{value}{m.group(3)}"))
        elif name_first.match(line):
            hits.append((i, name_first, lambda m: f"{m.group(1)}{value}"))
    if len(hits) != 1:
        raise SystemExit(f"{path.name}: expected one {key} row, found {len(hits)}")
    i, pattern, repl = hits[0]
    lines[i] = pattern.sub(repl, lines[i], count=1)
    path.write_text("\n".join(lines) + "\n", encoding="latin-1")


def set_waterkin(deck: Path, value: str, extra: str = "") -> None:
    """The deck's WaterKin row set to value (added after dtM when there is none), plus extra rows,
    in its OPTIONS section only and never in a comment (CableDyn's reader strips # and ! and the
    -- that starts a word). An inserted guard setting replaces the deck's (WaterKin, WaveKin,
    waveGridCheck and wave_grid_check are read under one name each, the last row winning)."""
    lines = deck.read_text(encoding="latin-1").splitlines()
    section = ""
    waterkin_rows, guard_rows, dtm_row = [], [], None
    for i, raw in enumerate(lines):
        text = pf.strip_comment(raw)
        if not text:
            continue
        name = pf.section_name(text)
        if name is not None:
            section = name
            continue
        if section != "OPTIONS":
            continue
        row = pf.value_key(text)
        if not row:
            continue
        key = pf.OPTION_ALIASES.get(row[1].lower(), row[1].lower())
        if key == "waterkin":
            waterkin_rows.append(i)
        elif key == "wavegridcheck":
            guard_rows.append(i)
        elif key == "dtm" and dtm_row is None:
            dtm_row = i
    add = []
    if waterkin_rows:
        # every WaterKin row says the same, so the last one (the one CableDyn keeps) does; a quoted
        # value (a file name with spaces) is replaced whole
        for i in waterkin_rows:
            lines[i] = re.sub(r"""^(\s*)("[^"]*"|'[^']*'|\S+)""", lambda m: f"{m.group(1)}{value}", lines[i],
                              count=1)
    else:
        add.append(f"{value}      WaterKin")
    add += [row for row in extra.splitlines() if row.strip()]
    if any(re.search(r"(?i)\bwave_?grid_?check\b", row) for row in add):
        for i in sorted(guard_rows, reverse=True):
            del lines[i]
            if dtm_row is not None and i < dtm_row:
                dtm_row -= 1
    if add:
        if dtm_row is None:
            raise SystemExit(f"{deck.name}: no dtM row in OPTIONS to add the options after ({add!r})")
        lines[dtm_row + 1 : dtm_row + 1] = add
    deck.write_text("\n".join(lines) + "\n", encoding="latin-1")


def inside(root: Path, base: Path, name: str, what: str) -> Path:
    """A file the case names, resolved as OpenFAST resolves it (from the folder `base` of the file
    that names it), refused when it lies outside the copy of the case (`root`)."""
    path = (base / name).resolve()
    if not path.is_relative_to(root.resolve()):
        raise SystemExit(f"{what} {name} lies outside the case folder {root}; the copy would not hold it")
    return path


def prepare(args: argparse.Namespace) -> int:
    grid = json.loads(args.grid.read_text(encoding="utf-8"))
    # each copy replaces its folder: refuse, before anything is deleted, a folder that is the case,
    # holds it, or lies inside it (the copy would then delete the case or copy into itself)
    source = args.case_dir.resolve()
    for tag in ("reference", "halved", "spectral"):
        dest = (args.out / tag).resolve()
        if dest == source or dest in source.parents or source in dest.parents:
            raise SystemExit(f"the output folder {dest} overlaps the case folder {source}: choose an --out "
                             "outside the case and not above it")
    for tag, rows, waterkin, extra in (
        ("reference", grid["seastate"], "SEASTATE_GRID", "warn      waveGridCheck\n"),
        ("halved", {**grid["seastate"], **grid["halved"]}, "SEASTATE_GRID", "warn      waveGridCheck\n"),
        ("spectral", grid["seastate"], "SEASTATE_SPECTRAL", ""),
    ):
        folder = args.out / tag
        if folder.exists():
            shutil.rmtree(folder)
        shutil.copytree(args.case_dir, folder)
        fst = inside(folder, folder, args.fst, "the .fst")
        f = pf.values(fst)
        # OpenFAST resolves the module files from the folder of the .fst
        seastate = inside(folder, fst.parent, f["SeaStFile"], "SeaStFile")
        mooring = inside(folder, fst.parent, f["MooringFile"], "MooringFile")
        for key, value in rows.items():
            set_value(seastate, key, value)
        if args.tmax is not None:
            set_value(fst, "TMax", str(args.tmax))
        set_waterkin(mooring, waterkin, extra)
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
    s.add_argument("--halve", default=None,
                   help="the axes the halving check refines (x, y, z or a mix; default the horizontal axes the "
                        "waves vary along, and z with a current that varies down to the seabed)")
    s.add_argument("--wave-dir", type=float, help="size for this wave direction instead of the file's (deg)")
    s.add_argument("--wave-tmax", type=float, help="size for this WaveTMax instead of the file's (s)")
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
