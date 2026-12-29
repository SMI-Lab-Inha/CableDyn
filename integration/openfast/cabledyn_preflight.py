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
  spacing of a tenth of the shortest wavelength, and its memory;
* the intervals of the controller DLL and of OLAF's wake (DLL_DT, DTfvw), which OpenFAST 5.0.1
  requires to be whole multiples of DT when it may repeat a step (NumCrctn > 0 or ModCoupling 3).

The files are read as CableDyn and OpenFAST read them (OpenFAST's GetWords and ChkParseData,
CableDyn's deck sections, option aliases and WaterKin file, SeaState's rules for spreading and
WvCrntMod); what the lines take from SeaState follows the deck's WaterKin, what the hull takes
follows SeaState. The line positions are the end points of each line (its points in the deck;
Coupled points at the platform's reference pose, Body points at their body's; an end above the
still-water level is left out), so a line's sag between them is judged by its deepest end and
the seabed. Run CableDyn for the exact check: the guard tests every node at every step.

usage: cabledyn_preflight.py <case.fst> [--margin M] [--peak-ratio R] [--json out.json]
exit code: 0 when nothing stops the run, 1 when CableDyn would stop it (the wave-grid guard, or an
initialisation check) or OpenFAST would (DLL_DT, DTfvw), 2 on unreadable input or a case that is not a CableDyn one.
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


def get_words(line: str, ignore_quotes: bool = False) -> list[str]:
    """The words of a line as OpenFAST's GetWords splits them: on spaces, tabs, commas and
    semicolons; quotes group a word with spaces unless ignore_quotes (then they separate)."""
    words: list[str] = []
    word = ""
    quoted = False
    for ch in line:
        if ch in "\"'":
            if ignore_quotes or quoted:
                quoted = False
                if word:
                    words.append(word)
                    word = ""
            else:
                quoted = True
            continue
        if ch in ",; \t" and not quoted:
            if word:
                words.append(word)
                word = ""
            continue
        word += ch
    if word:
        words.append(word)
    return words


def value_key(line: str) -> tuple[str, str] | None:
    """The value and the key of a `value key - comment` row (the first two words, a quoted value
    whole); None for a comment or a row with fewer than two words."""
    text = line.strip()
    if not text or text.startswith(("!", "#")):
        return None
    words = get_words(text)
    if len(words) < 2 or set(words[0]) == {"-"}:
        return None  # a separator line (a signed number such as -30 is a value)
    return words[0], words[1]


class Values(dict):
    """An OpenFAST input file's values by name, the names compared without case."""

    def get(self, key: str, default=None):  # type: ignore[override]
        return super().get(key.lower(), default)

    def __getitem__(self, key: str) -> str:
        return super().__getitem__(key.lower())

    def __contains__(self, key: object) -> bool:
        return isinstance(key, str) and super().__contains__(key.lower())


def values(path: Path) -> Values:
    """The values of an OpenFAST input file by name. OpenFAST reads each row's first two words
    (GetWords: separated by spaces, tabs, commas or semicolons) and takes the variable name from
    either of them, without regard to case (ChkParseData): "45 WaveDir", "WaveDir 45" and
    "45, wavedir" all set WaveDir. The first row that names a variable gives its value."""
    out = Values()
    for line in path.read_text(encoding="latin-1").splitlines():
        row = value_key(line)
        if not row:
            continue
        first, second = row
        out.setdefault(second.lower(), first)
        if math.isnan(number(first, math.nan)) and first.lower() not in out:
            # "WaveDir 45": the name first (a word that is not a number)
            super(Values, out).__setitem__(first.lower(), second)
    return out


def flag(raw: str | None) -> bool:
    """A Fortran logical as OpenFAST reads it (list-directed): T, .T., TRUE, .TRUE. and the
    like are true, F, .F., FALSE, .FALSE. false, without regard to case."""
    text = (raw or "").strip().strip("\"'").lstrip(".")
    return text[:1].upper() == "T"


def setting(ss: Values, key: str, glue: Values, default: float) -> float:
    """A SeaState number that may read "default" (the glue code's value, from the .fst)."""
    raw = ss.get(key)
    if raw is None or raw.strip("\"'").upper() == "DEFAULT":
        return number(glue.get(key), default)
    return number(raw, default)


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
    """A number as Fortran reads it (a D exponent too), or default."""
    if raw is None:
        return default
    try:
        return float(raw.strip("\"'").replace("D", "E").replace("d", "e"))
    except ValueError:
        return default


@dataclass
class Deck:
    points: dict[int, tuple[str, float, float, float]] = field(default_factory=dict)
    lines: dict[int, tuple[int, int]] = field(default_factory=dict)
    options: dict[str, str] = field(default_factory=dict)
    # BODIES rows: id -> (attachment, x, y, z, roll, pitch, yaw)
    bodies: dict[int, tuple[str, float, float, float, float, float, float]] = field(default_factory=dict)


# the section names of CableDyn's deck reader (CableDyn_DeckDriver set_section)
SECTIONS = {
    "LINE TYPES": "TYPES", "LINETYPES": "TYPES", "LINE DICTIONARY": "TYPES",
    "BODIES": "BODIES", "BODY": "BODIES",
    "POINTS": "POINTS", "CONNECTION PROPERTIES": "POINTS", "POINT PROPERTIES": "POINTS", "CONNECTS": "POINTS",
    "LINES": "LINES", "LINE PROPERTIES": "LINES",
    "OPTIONS": "OPTIONS", "SOLVER OPTIONS": "OPTIONS",
}
# deck options CableDyn reads under one name (apply_option); the last row of either wins
OPTION_ALIASES = {"wavekin": "waterkin", "wave_grid_check": "wavegridcheck", "wave_kin_tol": "wavekintol",
                  "water_depth": "wtrdpth"}


def strip_comment(raw: str) -> str:
    """A deck row without its comment, as CableDyn's reader strips it (scan_comment): from the
    first # or !, or from a -- that starts a word on a row without a --- rule."""
    cut = len(raw)
    for mark in ("#", "!"):
        at = raw.find(mark)
        if at >= 0:
            cut = min(cut, at)
    if "---" not in raw:
        at = raw.find("--")
        while at >= 0:
            if at == 0 or raw[at - 1] in " \t":
                cut = min(cut, at)
                break
            at = raw.find("--", at + 2)
    return raw[:cut].strip()


def section_name(line: str) -> str | None:
    """The section a header row opens (CableDyn's is_section_header and set_section): any row
    holding --- is a header; its name is the row without dashes, upper case, spaces collapsed.
    A blank name, END, a NEED... marker or an INPUT FILE banner closes the section (""); a
    section the check does not read is named by itself."""
    if "---" not in line:
        return None
    name = " ".join(line.replace("-", " ").upper().split())
    if not name or name == "END" or "NEED" in name or "INPUT FILE" in name:
        return ""
    return SECTIONS.get(name, name)


def read_deck(path: Path) -> Deck:
    """BODIES, POINTS, LINES and OPTIONS of a CableDyn deck (the rows the check needs)."""
    deck = Deck()
    section = ""
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = strip_comment(raw)
        if not line:
            continue
        name = section_name(line)
        if name is not None:
            section = name
            continue
        parts = line.split()
        if section == "POINTS" and parts[0].isdigit() and len(parts) >= 5:
            try:
                deck.points[int(parts[0])] = (parts[1], float(parts[2]), float(parts[3]), float(parts[4]))
            except ValueError:
                continue
        elif section == "BODIES" and parts[0].isdigit() and len(parts) >= 8:
            try:
                deck.bodies[int(parts[0])] = (parts[1], *(float(v) for v in parts[2:8]))  # type: ignore[assignment]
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
                key = row[1].lower()
                deck.options[OPTION_ALIASES.get(key, key)] = row[0]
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


def wave_mod(ss: Values) -> int:
    """SeaState's WaveMod as a number (a regular wave with a phase, 1P#, is 1)."""
    digits = ""
    for ch in (ss.get("WaveMod") or "0").strip("\"'"):
        if not ch.isdigit():
            break
        digits += ch
    return int(digits) if digits else 0


def peak_wavelength(ss: Values, depth: float) -> float | None:
    """The wavelength at the peak period WaveTp (a regular wave, WaveMod 1, or a JONSWAP or
    Pierson-Moskowitz spectrum, WaveMod 2), else None."""
    tp = number(ss.get("WaveTp"), 0.0)
    if tp <= 0.0 or wave_mod(ss) not in (1, 2):
        return None
    return 2.0 * math.pi / wavenumber(2.0 * math.pi / tp, depth)


def shortest_wavelength(ss: Values, depth: float, z: float,
                        components: list[tuple[float, float, float]] | None = None) -> float | None:
    """The shortest wavelength that matters at depth z: the highest frequency (from WvLowCOff to
    WvHiCOff, the band SeaState keeps of a spectrum or of user components) whose spectral density
    there, S(omega) exp(2 k z), is at least 1 % of the peak density in that band. A regular wave
    (WaveMod 1) is its own; white noise (3) reaches WvHiCOff; user components (7, `components` as
    omega, amplitude, direction) are judged from their amplitudes. None where the spectrum is not
    known here (WaveMod 0, 4, 5, 6) or the band keeps nothing."""
    mod = wave_mod(ss)
    lo = number(ss.get("WvLowCOff"), 0.0)
    hi = number(ss.get("WvHiCOff"), 2.0 * math.pi)
    tp = number(ss.get("WaveTp"), 0.0)
    if mod == 1:
        return 2.0 * math.pi / wavenumber(2.0 * math.pi / tp, depth) if tp > 0.0 else None
    if mod == 3:
        return 2.0 * math.pi / wavenumber(hi, depth) if hi > 0.0 else None
    if mod == 7:
        if not components:
            return None
        dens = [(w, a * a * math.exp(2.0 * wavenumber(w, depth) * min(z, 0.0)))
                for w, a, _ in components if w > 0.0 and lo <= w <= hi]
        peak = max((d for _, d in dens), default=0.0)
        if peak <= 0.0:
            return None
        return 2.0 * math.pi / wavenumber(max(w for w, d in dens if d >= 0.01 * peak), depth)
    if mod != 2:
        return None
    hs = number(ss.get("WaveHs"), 0.0)
    if hs <= 0.0 or tp <= 0.0:
        return None
    gamma = peak_shape(ss, hs, tp)
    omegas = [0.05 + 0.005 * i for i in range(2000) if lo <= 0.05 + 0.005 * i <= hi]
    dens = [jonswap(w, hs, tp, gamma) * math.exp(2.0 * wavenumber(w, depth) * min(z, 0.0)) for w in omegas]
    peak = max(dens) if dens else 0.0
    if peak <= 0.0:
        return None
    top = max(w for w, d in zip(omegas, dens) if d >= 0.01 * peak)
    return 2.0 * math.pi / wavenumber(top, depth)


def multi_directional(ss: Values) -> bool:
    """SeaState's WaveMultiDir (SeaState_Input): spreading (WaveDirMod 1) only for WaveMod 2, 3
    or 4, a nonzero WaveDirRange and more than one direction (WaveNDir, an even count raised to
    the next odd one)."""
    if int(number(ss.get("WaveDirMod"), 0)) != 1 or wave_mod(ss) not in (2, 3, 4):
        return False
    if number(ss.get("WaveDirRange"), 0.0) == 0.0:
        return False
    ndir = int(number(ss.get("WaveNDir"), 1))
    return ndir + (1 - ndir % 2) > 1


def user_components(path: Path) -> list[tuple[float, float, float]]:
    """The wave components of a WaveMod 7 file (SeaState WaveComp_ReadFile) as (omega rad/s,
    amplitude m, direction deg): OpenFAST format omega, height, direction (deg), phase (deg); a
    file whose first line starts "source: SEAFileGenerator.exe" holds frequency (Hz),
    amplitude, direction (rad), phase (rad). Rows that are not four numbers are header rows."""
    rows = path.read_text(encoding="latin-1").splitlines()
    sea = bool(rows) and rows[0].startswith("source: SEAFileGenerator.exe")
    out = []
    for row in rows:
        cols = get_words(row, ignore_quotes=True)
        nums = [number(c, math.nan) for c in cols[:4]]
        if len(cols) < 4 or any(math.isnan(v) for v in nums):
            continue
        if sea:
            out.append((2.0 * math.pi * nums[0], nums[1], math.degrees(nums[2])))
        else:
            out.append((nums[0], 0.5 * nums[1], nums[2]))
    return out


EXTERNAL_LIMIT = 256 * 2**20   # bytes of WaveMod 6 data the check reads at most
FIELD_RTOL = 1.0e-5            # CableDyn's CD_WAVEGRID_FIELD_RTOL


def external_varies(root: Path, nx: int, ny: int) -> tuple[bool, bool] | None:
    """Whether the WaveMod 6 kinematics (<root>.Vxi ... .Azi, SeaState UserWaves_Init: 13 header
    lines, then per time step, depth level and y one row of the x values) differ along x and
    along y, as CableDyn judges them (CD_WaveGrid_Field_Varies: by more than 1e-5 of the
    largest magnitude of the velocities, or of the accelerations). None when the files are
    missing or too large to read here."""
    groups = ((".Vxi", ".Vyi", ".Vzi"), (".Axi", ".Ayi", ".Azi"))
    paths = [root.with_name(root.name + ext) for group in groups for ext in group]
    if not all(p.is_file() for p in paths) or sum(p.stat().st_size for p in paths) > EXTERNAL_LIMIT:
        return None
    npy, npx = 2 * ny - 1, 2 * nx - 1
    varies = [False, False]
    for group in groups:
        data = []
        for ext in group:
            rows = root.with_name(root.name + ext).read_text(encoding="latin-1").splitlines()[13:]
            for row in rows:
                if row.strip():
                    vals = [number(w, 0.0) for w in get_words(row, ignore_quotes=True)[:npx]]
                    data.append(vals + [0.0] * (npx - len(vals)))
        if any(not math.isfinite(v) for row in data for v in row):
            return (True, True)
        tol = FIELD_RTOL * max((abs(v) for row in data for v in row), default=0.0)
        for r, row in enumerate(data):
            if any(abs(v - row[0]) > tol for v in row[1:]):
                varies[0] = True
            first = data[r - r % npy]
            if r % npy and any(abs(a - b) > tol for a, b in zip(row, first)):
                varies[1] = True
    return varies[0], varies[1]


def waterkin_flags(deck: Deck, deck_path: Path) -> tuple[bool, bool, str]:
    """Whether the lines take SeaState's waves and current, and the route, from the deck's
    WaterKin (CableDyn_DeckDriver apply_option and read_waterkin_records): no policy, 0 or none,
    a MoorDyn-C mode, SEASTATE or SEASTATE_GRID take both on the grid, SEASTATE_SPECTRAL both
    at the nodes; a WaterKin file (a value with a letter other than an exponent e) takes the
    waves for WaveKinMod 2 or SEASTATE (its line 4) and the current for CurrentMod 2 (line 15)."""
    value = deck.options.get("waterkin", "0")
    low = value.lower()
    if low == "seastate_spectral":
        return True, True, "seastate_spectral"
    if low in ("seastate", "seastate_grid", "none") or not any(c.isalpha() and c not in "eE" for c in value):
        return True, True, "seastate_grid"
    path = deck_path.parent / value
    try:
        rows = path.read_text(encoding="utf-8-sig", errors="replace").splitlines()
        wave_token = (rows[3].split() or [""])[0].strip("\"'").lower()
        current_token = (rows[14].split() or [""])[0]
    except (OSError, IndexError) as error:
        raise CaseError(f"the WaterKin file {path} cannot be read as CableDyn reads it: {error}") from error
    waves = wave_token == "seastate" or number(wave_token, -1) == 2
    current = number(current_token, -1) == 2
    return waves, current, "waterkin_file"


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


COUPLED_TYPES = {"coupled", "vessel", "cpld", "ves"}


def point_position(deck: Deck, pid: int, margin: float, notes: list[str], lid: int) \
        -> tuple[float, float, float, float] | None:
    """A line end's position and its motion margin: a Coupled or Vessel point at its reference
    pose with the margin, a fixed or free point as given, a Body<N> point (a body-frame offset)
    at its body's reference position plus the offset when the body is not rotated (with the
    margin when the body is coupled); None, with a note, for an end the check cannot place."""
    if pid not in deck.points:
        return None
    kind, x, y, z = deck.points[pid]
    low = kind.lower()
    if low.startswith("body"):
        body = deck.bodies.get(int(number(low[4:], 0)))
        if body is None or any(abs(a) > 0.0 for a in body[4:7]):
            notes.append(f"line {lid}: point {pid} sits on {kind}, which is "
                         f"{'missing' if body is None else 'rotated'}; that end is left out of the check")
            return None
        return (body[1] + x, body[2] + y, body[3] + z, margin if body[0].lower() in COUPLED_TYPES else 0.0)
    if low.startswith("turbine"):
        notes.append(f"line {lid}: point {pid} sits on {kind} (FAST.Farm); that end is left out of the check")
        return None
    return (x, y, z, margin if low in COUPLED_TYPES else 0.0)


def module_file(parent: Path, inputs: Values, key: str) -> Path:
    """The file an input names, relative to the file that names it."""
    return parent / (inputs.get(key) or "").strip("\"'")


def step_repeat(fst: Path, f: Values) -> tuple[list[str], list[str]]:
    """What stops OpenFAST 5.0.1 (its CheckStepRepeatDT) and what could not be read. A step may be
    repeated when NumCrctn > 0 or ModCoupling = 3; the Bladed-style DLL and OLAF's wake must then
    be updated at most once per step, so DLL_DT and DTfvw must be whole multiples of DT. A DLL that
    only structural controllers use is not looked for."""
    stops: list[str] = []
    notes: list[str] = []
    glue_dt = number(f.get("DT"), 0.0)
    correcting = number(f.get("NumCrctn"), 0.0) > 0.0
    if glue_dt <= 0.0 or not (correcting or number(f.get("ModCoupling"), 0.0) == 3.0):
        return stops, notes
    condition = f"whole multiple of DT ({glue_dt:g} s), which OpenFAST requires with " + (
        "NumCrctn > 0" if correcting else "ModCoupling = 3")

    if number(f.get("CompServo"), 0.0) == 1.0:
        path = module_file(fst.parent, f, "ServoFile")
        if not path.is_file():
            notes.append(f"the ServoDyn file {path} was not found, so DLL_DT is not checked")
        else:
            srvd = values(path)
            modes = ("PCMode", "YCMode", "VSContrl", "HSSBrMode", "AfCmode", "CCmode")
            if any(number(srvd.get(mode), 0.0) == 5.0 for mode in modes):
                servo_dt = number(srvd.get("DT"), glue_dt)
                dll_dt = number(srvd.get("DLL_DT"), servo_dt)
                if servo_dt > 0.0 and round(dll_dt / servo_dt) % max(round(glue_dt / servo_dt), 1) != 0:
                    stops.append(f"ServoDyn DLL_DT = {dll_dt:g} s is not a {condition}")

    if number(f.get("CompAero"), 0.0) == 2.0:
        path = module_file(fst.parent, f, "AeroFile")
        if not path.is_file():
            notes.append(f"the AeroDyn file {path} was not found, so OLAF's DTfvw is not checked")
            return stops, notes
        aero = values(path)
        if number(aero.get("Wake_Mod", aero.get("WakeMod")), 0.0) == 3.0:
            olaf = module_file(path.parent, aero, "OLAFInputFileName")
            rows = olaf.read_text(encoding="latin-1").splitlines() if olaf.is_file() else []
            # OLAF reads its file by position: two header lines, a section line, IntMethod, DTfvw
            words = get_words(rows[4]) if len(rows) > 4 else []
            if not words:
                notes.append(f"DTfvw could not be read from the OLAF file {olaf}, so it is not checked")
                return stops, notes
            dtfvw = number(words[0], number(aero.get("DTAero"), glue_dt))
            ratio = dtfvw / glue_dt
            if round(ratio) < 1 or abs(ratio - round(ratio)) > 1e-6:
                stops.append(f"OLAF DTfvw = {dtfvw:g} s is not a {condition}")
    return stops, notes


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("fst", type=Path)
    parser.add_argument("--margin", type=float, default=20.0, help="platform motion margin (m)")
    parser.add_argument("--peak-ratio", type=float, default=PEAK_RATIO)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args(argv)
    fst = args.fst
    stops: list[str] = []
    notes: list[str] = []
    try:
        f = values(fst)
        # a case without SeaState (CompSeaSt 0) need not name a SeaState file that exists: its
        # still-water values come from the .fst
        seastate_on = f.get("CompSeaSt") is None or int(number(f.get("CompSeaSt"), 1)) != 0
        ss_path = fst.parent / f["SeaStFile"] if seastate_on else None
        hd_path = fst.parent / f["HydroFile"]
        deck_path = fst.parent / f["MooringFile"]
        ss = values(ss_path) if ss_path is not None else Values()
        deck = read_deck(deck_path)
        joints = hull_joints(hd_path) if hd_path.is_file() else []
        host_wave, host_current, route = waterkin_flags(deck, deck_path)
        step_stops, step_notes = step_repeat(fst, f)
    except (KeyError, OSError, CaseError) as error:
        print(f"cannot read the case: {error}")
        return 2
    if f.get("CompMooring") is not None and int(number(f.get("CompMooring"), 5)) != 5:
        print(f"cannot read the case: CompMooring = {f.get('CompMooring')}, not CableDyn (5)")
        return 2
    if not seastate_on:
        notes.append("CompSeaSt = 0: no SeaState, the lines are in still water and no grid is read")
    depth = setting(ss, "WtrDpth", f, 0.0)
    msl = setting(ss, "MSL2SWL", f, 0.0)
    eff = depth + msl
    xhw = number(ss.get("X_HalfWidth"), 0.0)
    yhw = number(ss.get("Y_HalfWidth"), 0.0)
    zd = setting(ss, "Z_Depth", Values(), eff)
    nx = int(number(ss.get("NX"), 2))
    ny = int(number(ss.get("NY"), 2))
    nz = int(number(ss.get("NZ"), 2))
    dt = number(ss.get("WaveDT"), 0.25)
    tmax = number(ss.get("WaveTMax"), 0.0)
    nsteps = wave_steps(tmax, dt)
    stmod = int(number(ss.get("WaveStMod"), 0))
    mod = wave_mod(ss)
    curr_mod = int(number(ss.get("CurrMod"), 0))
    sea_waves = seastate_on and mod != 0
    sea_current = seastate_on and curr_mod != 0
    ambient = sea_waves or sea_current          # CableDyn's wavefield_is_ambient
    # what the lines take from SeaState (the deck's WaterKin; the guard checks only that)
    line_waves = host_wave and sea_waves
    line_current = host_current and sea_current
    spectral = route == "seastate_spectral"
    multi = multi_directional(ss)
    wave_dir = number(ss.get("WaveDir"), 0.0)
    guard = deck.options.get("wavegridcheck", "error")
    warn_mode = guard.lower() == "warn"
    report: dict[str, object] = {"fst": str(fst), "route": route, "line_waves": line_waves,
                                 "line_current": line_current}

    # what stops CableDyn's initialisation in OpenFAST whatever the grid
    if ambient and (host_wave or host_current) and msl != 0.0:
        stops.append(f"MSL2SWL = {msl:g} m with SeaState waves or current: CableDyn samples SeaState at "
                     "positions relative to the mean sea level, which only MSL2SWL = 0 matches")
    ss_depth = ss.get("WtrDpth")
    if ambient and ss_depth is not None and ss_depth.strip("\"'").upper() != "DEFAULT":
        glue_depth = number(f.get("WtrDpth"), math.nan)
        if not math.isnan(glue_depth) and abs(number(ss_depth, glue_depth) - glue_depth) > 1e-3:
            stops.append(f"SeaState WtrDpth {number(ss_depth, 0.0):g} m differs from the .fst WtrDpth "
                         f"{glue_depth:g} m, which CableDyn refuses")
    if ambient and host_wave != host_current and curr_mod == 2:
        stops.append("the WaterKin file takes SeaState's waves and current separately, which CurrMod 2 "
                      "(a user current) does not allow")

    # what stops OpenFAST itself at initialisation
    stops += step_stops
    notes += step_notes

    # the wave components and their directions, as the guard judges them
    components: list[tuple[float, float, float]] = []
    # WaveMod 6 and 7 read their files only with SeaState on (without it the wave mode reads 0)
    kin_root = ss_path.parent / (ss.get("WvKinFile") or "") if ss_path is not None else fst.parent
    if mod == 7:
        try:
            components = user_components(kin_root)
        except OSError as error:
            print(f"cannot read the case: the WaveMod 7 components: {error}")
            return 2
        # SeaState zeroes the components outside WvLowCOff to WvHiCOff, and CableDyn's check sees
        # only the components left
        lo = number(ss.get("WvLowCOff"), 0.0)
        hi = number(ss.get("WvHiCOff"), 2.0 * math.pi)
        directions = [d for w, a, d in components if a != 0.0 and lo <= w <= hi] or [wave_dir]
        # components along one line, either way (0 and 180 deg), vary along the same axes as one
        # long-crested sea; only headings that differ modulo 180 deg make the sea vary along both
        # (CD_WaveGrid_Coarse_Axes judges each direction modulo 180 deg too)
        multi = multi or any(1e-4 < (d - directions[0]) % 180.0 < 180.0 - 1e-4 for d in directions)
        wave_dir = directions[0]
    else:
        directions = [wave_dir]

    # coverage of the lines (grid route) and of the hull
    def outside(x: float, y: float, z: float, margin: float, waves: bool, current: bool) -> list[str]:
        out: list[str] = []
        if z > 0.0:
            return out  # above the still-water level: no fluid load, and the guard checks wet nodes only
        if waves and abs(x) + margin > xhw:
            out.append("x")
        if waves and abs(y) + margin > yhw:
            out.append("y")
        # depth matters to the waves and to SeaState's current (uniform in x and y); a node
        # below a grid that reaches the seabed is in the seabed
        if (waves or current) and zd < eff - 1e-6 and z < -zd:
            out.append("z")
        return out

    lines_out = []
    # whether a line end lies in the water (at or below the still-water level, as outside() takes
    # it): CableDyn checks the resolution only when a line node samples the water
    wet_end = False
    for lid, (a, b) in sorted(deck.lines.items()):
        ends = [e for e in (point_position(deck, p, args.margin, notes, lid) for p in (a, b)) if e]
        wet_end = wet_end or any(z <= 0.0 for _, _, z, _ in ends)
        problems = sorted({axis for x, y, z, m in ends
                           for axis in outside(x, y, max(z, -eff), m, line_waves, line_current)})
        lines_out.append({"line": lid, "outside_axes": problems})
        if problems and not spectral:
            message = f"line {lid} reaches outside the SeaState grid in {', '.join(problems)}"
            # waveGridCheck warn lets CableDyn run on with a warning, as for the resolution
            (notes if warn_mode else stops).append(message + (" (waveGridCheck warn)" if warn_mode else ""))
    report["lines"] = lines_out
    # the hull reads SeaState as SeaState is set up, whatever the deck takes
    hull_out = sorted({axis for x, y, z in joints
                       for axis in outside(x, y, z, args.margin, sea_waves, sea_current)})
    report["hull_outside_axes"] = hull_out
    if hull_out:
        notes.append(f"hull joints reach outside the SeaState grid in {', '.join(hull_out)} (HydroDyn "
                     "clamps them to the boundary)")

    # resolution across the waves (CableDyn's check_wavefield_resolution, lines on the grid route)
    if line_waves and not spectral and (nx <= 2 or ny <= 2):
        coarse_x = coarse_y = False
        if mod == 6:
            # supplied kinematics: no directions; the data say whether they vary across the axis
            judged = external_varies(kin_root, nx, ny)
            if judged is None:
                notes.append("WaveMod 6: the supplied kinematics could not be read here (missing, or over "
                             f"{EXTERNAL_LIMIT // 2**20} MB), so NX or NY = 2 is not judged; CableDyn judges "
                             "it from the data at initialisation")
            else:
                coarse_x, coarse_y = nx <= 2 and judged[0], ny <= 2 and judged[1]
        else:
            coarse_x = nx <= 2 and (multi or any(not along(d, 2) for d in directions))
            coarse_y = ny <= 2 and (multi or any(not along(d, 1) for d in directions))
        if coarse_x or coarse_y:
            which = " and ".join(a for a, c in (("NX", coarse_x), ("NY", coarse_y)) if c)
            message = f"{which} = 2 under a sea that varies along that axis"
            if not wet_end:
                # CableDyn's check returns when no line node samples the water; with every line
                # end above it, only a line that sags into the water between its ends does
                notes.append(message + ": every line end lies above the still-water level, so CableDyn "
                             "stops only if a line node between its ends is in the water")
            else:
                (notes if warn_mode else stops).append(message + (" (waveGridCheck warn)" if warn_mode else ""))
    # the hull-only grid must resolve its shallowest wetted joint, where the short waves are
    hull_top = min(max((z for _, _, z in joints), default=0.0), 0.0)
    lam_hull = shortest_wavelength(ss, eff, hull_top, components) if sea_waves else None
    lam_surface = shortest_wavelength(ss, eff, 0.0, components) if sea_waves else None
    if sea_waves and lam_surface is None:
        notes.append(f"WaveMod {mod}: the shortest wavelength is not judged here")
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
    mem = grid_memory(nx, ny, nz, nsteps, stmod, mcf) if sea_waves else 0.0
    report["grid_memory_gb"] = mem / 1e9
    report["startup_peak_gb"] = args.peak_ratio * mem / 1e9

    # the spectral route refuses what it cannot reproduce (CableDyn's nwk_setup): the wave items
    # when the lines take SeaState's waves, CurrMod 2 when they take its current. SeaState turns
    # WvCrntMod off without a current (CurrMod 0).
    refusals = []
    waves_taken = sea_waves and host_wave
    if waves_taken and (flag(ss.get("WvDiffQTF")) or flag(ss.get("WvSumQTF"))):
        refusals.append("second-order kinematics")
    if waves_taken and mod == 6:
        refusals.append("WaveMod 6")
    wv_crnt = int(number(ss.get("WvCrntMod"), 0)) if curr_mod != 0 else 0
    if waves_taken and wv_crnt != 0:
        refusals.append("WvCrntMod 1 or 2")
    if host_current and curr_mod == 2:
        refusals.append("CurrMod 2")
    report["spectral_supported"] = not refusals
    report["spectral_refusals"] = refusals
    if spectral and refusals:
        stops.append("WaterKin SEASTATE_SPECTRAL refuses " + ", ".join(refusals))
    exctn_disp = number(values(hd_path).get("ExctnDisp"), 0.0) if hd_path.is_file() else 0.0
    if exctn_disp != 0.0 and sea_waves:
        notes.append(f"ExctnDisp {exctn_disp:g}: the WAMIT excitation reads the SeaState surface grid at the "
                     "displaced platform, so keep the grid over the hull and its motion")
    elif not joints and sea_waves:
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
    print(f"  wave route: {report['route']} (lines take SeaState's waves: {'yes' if line_waves else 'no'}, "
          f"current: {'yes' if line_current else 'no'}); SeaState grid NX {nx}, NY {ny}, NZ {nz}, half-widths "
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
