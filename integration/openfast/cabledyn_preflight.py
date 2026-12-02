#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
"""Pre-flight check of a coupled CableDyn case (CompMooring = 5) before it runs.

Reads the OpenFAST .fst, its SeaState and HydroDyn files and the CableDyn deck (standard library
only), and reports, per line and for the hull:

* coverage: whether the line end points, and the hull's Morison joints, lie inside the SeaState
  grid in x, y and depth (with a margin for the platform motion, --margin);
* resolution: NX or NY = 2 under waves that vary along that axis (the wave-grid guard stops such a
  run), and the grid spacing against the shortest wavelength that matters and the peak wavelength,
  with the amplitude SeaState's Catmull-Rom interpolation keeps midway between grid points,
  9/8 cos(phi/2) - 1/8 cos(3 phi/2), phi = 2 pi spacing/wavelength (nothing from half a
  wavelength on, where the grid aliases the wave); the JONSWAP peak shape DEFAULT is SeaState's;
* memory: the arrays SeaState stores for its grid and the start-up peak (stored memory times the
  measured peak ratio, --peak-ratio);
* the wave route: the deck's WaterKin, and whether WaterKin SEASTATE_SPECTRAL can take the case
  (what it refuses: second-order kinematics, WaveMod 6, WvCrntMod 1 or 2, CurrMod 2);
* a hull-only grid for the spectral route: half-widths over the hull joints plus the margin, a
  spacing of a tenth of the shortest wavelength, and its memory.

The line positions are the end points of each line (its points in the deck; Coupled points at the
platform's reference pose), so a line's sag between them is judged by its deepest end and the
seabed. Run CableDyn for the exact check: the guard tests every node at every step.

usage: cabledyn_preflight.py <case.fst> [--margin M] [--peak-ratio R] [--json out.json]
exit code: 0 when nothing stops the run, 1 when the wave-grid guard would stop it, 2 on bad input.
"""

from __future__ import annotations

import argparse
import json
import math
import sys
from dataclasses import dataclass, field
from pathlib import Path

G = 9.80665
# start-up peak of SeaState over its stored grid arrays: the slope of the peak working set against
# the stored arrays of four grids of 21 to 270 MB (2.95, gfortran build of OpenFAST 2895884; see
# doc/openfast.rst), rounded up
PEAK_RATIO = 3.0
BYTES = 4  # SeaState stores its grid in single precision


class CaseError(ValueError):
    """An input file of the case that the check cannot read (named in the message)."""


def value_key(line: str) -> tuple[str, str] | None:
    """The value and the key of a `value key - comment` row; a quoted value keeps its spaces."""
    text = line.strip()
    if not text or text.startswith(("!", "#")):
        return None
    if text.startswith("-") and math.isnan(number(text.split()[0], math.nan)):
        return None  # a separator line; a signed number such as -30 is a value
    if text[0] in "\"'":
        end = text.find(text[0], 1)
        if end < 0:
            return None
        value, rest = text[1:end], text[end + 1 :].split()
    else:
        parts = text.split()
        value, rest = parts[0], parts[1:]
    return (value, rest[0]) if rest else None


def values(path: Path) -> dict[str, str]:
    """The `value key` rows of an OpenFAST input file (first token, second token)."""
    out: dict[str, str] = {}
    for line in path.read_text(encoding="latin-1").splitlines():
        row = value_key(line)
        if row:
            out.setdefault(row[1], row[0])
    return out


def psf(n: int) -> int:
    """The smallest number at least n whose prime factors are all among the first nine primes
    (SeaState's PSF, which sizes its FFT)."""
    m = max(n, 1)
    while True:
        r = m
        for prime in (2, 3, 5, 7, 11, 13, 17, 19, 23):
            while r % prime == 0:
                r //= prime
        if r == 1:
            return m
        m += 1


def wave_steps(tmax: float, dt: float) -> int:
    """SeaState's NStepWave: WaveTMax/WaveDT rounded up to an even number, then up to twice a
    product of small factors."""
    if dt <= 0.0:
        return 0
    n = math.ceil(tmax / dt)
    n += n % 2
    return 2 * psf(max(n // 2, 1))


def number(raw: str | None, default: float) -> float:
    if raw is None:
        return default
    try:
        return float(raw)
    except ValueError:
        return default


@dataclass
class Deck:
    points: dict[int, tuple[str, float, float, float]] = field(default_factory=dict)
    lines: dict[int, tuple[int, int]] = field(default_factory=dict)
    options: dict[str, str] = field(default_factory=dict)


def read_deck(path: Path) -> Deck:
    """POINTS, LINES and OPTIONS of a CableDyn deck (the rows the check needs)."""
    deck = Deck()
    section = ""
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.split("#")[0].split("!")[0].strip()
        if not line:
            continue
        if line.startswith("---"):
            title = line.strip("- ").upper()
            section = "POINTS" if "POINT" in title else "LINES" if title.startswith("LINES") else (
                "OPTIONS" if "OPTIONS" in title else title
            )
            continue
        parts = line.split()
        if section == "POINTS" and parts[0].isdigit() and len(parts) >= 5:
            try:
                deck.points[int(parts[0])] = (parts[1], float(parts[2]), float(parts[3]), float(parts[4]))
            except ValueError:
                continue
        elif section == "LINES" and parts[0].isdigit() and len(parts) in (3, 4, 7):
            # the row forms CableDyn reads: ID NodeA NodeB [Outputs], or stock MoorDyn's
            # ID LineType AttachA AttachB UnstrLen NumSegs Outputs; a rod end (R1A) attaches
            # to no point and is left out of the coverage check (0)
            a, b = (parts[2], parts[3]) if len(parts) == 7 else (parts[1], parts[2])
            deck.lines[int(parts[0])] = (int(a) if a.isdigit() else 0, int(b) if b.isdigit() else 0)
        elif section == "OPTIONS" and len(parts) >= 2:
            row = value_key(line)
            if row:
                deck.options[row[1].lower()] = row[0]
    return deck


def hull_joints(path: Path) -> list[tuple[float, float, float]]:
    """The Morison member joints of a HydroDyn input file (the table after NJoints)."""
    rows = path.read_text(encoding="latin-1").splitlines()
    for i, row in enumerate(rows):
        parts = row.split()
        if len(parts) >= 2 and parts[1] == "NJoints":
            try:
                n = int(float(parts[0]))
                joints = []
                for data in rows[i + 3 : i + 3 + n]:
                    cols = data.split()
                    joints.append((float(cols[1]), float(cols[2]), float(cols[3])))
            except (ValueError, IndexError) as error:
                raise CaseError(f"{path}: the joint table after NJoints (line {i + 1}) is malformed: "
                                f"{error}") from error
            if len(joints) != n:
                raise CaseError(f"{path}: NJoints = {n} but the joint table has {len(joints)} rows")
            return joints
    return []


def wavenumber(omega: float, depth: float) -> float:
    k = omega * omega / G
    for _ in range(60):
        th = math.tanh(k * depth)
        k -= (G * k * th - omega * omega) / (G * th + G * k * depth * (1.0 - th * th))
    return k


def jonswap(omega: float, hs: float, tp: float, gamma: float) -> float:
    wp = 2.0 * math.pi / tp
    sigma = 0.07 if omega <= wp else 0.09
    shape = math.exp(-0.5 * ((omega - wp) / (sigma * wp)) ** 2)
    return (5.0 / 16.0) * hs * hs * wp**4 / omega**5 * math.exp(-1.25 * (wp / omega) ** 4) * gamma**shape


def peak_shape(ss: dict[str, str], hs: float, tp: float) -> float:
    """WavePkShp, or for DEFAULT SeaState's (IEC 61400-3) value from Tp / sqrt(Hs)."""
    raw = ss.get("WavePkShp", "DEFAULT")
    if raw.strip('"').upper() != "DEFAULT":
        return number(raw, 3.3)
    ratio = tp / math.sqrt(hs) if hs > 0.0 else 5.0
    if ratio <= 3.6:
        return 5.0
    if ratio >= 5.0:
        return 1.0
    return math.exp(5.75 - 1.15 * ratio)


def peak_wavelength(ss: dict[str, str], depth: float) -> float | None:
    """The wavelength at the peak period WaveTp (WaveMod 1 to 4), else None."""
    tp = number(ss.get("WaveTp"), 0.0)
    if tp <= 0.0 or ss.get("WaveMod", "0")[:1] not in {"1", "2", "3", "4"}:
        return None
    return 2.0 * math.pi / wavenumber(2.0 * math.pi / tp, depth)


def shortest_wavelength(ss: dict[str, str], depth: float, z: float) -> float | None:
    """The shortest wavelength that matters at depth z: the highest frequency (up to WvHiCOff)
    whose spectral density there, S(omega) exp(2 k z), is at least 1 % of the peak density."""
    mod = ss.get("WaveMod", "0")
    if mod.startswith("0") or mod.startswith("6"):
        return None
    hs = number(ss.get("WaveHs"), 0.0)
    tp = number(ss.get("WaveTp"), 0.0)
    hi = number(ss.get("WvHiCOff"), 2.0 * math.pi)
    if mod.startswith("1"):
        return 2.0 * math.pi / wavenumber(2.0 * math.pi / tp, depth) if tp > 0.0 else None
    if hs <= 0.0 or tp <= 0.0:
        return None
    gamma = peak_shape(ss, hs, tp)
    omegas = [0.05 + 0.005 * i for i in range(2000) if 0.05 + 0.005 * i <= hi]
    dens = [jonswap(w, hs, tp, gamma) * math.exp(2.0 * wavenumber(w, depth) * min(z, 0.0)) for w in omegas]
    peak = max(dens) if dens else 0.0
    if peak <= 0.0:
        return None
    top = max(w for w, d in zip(omegas, dens) if d >= 0.01 * peak)
    return 2.0 * math.pi / wavenumber(top, depth)


def kept_amplitude(spacing: float, wavelength: float) -> float:
    """Catmull-Rom midway between grid points spaced `spacing` on a sinusoid of `wavelength`: the
    fraction of the amplitude kept, 0 from half a wavelength on, where the grid points alias the wave."""
    phi = 2.0 * math.pi * spacing / wavelength
    if phi >= math.pi:
        return 0.0
    return max(0.0, 9.0 / 8.0 * math.cos(phi / 2.0) - 1.0 / 8.0 * math.cos(1.5 * phi))


def axis_kept(lam: float, spacing: tuple[float, float], wave_dir: float, multi: bool) -> list[float]:
    """The amplitude kept midway between grid points along x and y for waves of wavelength lam:
    along each axis a long-crested sea at direction beta has the wavelength lam/|cos| (x) or
    lam/|sin| (y); a short-crested one is taken at lam on both."""
    axis_lam = [lam, lam]
    if not multi:
        for k, trig in enumerate((math.cos, math.sin)):
            c = abs(trig(math.radians(wave_dir)))
            axis_lam[k] = lam / c if c > 1e-6 else math.inf
    return [1.0 if math.isinf(a) else kept_amplitude(s, a) for s, a in zip(spacing, axis_lam)]


def shown(values: list[float]) -> list[str]:
    return [f"{100 * k:.1f} %" if k > 0.0 else "nothing (over half a wavelength)" for k in values]


def grid_memory(nx: int, ny: int, nz: int, nsteps: int, stmod: int, mcf: bool) -> float:
    """Bytes SeaState stores for its grid: velocity and acceleration (3 each), dynamic pressure,
    MacCamy-Fuchs acceleration (3) when used, the surface elevation and its spectrum, and the
    surface derivatives of extrapolation stretching (7)."""
    vol = (2 * nx - 1) * (2 * ny - 1) * nz
    srf = (2 * nx - 1) * (2 * ny - 1)
    per_step = vol * (7 + (3 if mcf else 0)) + srf * (1 + (7 if stmod == 2 else 0))
    return float(BYTES) * (per_step * (nsteps + 1) + srf * 2 * (nsteps // 2 + 1))


def along(direction: float, axis: int) -> bool:
    d = direction % 180.0
    return (d <= 1e-4 or d >= 180.0 - 1e-4) if axis == 1 else abs(d - 90.0) <= 1e-4


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("fst", type=Path)
    parser.add_argument("--margin", type=float, default=20.0, help="platform motion margin (m)")
    parser.add_argument("--peak-ratio", type=float, default=PEAK_RATIO)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args(argv)
    fst = args.fst
    try:
        f = values(fst)
        ss_path = fst.parent / f["SeaStFile"]
        hd_path = fst.parent / f["HydroFile"]
        deck_path = fst.parent / f["MooringFile"]
        ss = values(ss_path)
        deck = read_deck(deck_path)
    except (KeyError, OSError) as error:
        print(f"cannot read the case: {error}")
        return 2
    depth = number(ss.get("WtrDpth"), number(f.get("WtrDpth"), 0.0))
    msl = number(ss.get("MSL2SWL"), number(f.get("MSL2SWL"), 0.0))
    eff = depth + msl
    xhw = number(ss.get("X_HalfWidth"), 0.0)
    yhw = number(ss.get("Y_HalfWidth"), 0.0)
    zd = number(ss.get("Z_Depth"), eff)
    nx = int(number(ss.get("NX"), 2))
    ny = int(number(ss.get("NY"), 2))
    nz = int(number(ss.get("NZ"), 2))
    dt = number(ss.get("WaveDT"), 0.25)
    tmax = number(ss.get("WaveTMax"), 0.0)
    nsteps = wave_steps(tmax, dt)
    stmod = int(number(ss.get("WaveStMod"), 0))
    wave_mod = ss.get("WaveMod", "0")
    waves = not wave_mod.startswith("0")
    multi = number(ss.get("WaveDirMod"), 0) == 1 and number(ss.get("WaveDirRange"), 0) > 0
    wave_dir = number(ss.get("WaveDir"), 0.0)
    grid_current = number(ss.get("CurrMod"), 0) != 0
    route = deck.options.get("waterkin", deck.options.get("wavekin", "0")).upper()
    spectral = route == "SEASTATE_SPECTRAL"
    # both documented spellings of the option (doc/options.rst)
    guard = deck.options.get("wavegridcheck", deck.options.get("wave_grid_check", "error"))
    warn_mode = guard.lower() == "warn"
    report: dict[str, object] = {"fst": str(fst), "route": "seastate_spectral" if spectral else "seastate_grid"}
    stops: list[str] = []
    notes: list[str] = []

    # coverage of the lines (grid route) and of the hull
    def outside(x: float, y: float, z: float, margin: float) -> list[str]:
        out = []
        if waves and abs(x) + margin > xhw:
            out.append("x")
        if waves and abs(y) + margin > yhw:
            out.append("y")
        # depth matters to the waves and to SeaState's current (uniform in x and y); in still
        # water with no current nothing reads the grid, and CableDyn does not check it
        if (waves or grid_current) and zd < eff - 1e-6 and z < -zd:
            out.append("z")
        return out

    lines_out = []
    for lid, (a, b) in sorted(deck.lines.items()):
        ends = [deck.points[p] for p in (a, b) if p in deck.points]
        problems = sorted({axis for kind, x, y, z in ends for axis in outside(
            x, y, max(z, -eff), args.margin if kind.lower() in {"coupled", "vessel"} else 0.0)})
        lines_out.append({"line": lid, "outside_axes": problems})
        if problems and not spectral:
            message = f"line {lid} reaches outside the SeaState grid in {', '.join(problems)}"
            # waveGridCheck warn lets CableDyn run on with a warning, as for the resolution
            (notes if warn_mode else stops).append(message + (" (waveGridCheck warn)" if warn_mode else ""))
    report["lines"] = lines_out
    try:
        joints = hull_joints(hd_path) if hd_path.exists() else []
    except CaseError as error:
        print(f"cannot read the case: {error}")
        return 2
    hull_out = sorted({axis for x, y, z in joints for axis in outside(x, y, z, args.margin)})
    report["hull_outside_axes"] = hull_out
    if hull_out:
        notes.append(f"hull joints reach outside the SeaState grid in {', '.join(hull_out)} (HydroDyn "
                     "clamps them to the boundary)")

    # resolution
    if waves and not spectral:
        coarse_x = nx <= 2 and (multi or not along(wave_dir, 2))
        coarse_y = ny <= 2 and (multi or not along(wave_dir, 1))
        if coarse_x or coarse_y:
            which = " and ".join(a for a, c in (("NX", coarse_x), ("NY", coarse_y)) if c)
            message = f"{which} = 2 under a sea that varies along that axis"
            (notes if warn_mode else stops).append(message + (" (waveGridCheck warn)" if warn_mode else ""))
    # the hull-only grid must resolve its shallowest wetted joint, where the short waves are
    hull_top = min(max((z for _, _, z in joints), default=0.0), 0.0)
    lam_hull = shortest_wavelength(ss, eff, hull_top) if waves else None
    lam_surface = shortest_wavelength(ss, eff, 0.0) if waves else None
    spacing = (xhw / (nx - 1) if nx > 1 else xhw, yhw / (ny - 1) if ny > 1 else yhw)
    if lam_surface:
        report["shortest_wavelength_m"] = lam_surface
        report["grid_spacing_m"] = list(spacing)
        report["mid_cell_amplitude_kept"] = axis_kept(lam_surface, spacing, wave_dir, multi)
        lam_peak = peak_wavelength(ss, eff)
        if lam_peak:
            report["peak_wavelength_m"] = lam_peak
            report["mid_cell_amplitude_kept_peak"] = axis_kept(lam_peak, spacing, wave_dir, multi)
    # memory
    mcf = number(ss.get("MCFD"), 0.0) > 0.0
    mem = grid_memory(nx, ny, nz, nsteps, stmod, mcf) if waves else 0.0
    report["grid_memory_gb"] = mem / 1e9
    report["startup_peak_gb"] = args.peak_ratio * mem / 1e9

    # the spectral route
    # as the module refuses them: the wave items only with waves; CurrMod 2 always, since
    # SEASTATE_SPECTRAL takes the host current
    refusals = []
    qtf = any(ss.get(key, "FALSE").upper().startswith("T") for key in ("WvDiffQTF", "WvSumQTF"))
    if waves and qtf:
        refusals.append("second-order kinematics")
    if waves and wave_mod.startswith("6"):
        refusals.append("WaveMod 6")
    if waves and number(ss.get("WvCrntMod"), 0) != 0:
        refusals.append("WvCrntMod 1 or 2")
    if number(ss.get("CurrMod"), 0) == 2:
        refusals.append("CurrMod 2")
    report["spectral_supported"] = not refusals
    report["spectral_refusals"] = refusals
    if spectral and refusals:
        stops.append("WaterKin SEASTATE_SPECTRAL refuses " + ", ".join(refusals))
    exctn_disp = number(values(hd_path).get("ExctnDisp"), 0.0) if hd_path.exists() else 0.0
    if exctn_disp != 0.0 and waves:
        notes.append(f"ExctnDisp {exctn_disp:g}: the WAMIT excitation reads the SeaState surface grid at the "
                     "displaced platform, so keep the grid over the hull and its motion")
    elif not joints and waves:
        notes.append("no Morison members: the hull reads no grid (WAMIT excitation with ExctnDisp = 0 "
                     "uses the components), so with SEASTATE_SPECTRAL the smallest grid (NX = NY = NZ = 2) "
                     "serves")
    if joints and lam_hull:
        hx = max(abs(x) for x, _, _ in joints) + args.margin
        hy = max(abs(y) for _, y, _ in joints) + args.margin
        hz = min(eff, -min(z for _, _, z in joints) + args.margin)
        step = lam_hull / 10.0
        rnx, rny = math.ceil(hx / step) + 1, math.ceil(hy / step) + 1
        rnz = max(2, math.ceil(hz / step) + 1)
        report["hull_only_grid"] = {
            "X_HalfWidth": hx, "Y_HalfWidth": hy, "Z_Depth": hz, "NX": rnx, "NY": rny, "NZ": rnz,
            "memory_gb": grid_memory(rnx, rny, rnz, nsteps, stmod, mcf) / 1e9,
            "startup_peak_gb": args.peak_ratio * grid_memory(rnx, rny, rnz, nsteps, stmod, mcf) / 1e9,
        }
    report["stops"] = stops
    report["notes"] = notes

    print(f"CableDyn pre-flight check of {fst}")
    print(f"  wave route: {report['route']}; SeaState grid NX {nx}, NY {ny}, NZ {nz}, half-widths "
          f"{xhw:g} x {yhw:g} m, depth {zd:g} m; stored {mem / 1e9:.2f} GB, start-up peak about "
          f"{args.peak_ratio * mem / 1e9:.2f} GB")
    if lam_surface:
        kept = report["mid_cell_amplitude_kept"]
        assert isinstance(kept, list)
        s = shown(kept)
        print(f"  shortest wavelength that matters at the surface {lam_surface:.1f} m; midway between grid "
              f"points the {spacing[0]:.1f} m spacing in x keeps {s[0]} and the {spacing[1]:.1f} m spacing "
              f"in y {s[1]} of its amplitude")
        if "peak_wavelength_m" in report:
            p = shown(report["mid_cell_amplitude_kept_peak"])  # type: ignore[arg-type]
            print(f"  at the peak period (wavelength {report['peak_wavelength_m']:.1f} m) they keep {p[0]} in x "
                  f"and {p[1]} in y")
    for entry in lines_out:
        state = "inside" if not entry["outside_axes"] else "outside in " + ", ".join(entry["outside_axes"])
        print(f"  line {entry['line']}: end points {state}")
    hull_state = "inside" if not hull_out else "outside in " + ", ".join(hull_out)
    print(f"  hull joints: {hull_state if joints else 'none (no Morison members)'}")
    print(f"  SEASTATE_SPECTRAL: {'supported' if not refusals else 'refuses ' + ', '.join(refusals)}")
    if "hull_only_grid" in report:
        hg = report["hull_only_grid"]
        assert isinstance(hg, dict)
        print(f"  hull-only grid for SEASTATE_SPECTRAL: X_HalfWidth {hg['X_HalfWidth']:.0f}, Y_HalfWidth "
              f"{hg['Y_HalfWidth']:.0f}, Z_Depth {hg['Z_Depth']:.0f}, NX {hg['NX']}, NY {hg['NY']}, NZ "
              f"{hg['NZ']}: {hg['memory_gb']:.2f} GB, peak {hg['startup_peak_gb']:.2f} GB")
    for note in notes:
        print(f"  note: {note}")
    for stop in stops:
        print(f"  STOP: {stop}")
    if args.json:
        args.json.write_text(json.dumps(report, indent=2), encoding="utf-8")
    return 1 if stops else 0


if __name__ == "__main__":
    sys.exit(main())
