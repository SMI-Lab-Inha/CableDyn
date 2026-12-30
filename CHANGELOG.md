<!-- SPDX-License-Identifier: Apache-2.0 -->

# Changelog

All notable changes to CableDyn are recorded in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- The wake oscillator (`WAKE OSCILLATOR`) on a line that is partly in still or nearly still water no
  longer drifts away or stops the run. Without flow the wake variable had no restoring term, but the
  line's own motion still drove it and gave it a lift. Where the ambient speed is below half the
  relative speed, the lift now goes with the ambient speed squared, as in Facchinetti et al. (2004),
  the acceleration coupling falls with it, and both vanish in still water. Runs in which the ambient
  speed stays above that limit give the same results as before, bit for bit. A line moved through
  still water without `VIV FRAME` now has no wake lift. The wake rows of the validation cases L3-O and
  L3-K were rerun: the A/D r.m.s. errors of L3-O are 0.088, 0.178 and 0.136 (0.088, 0.177 and 0.132
  before), the r.m.s. tension errors of L3-K move by at most 1.4 %; L3-F is unchanged.

## [0.6.0] - 2026-12-30

### Added

- A `FAILURE` row can break an `EI = 0` line at an arc length: `L<line>@<s>` in the `Point` column, by
  time or by the tension of the segment there. Two pieces with a free end each remain, one on each
  point of the line, and all channels of the line stay defined. It works standalone and in OpenFAST,
  beside finite-EI cables, with correction iterations and checkpoint/restart, and keeps
  `frictionMu`. In Python: `DeckModel.add_line_break`.
- A `FAILURE` row can list a finite-EI cable: at its `FailTime` or `FailTen` the cable lets go of the
  hang-off or of its seabed end, which becomes a free end without force or moment on the host. It works
  in OpenFAST (`CompMooring = 5`), on standalone decks of finite-EI lines and on mixed decks. The
  steps after a release are subdivided to resolve the unloading wave, and the run reports how far.
  Before, a row that lists a cable was refused.
- New deck section `LIMITS`: a breaking load and a minimum bend radius per finite-EI cable. The run
  prints when and where a limit was first passed and the largest tension or smallest radius, and
  its results do not change. `cabledyn.DeckModel.add_limits` writes the rows.
- Seabed friction (`frictionMu`, `frictionMuAxial`, `frictionMuLateral`) on decks with `Connect` or
  `Free` points, `Point3` buoys or a `FAILURE` section, standalone and in OpenFAST, and on `Rigid6`
  and rod decks in the staggered march and in OpenFAST. These decks refused it. A broken line now
  sticks and slips on the seabed, and a `FAILURE` row that never fires leaves the results of the same
  march unchanged. A point with `Mass` or `Vol` has friction under its own footprint, with the lateral
  coefficient. In a current the static balance of `Connect`/`Free` points includes the friction of
  the points and of their lines, so the run starts at rest. The balance of bodies and free rods does
  not. `staticsFriction asLaid` still needs line ends that the static solve holds.

### Changed

- An OpenFAST deck with a `FAILURE` section, finite-EI cables and `frictionMu` has seabed friction on
  its `EI = 0` lines too. In 0.5.3 the coefficient acted on the cables alone there, so the results of
  such a deck change.
- Example `openfast/CableDyn_UMaine_line_failure_cable.dat`: the cable has a weak link at its hang-off
  and watched limits.

## [0.5.3] - 2026-12-29

### Added

- In OpenFAST (`CompMooring = 5`) a `FAILURE` row can break an `EI = 0` line on a deck that also
  holds finite-EI cables, wherever the cables stand in the deck. A row that lists a cable is refused
  by name. The `EI = 0` lines of such a deck run without seabed friction, `frictionMu` acts on the
  cables alone, and a note says so.
- `maxStrain` also guards the finite-EI cables of coupled and mixed decks. Before, a cable drawn far
  beyond its length by a drifting platform was never stopped.
- Example `openfast/CableDyn_UMaine_line_failure_cable.dat`: a chain breaks beside a power cable.
- A completed run names every `FAILURE` row that never fired. A `FailTime` after `TMax` or a
  `FailTen` that was not reached gave an intact-line run without a word.

### Changed

- After a line failure the end channel of the broken line at its loose end (`FairTen<L>` or
  `AnchTen<L>`), its end-node tension channel and the end node of its range graph read zero. They
  reported the force on the lumped end node, whose seabed damping at the landing gave peaks of
  several MN that no part of the line carries and that changed with the mesh. The ends of lines that
  one row detaches together stay joined and keep the former value. The dynamics are unchanged.

### Fixed

- The `FailTen` trigger of a `FAILURE` row compares the end force of the line, the `FairTen` or
  `AnchTen` channel, as MoorDyn does. It read the tension of the end segment, which misses the load
  on half an element: on a chain a row fired late, or not at all when the peak was close to
  `FailTen`.
- The free end of a broken viscoelastic or Syrope line no longer diverges. The end node was
  integrated without the stiffness of these elements, so the run stopped on the plausibility guard
  within a second at `dtM` 0.025 s and above. `Connect` and `Free` points that carry such lines on
  the staggered scheme (every coupled run) diverged from rest in the same way and now hold.
- With `dtM` above the OpenFAST `DT`, the load predictor (`predictLoads`) no longer extrapolates
  across a line failure. For one mooring step after the break it gave the platform the lost line load
  with the opposite sign; the committed loads are now held for that step.

## [0.5.2] - 2026-12-29

### Changed

- The OpenFAST integration targets OpenFAST v5.0.1 (`190ed7ec`) and its r-test (`63be288b`); the
  patches no longer apply to v5.0.0. OpenFAST 5.0.1 changes its own tight-coupling solver, so a
  `CompMooring = 5` and a `CompMooring = 3` model both give slightly different histories than with
  5.0.0; CableDyn's own solution is unchanged. In wind the change can be larger, because 5.0.1 also
  corrects an AeroDyn error (see "Moving from OpenFAST v5.0.0" in the manual).
- The Visual Studio project of the OpenFAST module compiles without `/MP`, as OpenFAST's own
  projects do since v5.0.1.
- MoorDyn-F's `WAVEKIN_RAMPT` option (OpenFAST v5.0.1) is recognised: `0` is accepted, any other
  value stops the run with a message naming it.

### Added

- `WaterKin SEASTATE_SPECTRAL` follows SeaState's `WaveTimeShift`, which it refused before.
- The preflight reports a FAST.Farm `DT_Low` or `DTfvw` that does not fit the CableDyn step.
- A MoorDyn `BODIES` row with two or more nonzero angles prints the order in which CableDyn applies
  them (x-y'-z''). MoorDyn-F applies them as z-y'-x'' since OpenFAST v5.0.1.
- The OpenFAST log warns when SeaState's lowest grid level holds no waves or current because the
  water depth is rounded up in single precision (30.1 m).

### Fixed

- With OpenFAST v5.0.1, nodes that rest on the seabed or sink slightly into it took no current or
  waves from SeaState, whose sampler returns zero below the seabed. They are sampled at the seabed.
- A coupled run with `WaterKin SEASTATE_SPECTRAL` and `CurrMod = 1` stopped at the start in water
  shallower than the reference depth of SeaState's near-surface current.
- A near-surface current with `CurrNSRef = 0` is accepted where SeaState accepts it.
- The CMake build of the OpenFAST module passes the archiver to the CableDyn core, which stopped
  with `CMAKE_AR-NOTFOUND` under a prefixed MinGW toolchain.
- The validation scripts with `VIV AMPLITUDE` drag amplification (Delta Flume, NDP, FLOTANT,
  SJTU oscillatory flow, Southampton catenary) take `CdAmp` from Chaplin et al. (2005, Eq. 4),
  `Cd/Cd0 = 1 + 2.3 s + 1.7 s^2`. That is a global relation: `s` is the r.m.s. cross-flow
  displacement over time and over the whole riser (their Eq. 3), and their data reach `s = 0.5`
  (their Fig. 17a). The scripts apply it locally, node by node, at the local r.m.s.
  `s = (A/D)/sqrt(2)`. A single mode whose antinode A/D is 1 has the overall `s = 0.5`, so the
  table rows beyond A/D 1.0 (1.1-1.5, `CdAmp` 3.82-5.35) were extrapolation. The tables now end
  at A/D 1.0 (`CdAmp` 3.476), which the solver holds above. The rows up to A/D 1.0 are unchanged.
  For a single mode, the span mean of the local factor is within 5 % of Eq. 4 over the whole data
  range. The scripts, their READMEs, `VALIDATION.md` and the driver format say that the relation is
  applied locally. The affected validation records are rerun.

## [0.5.1] - 2026-12-07

### Changed

- The release `openfast.exe` is OpenFAST's double-precision build (the Visual Studio
  `Double_Release` configuration, `Precision: double` in `openfast.exe -v`), as every OpenFAST
  validation of CableDyn and every CMake build of OpenFAST. Up to 0.5.0 it was the
  single-precision `Release` configuration, whose ElastoDyn, AeroDyn and HydroDyn states, meshes and
  outputs carry 7 digits. `release/build_static_windows.ps1 -OpenFASTConfiguration Release` still
  builds the single-precision executable, and the release build checks the precision the
  executable reports.

### Fixed

- Nodal twist with torque–tension coupling and torsional damping (`GJ|K|Bt`): the element at an
  end whose position a host or a motion record prescribes reported a twist that its torque and
  tension did not give. Its damping rate takes the stretch rate `K/GJ dl/dt` from the nodal
  velocities. Along the stretch, the line's stiffest and unresolved motion, the free node's
  velocity rings in the generalised-α recursion after every jump of the prescribed acceleration
  (a spline through a sampled record, a host's extrapolated inputs), while the end node carried
  the exact prescribed velocity. The element took that ringing as a damping torque, which its twist
  cancelled. A dynamic power cable clamped at a floating hull, under its motion, departed from
  `M = GJ τ + K ε` by 16 N·m in its hang-off element against 2.5 N·m in the next, its twist
  fluctuating 2.6 times as much. The end node's position now also runs through the free nodes'
  recursion, and the end element's rate adds the difference of that velocity from the prescribed
  one. The two hang-off elements then agree, and with a resolved motion the correction is of the
  order of `dt²` times the motion's jerk. Torques and loads are unchanged to within the damping
  torque's share. The nodal-twist checkpoint mirror carries the recursion (14 more values), so a
  checkpoint written by 0.5.0 with the nodal twist does not reload.

### Documentation

- The deck format, the OpenFAST page and the FAQ state that a line has twist states only when its
  deck restrains an end in torsion, so twist is an option of a line and off by default; when to
  switch it on, to give it a torsional damping, and what it costs and changes on a coupled
  IEA-15 MW lazy-wave model.

## [0.5.0] - 2026-12-04

### Added

- `OPTIONS SEASTATE_SPECTRAL WaterKin` (OpenFAST): the lines take SeaState's first-order waves from its
  own wave components, evaluated at the line nodes, instead of interpolating its grid. At a grid vertex
  and a wave step the values equal SeaState's grid to the round-off of its single-precision FFT; between
  the vertices they are the sums of the components, not an interpolation, so a sea at any heading, long- or short-crested, needs no grid over the
  lines and SeaState's grid can shrink to the hull. Each node evaluates the components once per wave
  step at its position advanced to the middle of the step and interpolates by cubic Hermite polynomials
  with the exact time derivatives; `OPTIONS waveKinTol` (default `1e-6`) lets each node drop the
  components whose velocity and acceleration variances stay within that fraction of the totals at
  every depth the node reaches, reported per node in `<root>.CD.wavekin.out`; under Wheeler stretching
  the elevation that maps a node's depth keeps, by the same bound, the short waves its kinematics
  drop. Every SeaState stretching mode is reproduced;
  second-order kinematics, `WaveMod = 6`, `WvCrntMod` 1 or 2, `CurrMod = 2` and a `WaveTimeShift` stop
  the run with a message naming `SEASTATE_GRID`, which, like `SEASTATE` and a deck without a WaterKin
  row, keeps the grid. A `CurrMod = 1` current is taken at each node's depth, in the static start as in
  the steps, so neither depends on SeaState's vertical grid. `cabledyn_wavekin_check` (built in the
  OpenFAST tree) compares the two routes at SeaState's grid vertices.

- Every OpenFAST, FAST.Farm and standalone run writes a provenance record, `<RootName>.CD.provenance.json`
  (`<FarmRoot>.FarmCD.provenance.json`, `<out_root>.CD.provenance.json`): JSON of schema
  `cabledyn.provenance/1` with the host, the wave route, the sea (SeaState's `WaveMod`, direction,
  wave step and period, depth, and a fingerprint of its components that identifies the sea exactly),
  the SeaState grid and `waveGridCheck` mode on the grid route, and per deck line the wave-grid guard's
  findings (with the weighted velocity ratio: the rms wave velocity at the line's shallowest node
  outside the grid over that at the surface, from SeaState's components, also given in the guard's
  message) and the variances the node-wise route drops. It is written at the start and replaced, in one
  step, at the end (`complete`, or `stopped` after an error); a checkpoint carries its findings, so a
  restarted run writes the same record but for `restarted_from`. Unknown values are `null`. Under
  `waveGridCheck warn` the coverage check now goes on silently after its one warning, for the record, and
  a restart no longer repeats the warning.

- `integration/openfast/cabledyn_preflight.py` checks an OpenFAST case before it runs: line ends and hull
  joints against the SeaState grid with a margin for the platform motion, `NX` or `NY` = 2 under a sea
  that varies along that axis, the amplitude the grid keeps at the shortest wavelength that matters,
  SeaState's stored memory and start-up peak (about 3 times the stored arrays), and whether
  `SEASTATE_SPECTRAL` takes the case, with a hull-only grid for it. `integration/openfast/cabledyn_logscan.py`
  reads the logs (and provenance records) of many runs and lists per line what the wave-grid guard found.

### Changed

- In OpenFAST, a coupled run whose lines take their wave or current kinematics from the SeaState grid now
  stops when the grid cannot give them those kinematics, where it warned once and ran on. It stops at the
  static start or at the first CableDyn step at which a line node in the water lies outside the grid,
  where SeaState gives it the kinematics of the grid boundary; the message gives the time and, line by
  line, the number of such nodes and the deepest and shallowest of them. It also stops at the start when
  the grid has `NX = 2` or `NY = 2` (three points across that axis) under waves that vary along the axis
  (a long-crested sea not along the other axis, within 1e-4 deg, a short-crested sea, or supplied
  `WaveMod 6` kinematics that differ across the axis, judged from the data) while the lines
  sample the grid in the water: SeaState then interpolates across a large part of a wavelength for every
  line node and hull member, also near a grid line, from which the sea sways the lines.
  A grid with `NY = 2` under waves along x, or `NX = 2` under waves along y, still runs. The new
  `OPTIONS waveGridCheck warn` turns both checks into the former warnings (`error`, the default, stops).
  The r-test `MD_Shared` SeaState file of the OpenFAST tutorial, which covers only the platform, now stops
  until its grid is enlarged as the tutorial describes. Runs that pass the checks give the same results,
  bit for bit.
- In OpenFAST, CableDyn evaluates its output channels only at the steps OpenFAST writes (`DT_Out`, from
  `TStart`) and when it linearizes, as AeroDyn and BeamDyn can, where it evaluated them at every output
  call of every step (two to four per step in the tightly coupled solver). The loads are evaluated as
  before. On the IEA-15 MW lazy-wave cable deck with 17 stations and torsion channels at DT = 0.025 s,
  `DT_Out` = 0.05 s, the channels cost 12.6 s where they cost 53.1 s and the run 10 % less CPU time; the
  `.out` and `.CD.out` are the same as before, bit for bit, also with the mooring supercycled and after a
  restart from a checkpoint. This needs the OpenFAST integration patches of this release.
- The nodal twist of a finite-EI line costs less. Its residual no longer forms the Hessian of the
  torque-tension coupling term, which only the tangent uses. An element's reference twist is taken
  from the last evaluation when every input it reads is the same, bit for bit; in OpenFAST every output
  call moves only the fairlead end, so all elements but the end ones are taken over. On the IEA-15 MW
  lazy-wave cable deck (237 elements, torsion, DT = 0.0125 s, 400 s, operating rotor) the run takes
  9.00 min of CPU time where it took 9.79 min after the change above (11.23 min before both); the
  `.out` and `.CD.out` are the same, bit for bit.

- In OpenFAST, the lines on the SeaState grid route take the wave and current kinematics at their
  positions at the sample time (the end of the CableDyn step): their committed positions advanced by
  their velocity, taken from their last two committed positions. Before, they took them at the
  committed positions of the step's start, one CableDyn step behind (a phase error of k v dtM).
  Grid-route results change at that level, by design: on the r-test chain mooring of the OpenFAST
  tutorial (Hs 6 m, Tp 12 s, 60 s, dtM 0.025 s) the fairlead-tension standard deviations move by less
  than 0.001 % and the tensions by at most 200 N (0.002 standard deviations); on a chain and lazy-wave
  cable mooring at dtM 0.0125 s over 300 s the standard deviations of tension, curvature and twist
  move by less than 0.001 % and the largest differences are at the last printed digit. The wave-grid
  guard and the provenance record check and report the positions sampled, so a node that a step's
  motion carries out of the grid is found at that step. A checkpoint carries the position history, so
  a restarted run continues bit for bit. The node-wise route (`SEASTATE_SPECTRAL`) has advanced its
  nodes this way from the start.

### Fixed

- A Syrope rope at its running maximum had a band of slow strains, up to 9e-7 wide on the shipped table,
  over which its recovered mean tension did not change, so every one of them was a rest point and rounding
  chose the one a static start took. Two starts of the composite example that agreed to 1e-10 gave runs
  that differed by up to 2.3e-4 of the channel maxima. The OWC recovery is now the exact inverse of
  `eps_owc(T) - eps_fast(T)`, where it interpolated the slow strains of the table rows, and the working
  curve meets it at one slow strain. Results of a rope loaded along its OWC change by about the size of
  the former interpolation error (1.4e-4 on the composite example) and no longer depend on the spacing
  of the OWC rows. On the OWC the recovery differs from MoorDyn's, which interpolates the rows.
  A table with a row steeper than the fast spring at the row's start stops with a named error.

- A single-section Syrope line was refused as slack where its chord strain lay below the zero-tension
  strain of its `SYROPE IC` working curve, or its chord was shorter than the line, although its weight sags
  it taut. It now starts as a composite line does, from the curve's alpha. Nine ropes from 39 kN to 236 kN
  agree with an independent elastic catenary to 3.4e-6. A rope that carries no tension still stops with a
  named error.

- A Syrope line whose rest tension is a small part of its past one (a `SYROPE IC` `Tmax0` well above the
  installed tension, as of a polyester mooring line after a storm that loaded it) failed to start when its
  static secants, far below the working curve's tangent along the whole line, did not settle in 50
  iterations. From the thirtieth iteration on, the static start combines the stored solves of the whole line
  (Anderson acceleration); a 644 m rope that stopped at a residual of 1.2e-10 after 50 iterations starts in
  fewer than 40, with the same tensions. Lines that settled in fewer iterations start as before, bit for bit.

## [0.4.3] - 2026-11-20

### Added

- `VIV FRAME` method `cycle`: an optional third column, rows `TypeName Tf [Method]`, `filter` (the
  default) or `cycle`. With `cycle` the frame velocity of a synchronisation type is the mean of the
  node velocity over the window `Tf` plus half its change over it, which drops a component of
  period `Tf` and its harmonics (the cross-flow VIV and the in-line VIV at twice its frequency) and
  passes the slow motion of a towed or floater-driven cable without the first-order filter's lag;
  `Tf` is then one period of the response. The filter's lag leaves the frame faster than the cable
  on a decelerating motion and slower on an accelerating one; on the moving pipe of the frame gate
  the cycle mean follows the imposed velocity within 0.17 % of its amplitude, the filter within
  1.7 %. A ring of 66 samples per node is the new state (step recovery, snapshots, checkpoints; an
  invalid restored state fails closed). `EI = 0` lines and finite-EI cables, standalone and
  coupled; one method per line; rows without the column are unchanged to the bit.

- `OPTIONS CDOutDt` (alias `cd_out_dt`): the interval of the coupled `.CD.out` rows (OpenFAST and
  FAST.Farm), a whole multiple of the CableDyn step; `0`, the default, keeps a row after every
  committed step. A row re-evaluates and writes every deck channel, so on a cable with many
  station channels at a small step the record is a large share of the module's output cost.
  Retries, rewinds and restarts keep the row grid; OpenFAST's own channels follow `DT_Out` as
  before.
- Stochastic VIV band centre: an optional `VIV STOCHASTIC` section, rows `TypeName sigma c
  [Nf [seed]]`, makes the centre `cF` of a line type's synchronisation band the slowly varying
  random process of Ulveseter et al. (2017): `Nf` (default 100) sinusoids of a flat spectrum up to
  `c` times `cF` with standard deviation `sigma`, each advancing at its non-dimensional frequency
  times `U/D` as the shedding phase does, from start phases the seed fixes per node and line (the
  nodes independent). On `EI = 0` lines and finite-EI cables, standalone and coupled, with or
  without in-line VIV. The node's travelled distance `integral U/D dt` is the one new state (step
  recovery, snapshots, checkpoints); a run repeats its realisation, `sigma` 0 leaves runs unchanged
  to the bit. With the article's NDP values the process has the mean `cF` to 2e-6 and the standard
  deviation `sigma` to four digits.
- Rayleigh damping of finite-EI cables: the LINE TYPES EI column takes `EI|-zeta|f1|f2`, the
  damping ratio `zeta` at the two frequencies `f1` and `f2` [Hz]. Beside the bending damping
  `Bb = zeta EI/(pi (f1 + f2))` it adds a mass-proportional transverse damping
  `alpha = 4 pi zeta f1 f2/(f1 + f2)` [1/s], the force `alpha m` on the velocity normal to the
  tangent, so a mode has `zeta(omega) = alpha/(2 omega) + omega Bb/(2 EI)` times its bending share
  for `Bb`: `zeta` at `f1` and `f2` and less between them. Free decays of modes 1 to 3 of a pinned
  cable match this to 0.06 %. The velocity is absolute, so rigid transverse and pendulum motion is
  damped as well (more below `f1`). No new state; exact Jacobians; the work is in `DampPow`; the
  Python deck reader and builder take the form. Existing decks give bit-identical outputs.
- A finite-EI line may end on a `Free` point: the line's free End B, its position free in the
  static equilibrium and the dynamics, with the point's Mass/Vol/CdA/Ca acting on the end node as
  an attachment (a free-hanging cable or riser with a clump). The static solve holds the end on
  the stretched chord first and then releases it; `Point<P>p…` channels read the end node.
  Standalone decks of finite-EI lines without bodies, rods or Connect points, every Free point
  such an end (pinned in bending at both ends, net heavy, from a Coupled/Vessel End A; a torsion
  restraint at one end is noted and not solved); any other deck,
  and host-driven decks, keep their behaviour. The Python deck reader takes the same rule.
- Bending damping of finite-EI cables: the LINE TYPES EI column takes `EI|Bb`, a Kelvin-Voigt
  damping moment `Bb` [N m^2 s] times the curvature rate (in the frame carried with the tangent),
  or `EI|-zeta|f`, the damping ratio of a pure bending mode of frequency `f` (Bb = zeta EI/(pi f)).
  A mode is damped in its bending share, `omega Bb/(2 EI) * EI k^2/(EI k^2 + T)`; free decays of a
  pinned cable match this to 0.05 %. It acts on every dynamic route beside the axial (`BA`) and
  torsional (`GJ|K|Bt`) damping, with exact Jacobians; the Python deck reader and builder take the
  same forms.
- In-line VIV: an optional `VIV` section row `TypeName ClX [alpha]` adds the
  in-line vortex-shedding force of Ulveseter et al. (2018), `1/2 rho D ClX cos(phi_x) U v_n` along
  the relative flow, with its phase slaved to twice the cross-flow one in a band `alpha` (default
  0.15). On the taut line of `examples/viv_taut_cable_inline.dat` the in-line response runs at
  twice the cross-flow frequency, A/D 0.19 against 0.03 with the lift alone, on `EI = 0` lines and
  finite-EI cables alike (within 1 % of each other). Exact Jacobians; the phase is in the
  step-recovery, snapshot and checkpoint state; the Python deck reader and builder take the
  section.
- The higher-harmonic VIV force of Ulveseter et al. (2019): a fourth `VIV` section column `Chh`
  adds `1/2 rho D Chh cos(phi + phi_x) U (t x v_n)`, the lift's form at the sum of the cross-flow
  and in-line phases, on `EI = 0` lines and finite-EI cables. On the in-line example `Chh` 1.0
  raises the quarter-span in-line response at four times the cross-flow frequency fourfold. The
  Python deck reader and builder take the column.
- The cross-flow VIV columns `Cl [dF cF]` may follow the 14-column finite-EI `LINE TYPES` row
  (15 or 17 columns), so a line restrained in torsion can carry VIV; such a row free in torsion
  runs as the 13-column one. The Python deck reader and builder take it.
- Wake-oscillator VIV: an optional `WAKE OSCILLATOR` section row `TypeName CL0 [St [eps [A]]]`
  replaces the synchronisation lift of a type (which keeps `Cl` 0) by the van der Pol wake
  oscillator of Facchinetti et al. (2004) with acceleration coupling (defaults St 0.2, eps 0.3,
  A 12), distributed along finite-EI cables and at the nodes of `EI = 0` lines, standalone and
  coupled. The kernel follows the
  published forced-wake lift magnification within 2 %; on the taut example cable the wake locks
  the cable in at its first mode (A/D 0.58 against 0.10 uncoupled) and the drag and damping take
  out the wake lift's power within 0.3 %; the same line with `EI = 0` locks in within 0.1 % of
  the cable's A/D, at a frequency 0.001 Hz from it. Its state is in the step-recovery, snapshot and
  checkpoint state (on an `EI = 0` line, in the slots of the VIV phase and first motion
  statistic); the Python deck reader and builder take the section.
- Amplitude-dependent VIV coefficients: an optional `VIV AMPLITUDE` section, rows
  `TypeName AD Cv [CdAmp]`, gives a line type a table over the cross-flow amplitude ratio of the
  coefficient `Cv` that replaces its `Cl` and a factor `CdAmp` of its normal drag coefficient, read
  at the amplitude estimate of Thorsen et al. (2016, Eq. 8 and 9) of each node, on `EI = 0` lines
  and finite-EI cables, standalone and coupled. `VIVAmp<L>N<J>` writes the estimate. On the taut
  example line it follows the steady response amplitude within 0.04 % (0.1 % on an `EI = 0`
  line), a falling `Cv` limits the response inside its falling range, and a table with
  `Cv = Cl` and `CdAmp = 1` is the line without it, bit for bit. The estimate is in the step-recovery, snapshot and checkpoint state;
  the Python deck reader and builder take the section.
- Cross-flow damping: an optional `VIV DAMPING` section row `TypeName a b [c]` splits the drag
  of a finite-EI line type about the ambient normal flow: Morison's drag in line, and across it
  the hydrodynamic damping `C_dy = a + b y0/D` of Thorsen et al. (2016) (Eq. 1, `0.31 0.89`) at
  the `VIV AMPLITUDE` estimate `y0`, plus a Morison-form term `c Cdn |w| w_y`, blended to
  Morison's drag in still water, with exact Jacobians. `0 0 1` is Morison's drag
  with the `CdAmp` drag factor on the in-line part alone (the cross-flow VIV motion is not
  damped twice); the quadratic form of Thorsen et al. suits cross-flow-only VIV models. Needs a
  `VIV AMPLITUDE` table; `EI = 0` lines refused; the Python deck reader and builder take the
  section.
- VIV diameter: an optional `VIV DIAMETER` section row `TypeName Dviv` gives the VIV model of a
  line type (shedding frequency, wake frequency and coupling, VIV forces, amplitude ratio) a
  diameter apart from the `Diam` its drag, added mass and buoyancy keep, for buoyancy-module zones
  with ATTACHMENTS, on `EI = 0` lines and finite-EI cables, standalone and coupled. `Dviv` equal to
  `Diam` is the type without it, bit for bit; the Python deck reader and builder take the section.
- Load power channels `VIVPow<L>`, `DragPow<L>` and `DampPow<L>` [W], and `<name><L>N<J>` per
  unit length about a node [W/m]: the power the VIV loads, the drag and the structural damping
  (`BA`, `Bb`) deliver to a line at the committed state, on `EI = 0` lines and finite-EI cables,
  standalone and coupled. Their work closes a cable's energy balance to 0.04 % in free decays
  and VIV runs, and on the locked-in line of `examples/viv_taut_cable_inline.dat` their means
  balance within 0.5 % of the VIV power.
- `cabledyn.viv_response`: the VIV response of a line from its node positions, in the local flow
  frame of every node: cross-flow and in-line amplitude along the span, the response
  frequencies and `f D/U_n`, modal weights (taut-line sines or given shapes), the complex shape
  and its travelling-wave index (Feeny 2008), orbits and the in-line/cross-flow phase
  difference, with a CSV export and plots.
- `cabledyn.section_stress` and `damage_along_arc(..., quantity="section")`: the axial stress at
  points around the section from the tension and the curvature vector on the section axes
  (`CurvX`/`CurvY`), `T/A - E r (kappa_x cos theta + kappa_y sin theta)`, counted point by point
  for the fatigue of biaxial bending; a whirling section, which the two-fibre recovery from the
  curvature magnitude sees as constant, now accumulates its damage.
- `cabledyn.current_steps`: a stepped-current schedule for a VIV study in one run (each speed
  held, then ramped to the next), written as the deck's MoorDyn-C `Currents 2` file, with the
  VIV response of every hold.
- Validation case L3-C (`validation/experiments/chaplin`): the still-water natural frequencies of
  the Delta Flume vertical riser of Chaplin et al. (2005), modes 1-7 at five top tensions, from
  CableDyn's modal analysis with no fitted parameter: 1.87 % high on average over 34 of the 35
  measured values (largest 4.88 %), the 35th, an outlier in the measurements, reported apart.
- Validation case L3-W (`validation/experiments/wang_scr`): cross-flow VIV of the SJTU truncated
  steel catenary riser of Wang et al. (2014) in a 0.2 m/s uniform current, with the coefficient set
  Thorsen et al. (2017) use for it: dominant strain frequency 0.992 Hz against the measured
  1.00 Hz, largest r.m.s. strain 7.3 % above the measured largest, station mean 3.6 % above;
  converged in mesh and time step to 0.2 %.
- Validation case L3-D (`validation/experiments/delta_flume`): cross-flow and in-line VIV of the
  Delta Flume riser in the nine blind-trial stepped-current cases of Chaplin et al. (2005b), with
  one generic coefficient set and the drag amplification on the in-line drag alone, against the
  experimenters' measured envelopes and summaries: dominant mode right in 5 of 9 and within one in
  all, mean in-line displacement within 17 % in 7 of 9, cross-flow amplitude −45 % to +4 %.
- Validation case L3-N (`validation/experiments/ndp_riser`): cross-flow VIV of the NDP 38 m
  high-mode riser of Trim et al. (2005) at its 22 uniform-flow tow speeds, with four coefficient
  sets against the measured maximum r.m.s. cross-flow strain (Thorsen et al. 2016, Fig. 8), the
  dominant frequency and σ/D: the set Ulveseter et al. (2019) fitted to these tests matches strain
  (r.m.s. log error 0.178), frequency and amplitude together; Andersen et al.'s (2024b)
  sheared-flow average 0.186; the generic set, blind, 0.277.
- Validation case L3-F (`validation/experiments/flotant`): VIV of the FLOTANT OD 48 mm
  power-cable specimen of de Wilde et al. (2021) with its 200 kg clump weight at the 40 tow
  speeds, cross-flow and in-line A/D_rms at three stations, with three published coefficient
  sets none of which is fitted to these tests, on a structure identified from the specimen's
  in-air and in-water RAOs. The set of Ulveseter et al. (2019) gives the first cross-flow peak
  (0.755 against 0.776 at mid-length) but responds from a lower speed and releases 1.2 Ur late
  (cross-flow r.m.s. log error 0.731); the generic set is 38 % low at the peak and releases at
  the measured speed (0.594); the wake oscillator of Facchinetti et al. (2004) is 62 % low
  (1.208).
- Validation case L3-Wh (`validation/experiments/wang_scr`): heave-induced cross-flow VIV of
  the L3-W riser in still water, its upper end moved along the measured top trajectory of
  Thorsen et al. (2017, period 5.96 s), with their coefficient set, the strain band-passed as
  Wang et al. (2014) process it. Without a `VIV FRAME` row the dominant frequency is 1.019 Hz
  (measured close to 1 Hz), the largest r.m.s. strain 20.8 % above the measured largest and the
  lower half of the span 1.71 times the measured on average (Thorsen et al.'s model 5.6 % and
  1.44). The heave period is about 6 VIV periods, below the `VIV FRAME` scale separation, and the
  result depends on `Tf` (0.35–1 s): the response falls on a 1.01–1.02 Hz or a 0.88–0.89 Hz
  branch, reported as a sensitivity. The case's script is now `wang_scr_viv.py` for both parts
  (it replaces `wang_scr_uniform_current.py`; the L3-W numbers are unchanged), and its data,
  including Thorsen et al.'s simulated lines, are read by `extract_thorsen2017.py`.
- Validation case L3-O (`validation/experiments/fu_oscillatory`): cross-flow VIV of the SJTU
  flexible cylinder of Fu et al. (2014) moved harmonically through still water (KC 178, U_R,max 4,
  6.5 and 7.9), A/D at mid-span on the acceleration and deceleration paths against the measured
  paths of their Figs. 15-17 (read from the figures by `extract_fu2014.py`), with three published
  coefficient sets and a `VIV FRAME` row. Every run converges through the flow reversals. At
  U_R,max 4 the wake oscillator gives the measured largest A/D (0.280 against 0.286); at 6.5 and
  7.9 every set holds the lock-in while the flow slows, the gap between the paths 2-5 times the
  measured one and the largest A/D 1.3-2.3 times the measured.
- Validation case L3-K (`validation/experiments/chaplin_catenary`): cross-flow VIV of the
  untensioned catenary model riser of Chaplin & King (2018), 5.36 m long with EI 1.3 N m² and
  floor touchdown, at both mass ratios in current of 0.2–1.4 m/s in both directions, with three
  published coefficient sets none of which is fitted to these tests, against the measured mean
  top tension, cross-flow frequencies and straight-part inclination (read from the article's
  figures by `extract_chaplin2018.py`). Every set gives the measured single frequency along the
  span in positive current, at f d/U 0.121 (Ulveseter et al. 2019), 0.138 (generic set) and
  0.17 (wake oscillator) against 0.111; the generic set's drag amplification gives the light
  riser's tension rise (9.8 % r.m.s.) and the heavy riser's inclination in negative current
  (5.0° r.m.s.). The heavy riser's still-water tension is 37 % above the measured with the
  article's geometry, reported as a caveat of the data.
- Theory manual, Published coefficient sets: the VIV coefficient sets of Thorsen et al. (2016,
  2017), Ulveseter et al. (2018), Andersen et al. (2024a, b) and Facchinetti et al. (2004), each
  with its source, its test data and the line-type columns it maps to, and Thorsen et al.'s
  excitation curve as a `VIV AMPLITUDE` table.

- Wake oscillator for moving cables: an optional `VIV FRAME` section, rows `TypeName Tf`, takes
  the free stream of a line type's VIV model relative to the cable's velocity low-pass filtered
  over `Tf` [s] (first order). The wake frequency then follows a cable towed or moved by its
  floater through still water, which the ambient flow alone never made shed. A taut cable towed
  at 0.15 m/s with `Tf` 10 s locks in as the cable held in a 0.15 m/s current (A/D within
  0.6 %); on a held cable `Tf` changes A/D by 0.03 %. On `EI = 0` lines and finite-EI cables,
  the filtered velocity in the step-recovery, snapshot and checkpoint state; `Tf` 0 or no row
  leaves runs unchanged to the bit. The Python deck reader and builder (`viv_frame_tf`) take the
  section.

- The `VIV FRAME` section on the synchronisation model (LINE TYPES `Cl > 0`): `Tf > 0` takes the
  cable's filtered velocity as the frame of the cross-flow and in-line phases (the node's
  velocity relative to it; the shedding speed stays the relative normal speed), of the amplitude
  estimate (and so `Cv` and `CdAmp`) and of the axes and blend of the `VIV DAMPING` split. A cable
  moved through still water had a phase input of zero cross-flow velocity, `y0 = 0`, `Cv(0)`,
  `CdAmp(0)` and Morison's drag. A pipe moved at 0.6 m/s amplitude and 40 s period in still water
  now gives peak A/D 0.811 against 0.818 for the same pipe held in the moving water with the
  amplitude table and damping (0.700 against 0.851 without the row), and 0.713 against 0.712 with
  the lift alone (0.700 against 0.733); a cable towed at 0.15 m/s gives the A/D of the cable held
  in the current with the same row within 0.02 %. On `EI = 0` lines and finite-EI cables, the
  filtered velocity in rows 7-9 of the VIV motion statistics, so in the step-recovery, snapshot
  and checkpoint state; `Tf` 0 or no row leaves runs unchanged to the bit. A VIV FRAME row now
  needs LINE TYPES `Cl > 0` or a WAKE OSCILLATOR row; the Python deck reader and builder follow.

- A long-run check of the VIV synchronisation model (`viv_long_run`, 400 cycles). With every node
  of a finite-EI cable moved across the flow, the shedding phase follows the closed-form solution
  of its equation (Adler's) with an error that grows linearly in time and falls fourfold per
  halving of the step: 0.017 rad after 400 cycles at 100 steps per cycle; inside the
  synchronisation band the phase lag holds to 3e-5 rad. On a taut line locked in, finite-EI and
  `EI = 0`, the load powers close the line's energy balance to 2e-4 of the VIV work at second
  order, and the response amplitude, VIV power and lock-in frequency of the run's two halves agree
  within 0.18 %.

### Changed

- `run_study` (and `cabledyn-study`) with `jobs > 1` runs every case with `OMP_NUM_THREADS=1`
  unless the environment sets it, and `study.json` records the value (`omp_num_threads`). Many
  processes that each start an OpenMP team oversubscribed the cores: 24 lazy-wave runs at 24 jobs
  took 19.1 s with the OpenMP default and 16.7 s with one thread each. The Python manual gives the
  measured batch scaling (13.3 times faster at 24 jobs on a 24-core workstation, 15.1 at 48).
- The load power channels (`VIVPow`, `DragPow`, `DampPow` and their per-length forms) of a line
  evaluate its node powers once per output row instead of once per channel, on finite-EI cables,
  `EI = 0` lines and line systems. Outputs are unchanged to the bit; with the three line totals
  the VIV examples run about 11 % faster (`viv_taut_cable_inline.dat` 2.39 s to 2.14 s; the same
  line with 200 elements at 100 steps per cycle 18.1 s to 16.1 s).
- The output channels of one row evaluate the line-wide values a finite-EI cable's channels
  share once per row instead of once per channel: the element twists and torsion state behind
  every `Twist<L>N<J>`, the node torques of `Torq<L>N<J>`, the section curvature of
  `CurvX`/`CurvY` and the VIV amplitude. This applies to every `CalcOutput` of the OpenFAST
  module (`CompMooring = 5`) and FAST.Farm, their committed-step `.CD.out` row and
  linearization, and to the standalone mixed, multibody and cubic-Hermite routes. A supercycled
  module's `.CD.out` row also takes the channels the same call has just evaluated on the
  committed state. Outputs, `.CD.out`, linearization files and restarts are unchanged to the
  bit. On the IEA-15MW UMaine model with the three chains and a 600-element lazy-wave cable
  restrained in torsion (nine `Twist` and nine `BendMom` channels, `DT = 0.01 s`), `CalcOutput`
  takes 12.3 ms per step instead of 26.6 ms (the channels 1.0 ms instead of 9.9 ms, the `.CD.out`
  row 0.6 ms instead of 5.1 ms), and CableDyn as a whole 26 ms instead of 42 ms.
- `CalcOutput` of the OpenFAST module is cheaper for a finite-EI cable with the nodal twist
  (torsion with polar inertia `Irn`). Its fairlead force and the moment of a rigid end connection
  come from the end element, as without torsion, instead of from an assembly of the whole line:
  the nodal twist's element torques reach a node's rows only from the node's elements. The
  transfer of the current fairlead kinematics before the evaluation no longer checks the twist of
  every element twice ahead of the write, which checks it again (the module reloads its committed
  state on any failure), and the restore after it leaves the cable to the reload of its committed
  state, which rewrites the coupled end, its frames and the twist, instead of transferring the
  committed kinematics first. Outputs, `.CD.out`, linearization files and restarts are unchanged
  to the bit. On the IEA-15MW UMaine model with the three chains and a lazy-wave cable of 184
  elements restrained in torsion (`DT = 0.025 s`), `CalcOutput` takes 1.9 ms per step instead of
  5.1 ms, and the run 26 minutes per simulated hour instead of 32.
- The bending damping of a finite-EI cable (`EI|Bb`, `EI|-zeta|f`) evaluates the second
  derivatives of the curvature only where the position Jacobian needs them, not in every residual
  evaluation. Results are unchanged to the bit; the Delta Flume case 9 deck of
  `validation/experiments/delta_flume` (64 elements, 80 000 steps) runs in 58.6 s instead of
  73.2 s.
- The nodal twist of a finite-EI cable (torsion with polar inertia `Irn`) is cheaper to
  evaluate. Its reference-twist and holonomy Hessians no longer call the run-time library for
  small outer products and skew matrices, and they form only the solid-angle and intermediate
  blocks that are read. A frame-only twist transfer (the OpenFAST output probe on every
  `CalcOutput`, the checkpoint rebuild, linearization) re-bases only the elements at a rigid end
  or at a turned node; the others keep their reference twist, which the evaluation would return
  unchanged. Outputs, `.CD.out` and restarts are unchanged to the bit. On the IEA-15MW
  VolturnUS-S with three chains and a lazy-wave power cable restrained in torsion (one thread),
  simulation CPU per simulated hour fell from 36.5 to 32.5 min (241 elements, `DT = 0.02 s`)
  and from 35.0 to 30.6 min (291 elements, `DT = 0.025 s`).

### Fixed

- The side a finite-EI line leaves its vertical plane to in an in-plane current past the
  pitchfork (the grounded run turned sideways on the seabed) followed the line's heading, not
  the line. The symmetry-breaking cross-flow was taken from the line's local frame, which is
  the identity for any chord without a y component, so a chord along -x took it at +y (to its
  right) and a chord a round-off away from -x at -y (to its left), and a deck rotated by 180
  degrees about the vertical left to the same global side as the original. The cross-flow now
  points to the left of the horizontal chord from the anchor (End B) to the fairlead (End A)
  whatever its heading (+y for a vertical chord, as before), so the rotated deck reaches the
  rotated equilibrium. A deck whose chord points exactly along -x and that reaches this branch
  now leaves to the other side: the mirror image, with the same end forces. The statics matrix
  checks the side of the deck and of its 180-degree rotation, and that a cross current of the
  deck's own picks the side (mirror twins to 1e-6). The theory page states the rule.
- The statics of a finite-EI line through the free surface could fail at isolated currents:
  each Gauss point's hydrodynamic load switched on and off at the surface, so the residual
  jumped and an equilibrium with a point at the waterline had no root (a light lazy-wave cable,
  OD 31 mm, in a cross current solved at 0.399 and 0.401 m/s and failed every static route at
  0.400 m/s, the load stepping stopping at a drag fraction of 0.997). The drag, added mass, wave
  Froude-Krylov load and VIV lift of a Gauss point now carry the immersed fraction of its
  section, linear across one diameter about the surface, with its derivative in the Jacobians.
  Fully submerged points are unchanged to the bit; the full test suite passes unchanged.
- A buoyancy module (an `ATTACHMENTS` row) on a finite-EI line that floats had no static
  position: its buoyancy switched off at its node's height, so its weight in air took it below
  the surface and its weight in water above it, and the static start stopped with an error. Its
  buoyancy, Froude-Krylov force and drag now carry the immersed fraction of the sphere of its
  volume (of its drag area without one), as a Rigid6 body's buoyancy does, continuous with its
  slope through the surface; the statics solve for it in each Newton iterate with its stiffness.
  A 200 kg, 2 m^3 module on a slack cable now floats 0.35 m below the surface and holds that
  height in the march, and rides 1.5 m waves. A module deeper than its sphere's radius is
  unchanged to the bit. In deck waves a node above the instantaneous surface takes the wave
  kinematics at the surface (they were zero there), as a cable's internal waves already did.
- A finite-EI dynamic step at a small time step could fail on a line near rest: the Newton
  residual stagnated just above the tolerance, and the step recovery's smaller steps only raised
  it (a 13 m riser, 64 elements, at rest in a 0.95 m/s current, took the VIV lift at dtM
  1.25e-4 s and stopped at 1.06 times the tolerance; each 4-fold smaller substep raised the
  stagnant residual about 16-fold, to 3.4e4 times the tolerance at 1024 substeps). The inertia
  takes the acceleration `(q - q_n)/(beta dt^2) - ...` from coordinates stored to their last
  bits, so its residual cannot be settled below about `eps sum_j |M_ij| |q_j| / (beta dt^2)`, a
  floor that grows like `dt^-2` and, where the line's inertia sets no force scale, stands above
  the tolerance. As on the `EI = 0` route, an iterate on that floor is now converged: when no
  step length of a fresh Newton correction reduces the residual, the residual is below 1e-4 of
  the force scale and the correction moves no free coordinate by more than `16 eps` times its
  scale. A step that meets the tolerance is unchanged: every example and test deck gives
  bit-identical outputs.
- A finite-EI step could converge to a spurious root with every nodal tangent reversed, and the
  march then failed: a taut 20 m line locked in by the VIV lift, seeded with unit tangents while
  its elements were stretched by 7.6e-5, failed within 13 steps at `rho_inf` 0.8 to 1 at 25 and
  50 steps per VIV cycle (and without the lift too). The tangents' stretch is the line's stiffest
  motion; with little numerical damping its seed offset rang on with a committed acceleration of
  4.9e3 1/s^2, and the constant-acceleration and Newmark guesses carried every tangent across
  zero (by 3.4 and 1.7 of its length), from where Newton converged to the folded root (2.4e8 J of
  strain energy against 3.5 J). A guess that changes the length of a free tangent by more than a
  quarter now holds that tangent at its committed value, and a step that ends with a tangent
  turned by 90 degrees or more fails, so the step recovery re-solves it. The line now runs at
  `rho_inf` 0.5 to 1 and 25 and 50 steps per cycle, with the response of the same line seeded
  at its stretch (largest A/D within 0.1 %, except at `rho_inf` 1 and 25 steps per cycle, where
  the VIV response is resolution-sensitive; see the time-step entry below). Every other step
  starts as before: every example and test deck gives bit-identical outputs.
- A locked-in VIV response converged at first order in the time step, and at `rhoInf` 1 to a
  wrong frequency: the phase of the synchronisation model (and the forcing of the wake
  oscillator) sampled the generalised-alpha acceleration, which is the line's acceleration at
  `t_n + (alpha_m - alpha_f) dt` only and at `rhoInf` 1 carries an undamped alternating mode of
  the integrator. On a taut 20 m line locked in at 0.65 Hz the frequency changed 0.74 %, 0.41 %
  and 0.27 % per halving of the step from 25 to 200 steps per cycle, and at `rhoInf` 1 it
  converged 3.4 % low. The phase now advances by the implicit mid-point rule on the step's
  mid-point motion, its velocity and acceleration the step means of the converged positions and
  velocities, and the lift is predicted with the rate of the previous step's mid-point, a new row
  of the VIV state (two with in-line VIV) carried by the step recovery, snapshots and checkpoints;
  the running mean squares, the in-line phase, the flow frame's and the wake filter's filtered
  velocities and the wake oscillator follow the same mid-point treatment. The response is now
  second order at every `rhoInf` and does not depend on it (limits within 1e-9): the frequency
  is low by about 2.2/n^2 to 3.4/n^2 at n steps per response period (doc/theory.rst; test
  `viv_step_order`). The two VIV example decks change at their default `dtM` and move toward
  their fine-step results (the cross-flow example's mid-span RMS from 0.31 % to 0.02 % off, its
  frequency from 0.15 % to 0.018 %); every other example and test deck gives bit-identical
  outputs. At `rhoInf` 1 from an unbalanced seed (tangent lengths not at the static stretch) the
  response is resolution-sensitive below about 50 steps per cycle; keep `rhoInf` at or below 0.95
  or seed at the stretch.

## [0.4.2] - 2026-11-09

### Added

- OPTION `axialDampingRatio` (`segment` or `mode1`): under `mode1` a negative `BA` is the damping
  ratio of the line's first axial mode, the same on any mesh (BA = 2 zeta EA / omega_1, omega_1
  from the line's sections). `segment`, MoorDyn's damping ratio per segment, stays the default.
- An initialisation note for every line with a negative `BA` per segment: the damping ratio this
  gives the line's first axial mode on its mesh, about zeta pi/(2N) on N elements.
- `VIVphaseSeed zero` starts every VIV phase at zero, the start of MoorDyn-F in OpenFAST v5.0.0,
  which does not carry its phase seed into its state; the default `spread` keeps MoorDyn-C's
  `2 pi i/N`.
- Initialisation notes for a modal analysis about an unstable static state (the line and the
  number of its modes with omega^2 < 0) and for a `Point3` buoy that starts off balance under
  the default `bodyIC static` (the unbalanced force and the distance to the buoy's static
  balance as a `Free` point). The static solve does not place a `Point3` buoy: a 112 t, 259 m^3
  buoy started with 1.5 MN unbalanced and surfaced in 2 s without a word.
- Example decks for cross-flow VIV, the mode-1 axial damping ratio, MoorDyn-C `WaveKin 3` and
  `Currents 2`/`5` files, viscoelastic and Syrope composite legs on an RAO-driven floater, a
  cable shared by two moving floaters, buoyancy modules under a bend stiffener, a sloping
  bathymetry with as-laid friction, torsion with one end free, and the modes of a composite
  line; every shipped deck, those of the `moordynC_*` folders included, now runs in CTest and in
  the example fallback scan.
- Regression tests through the deck driver: one linear sea as deck wave rows, `WaveKin 7` and
  `WaveKin 3` gives one response; the modes of a two-section string match its closed-form
  frequency equation at second order in the element length; a cylindrical bend stiffener
  matches the equivalent cable-and-sleeve section, and a clamped cable's root moment is
  `a sqrt(EI T)`.

### Changed

- The modal analysis (`nModes`) of a long line is many times faster. Its lowest eigenvalues come
  from a shift-invert block Lanczos iteration on the banded Cholesky factor of the stiffness,
  their count certified by the inertia of `K - σM`, instead of the band reduction (LAPACK
  `dsbgvx`), whose time grew with the square of the line length. The 10 modes of a 1024-element
  finite-EI line take 0.14 s instead of 3.7 s; on a 4000-element line 10 modes take 0.5 s
  instead of 55 s and 50 modes 2.9 s instead of 59 s (GNU build, one thread). Shapes and
  frequencies still come from inverse iteration and the quadruple-precision Rayleigh quotient:
  on the same matrices the frequencies agree to 1e-15, and `lazy_wave_modes.dat` writes the same
  frequencies and shapes within 2e-8 of a unit displacement. Short lines, an indefinite or
  singular stiffness, and an iteration that is not certified keep the band reduction. A mode
  whose largest components are equally large (the mirrored nodes of a symmetric line) takes its
  sign from the first of them in node order instead of from round-off.
- The finite-EI dynamic step does less redundant work: band operators are swept over their stored
  rows only, the step mass is summed in one pass, the rigid-end transport tangent and the rigid
  end-connection moment are formed from the rows they need, the element kernels form their
  Gauss-point factors once, and each element kernel is evaluated once for its load and its
  tangent where a tangent follows at the same state. Results are bit-identical; the finite-EI
  example decks run 2-15 % faster.
- The coupled loads of an `EI = 0` line attached at its end nodes are formed from those nodes'
  rows only, and a system stepped on one thread runs its per-line loops without entering an
  OpenMP region. Results are bit-identical; a moored Rigid6 body on three chains runs about 7 %
  faster.
- With `modified_newton True`, a finite-EI cable in the monolithic step of the multibody march
  keeps full Newton: it is stepped again from the same start at every coupling iteration, where
  reuse cost more than it saved (`mixed_body_rods_points.dat` with the option: 7.0 s, now 5.6 s).
  The documented speed trade-off of the option is measured again on the examples.
- A finite-EI static solve whose equilibrium is in axial compression (with `tensile_safety True`)
  stops refining once two passes leave the compression where it was (to 0.1 %), instead of
  splitting elements up to the element budget: a power cable given twice its length fails in 6 s
  instead of 76 s, with the same compression named. Decks that refinement does resolve are
  unchanged (the static matrix and every example give identical outputs).
- The standalone driver runs a line combining `EI = 0` and finite-EI sections as one finite-EI
  cable, as the C API and OpenFAST do, whatever the other lines of the deck; it refused such a
  line unless the deck also had a separate `EI = 0` line. Its results match the C API's stepping
  of the same deck to the digits of the output file.
- The L5 wall-clock records (`validation/performance` and the L5 rows of `VALIDATION.md`) are
  measured again on one host, with the release driver and a GNU build. The new
  `validation/scripts/performance_records.py` builds the lazy-wave span, one-hour mooring and
  tension-only chain models for CableDyn, OrcaFlex, MoorDyn-F and MoorDyn-C, checks each against
  its reference response (the records are written only inside it), times them and writes the
  records.

### Fixed

- A finite-EI dynamic step with bending damping (`EI|Bb`) could fail to converge on a soft line:
  the Newton residual stagnated just above the tolerance (1.06 times it on a 20 m riser on a
  20 kN/m tensioner, EA_eff 4e5 N, 80 elements, Bb 500 N m^2 s, dt 1e-3 s, in VIV), and the
  step recovery's smaller steps only made it worse. The bending damping takes the curvature rate
  from the Newmark velocity, so its forces round at about `Bb gamma/(beta dt) eps |r|/l0^3`,
  which the tolerance's round-off floor (the axial forces' `(EA + BA gamma/(beta dt)) eps
  |r|/l0`) did not cover. The floor now takes the bending forces, `(EI + Bb gamma/(beta dt))
  eps |r|/l0^3`, as well; it binds only where that term is the larger.
- Finite-EI node tension, curvature and bend moment next to the touchdown point: the floor
  reaction of the first grounded node was spread over its grounded half-element alone, wherever
  the touchdown point lay in the touchdown element. The local tension error there fell only at
  the first order with the element length (4.3, 1.9, 1.0 N at 1.6, 0.8, 0.4 m elements on a
  lazy-wave cable at 270 N) and the node outputs stepped as each node grounded or lifted off.
  The touchdown element now takes the reaction of its grounded stretch, from the grounded node
  to the touchdown point located from the two nodes' clearances: the error falls at the second
  order (2.1, 0.7, 0.2 N) and the outputs vary continuously.
- The tangent outputs of a finite-EI line take the line's tangent, the node's Hermite tangent
  DOF, instead of a difference of node positions. At an end clamped by an `END CONNECTIONS`
  `Rigid` row they now give the direction the clamp holds: a cable clamped 15 deg off the
  vertical read 163.8 deg for a 165 deg clamp, and up to 14 deg off where the line bends within
  its first element.
- The VIV lift of a line written fairlead first pointed against MoorDyn's: the node tangent ran
  from End B to End A, which is MoorDyn's model started from the phases plus pi. The lift and the
  `V` line files now match MoorDyn's on either deck order. Where two lock-in branches coexist the
  start can select the other one.
- A negative `BA` of an `EI = 0` line of several sections is resolved with the length, `EA` and
  mass of its own element. It took those of the element at the mirrored position from the other
  end, so the line types of an asymmetric composite line exchanged their axial damping.
- Finite-EI dynamic step at rest under a large axial damping coefficient: the round-off floor of
  the step's force scale left out the axial damping, whose strain rate is formed from the Newmark
  velocity and carries gamma/(beta dtM) times the rounding of the coordinates. A held line damped
  near its first axial mode (`BA` = 2 zeta EA/omega_1, as `mode1 axialDampingRatio` gives, or a
  direct `BA` of that size) stalled at a few times the tolerance and stopped (3 of 30 runs of a
  400 m wire held at rest, `BA` 5e7 to 8e8 N s, `dtM` 0.002 to 0.01 s). The floor now includes
  `BA` gamma/(beta dtM), as the twist floor includes its damping.
- Finite-EI statics on a strongly graded deck mesh: when the route fails on the deck mesh and on
  its uniform refinement, it is repeated on the deck mesh with each element longer than half the
  bending length split to that length. A lazy wave meshed 4 m / 0.9 m / 10 m (sag bend, buoyant
  section, touchdown) failed in an oblique or cross current with "already in axial compression
  without the current", and now agrees with the same deck on 2 m elements.
- The static solve of a finite-EI line in a current named an element-mean axial compression on
  elements longer than half the bending length as a limit of the current (the friction holding
  the grounded run, or the run pushed along the seabed), and on that diagnosis skipped the
  mesh-sequenced route. On such elements the axial force of a stiff line oscillates, so the
  compression names the mesh: the message now says so and how to refine, and the other routes
  still run (a lazy wave on a graded mesh in a 0.2 m/s cross current now solves).
- Static solve of discrete `ATTACHMENTS` in a current across the line's vertical plane: the
  smeared start now carries the attachments' drag as well as their weight, and the attachment
  polish moves both to the nodes. It applied the whole attachment drag to a state without it, and
  on a frictional seabed its Newton solves diverged, so the discrete state was reached only
  through the fallback solves or not at all (a lazy wave with 25 modules in 0.3 m/s across its
  plane). A current along the plane takes the former path.
- Finite-EI statics with discrete `ATTACHMENTS`: a solve of the attachment polish that stalled on
  a residual floor above the tight static tolerance (a few times 1e-8, on a fine or locally
  refined mesh) went on to the fallbacks and halved its load steps until the static start
  failed, although the line's own static solve accepts such a floor at the coupled static
  tolerance 1e-6. A clamped cable arriving at its anchor in a tight bend with one clump failed
  for every clump mass and position tried. The polish now repeats a stalled solve at 1e-6 from
  the same state before its fallbacks, and the run notes the residual of the discrete
  equilibrium when it lies above the tight tolerance.
- Finite-EI statics in a current with a `Rigid` end connection: when the drag load steps stall at
  a limit point, the pseudo-arclength continuation that follows the path around it was skipped
  for a line with a `Rigid` end, so the statics failed where the same line with a stiff
  rotational spring solved (a 3 km cable clamped at its fairlead in 1.1 m/s, folded back past
  its anchor). The continuation now takes a `Rigid` end in the basis of its direction, with the
  transverse components of the end tangent held, as the static solve does.
- Finite-EI statics that restart at full stiffness no longer depend on the line's azimuth. When
  the first stage of the stiffness continuation fails (a clamped end on a mesh too coarse for
  its boundary layer), the energy descent from the seed was cut at a fixed count (1600
  iterations at the default allowance). On a 3.8 km clamped lazy wave that descent takes 1171
  to 1661 iterations depending on the last digits of the input, so turning the deck about the
  vertical failed the statics at 328.3 and 329 deg and solved them elsewhere. Past its allowance
  the descent now runs on while the norm of its residual keeps halving within an allowance, to
  one and a half allowances. The lazy wave solves at all 28 azimuths tried, with the same
  tensions, and the static states of the decks that solved before are unchanged.
- Finite-EI statics: the note "static residual floor above the dynamic tolerance" could report a
  residual below that tolerance (accepted at 6.91e-9 against 1e-8): a polish repeated at the
  coupled static tolerance after the tight one failed can still end below the tight tolerance.
  The note is now printed only when the residual reached lies above it.
- `staticsFriction asLaid` on a bathymetry: the friction reference of a finite-EI line sinks each
  node under the normal load the solver applies at its laid position, with the buoyancy of the
  dry part of a section laid within its radius of the surface (a seabed shallower than the
  cable radius) and the dry weight of an attachment above it. It took the submerged weights, so
  such a run rested off its laid path across a slope (0.8 mm on a 0.5 m cable 0.1 m deep),
  held there by a spurious friction force. The dry-part load is solved by Newton's method with
  halved steps, which converge where full steps cycle between a wholly dry and a wholly wet node
  (a net-buoyant cable on a seabed shallower than its radius).
- `EI = 0` statics: a residual inside the round-off floor of the nodal forces but above the
  relative tolerance was converged only when it stayed flat. Iterates that alternated between two
  values there ran every stage out of iterations, so a line could fail to find its equilibrium or
  find it depending on the last digits of its coordinates (13 of 32 small translations of a
  suspended three-section line in a current failed, as did translated copies of point systems). A
  residual inside the floor that sets no new minimum over three iterations is now converged.
- Static balance of `Connect`/`Free` points, bodies and rods: a step that raised the force
  residual was accepted when the Newton step from it was half the current one. Near the
  slack/taut kink of a line the Newton step can grow again, and the steps then cycled (a
  Connect point between a near-vertical heavy chain and two wires on the seabed: 4e4 N to 6e6 N
  and back, every four steps) until the solve failed from every seed, although an independent
  catenary solution gives the balance. Such a step is now accepted only when the new Newton step
  is also half the shortest of the solve so far.
- Syrope lines of one section: the static start took one secant EA from the working curve at
  the line's mean strain, so where the tension varies along the rope (its weight on a long or
  inclined taut line) the elements away from the mean started off their curve and their slow
  strains settled the line at rest (a 991 m rope moved its fairlead tension by 3.4e-4 in 1 s;
  63 of 125 random Syrope lines drifted by more than 1e-5). Every Syrope element now takes its
  own secant at its own tension, as on a composite line: the same lines start at rest to 1e-6.
  An update that reverses without contracting takes a secant step on the line's response, so a
  strongly concave working curve converges instead of cycling.
- A bend stiffener over an element that two STIFFENERS rows share no longer gives it a negative
  EI: their covered lengths can sum past the element length by round-off, which a soft cable's EI
  (1e-12 N m^2 and below) turned into a negative compliance, and the static solve then failed
  with an internal message. STIFFENERS `RootOD` and `TipOD` are now at most 1e3 m, the bound of a
  line type's `Diam`, in the solver and the Python deck validator.
- C API and Python on a deck of `EI = 0` lines in a current that varies in space (a `profile`
  current, a `Currents 1` table or a steady grid): the lines took the current at the nodes of
  their straight seeds, while the static solve sampled it at its own nodes. The start was not
  the static state's (end loads off by up to 1.7 % of a component), and a line held at rest
  drifted (0.4 % of its fairlead tension and 12 % of a force component in 2 s). The field is
  now sampled at the static nodes and at the step-start nodes before every step, as the
  standalone driver samples it, and a step that does not commit puts back the field it
  replaced; a uniform current is unchanged.
- A time step below 1e-100 s is refused by name (`dtM`, `CableDyn_Step` and the OpenFAST glue
  `DT`): the time integration divides by its square, which overflowed near 1e-155 s inside the
  line solve ("banded model load q/v must be finite", "non-finite Jacobian"). The Python deck
  validator applies the `dtM` bound.
- A `waves` or `current` row overridden by a later one no longer leaves a bound behind: an Airy
  or stream `waves` row after a JONSWAP row was refused for that row's gamma above 1e3, and a
  `profile` current row after a `uniform` one for that row's velocity above 1e3 m/s. The Python
  deck validator now applies the magnitude bounds of these rows (wave height and period, JONSWAP
  gamma, current speed and depth) to the row in effect only, as the solver does, instead of
  refusing a deck for an out-of-range row a later row overrides.
- A finite-EI line type with `MassDenInAir` of zero or less is refused by name
  (`MassDenInAir must be > 0 on a finite-EI line`) instead of failing inside the model build.
- The Python deck validator refuses, as the solver does, `TDP<L>` channels on a standalone deck
  without a seabed, `Point<P>p` channels of a Coupled/Vessel point that only finite-EI lines reach
  on the aggregate and of any point on a standalone multibody march without an `EI = 0` line,
  and a finite-EI line type without mass.
- Python: `CableDyn.channel` and `channels` refuse a token holding a NUL character, which the
  library read only up to the NUL (`"FairTen1\0x"` returned `FairTen1`).
- Documentation: the length the Morison drag is taken over on each path (unstretched on `EI = 0`
  lines, the deformed centreline on finite-EI lines), and how an independent check of the static
  force balance in a current must integrate it. The end reactions of a finite-EI cable at rest
  in a current, pinned or clamped, balance its weight and drag to 2e-8 of the end force; a test
  checks it. The signed frequency of a mode with omega^2 < 0 (`Omega` = -sqrt(|omega^2|),
  `Frequency` = `Omega`/2 pi, period 0) is documented, and a troubleshooting entry covers a long
  line that solves at one orientation and not at another.

### Upgrading

- On finite-EI lines `L<L>N<J>Dec` and `L<L>N<J>Azi`, `FairDecl`/`AnchDecl`, `FairIncl`/`AnchIncl`
  and `FairAngle`/`AnchAngle`, the `Declination`, `Inclination` and `Azimuth` columns of
  `.static.out`, the `Declination` envelope of the range graph and the `line tangent` of the
  initialisation reports (driver, mixed route, C API notes and OpenFAST) change: by up to 3.1 deg
  at the clamped end of `buoy_clamped_cable.dat`, 1.8 deg in the static profile of
  `lozon_gomex80_power_cable_motion.dat` (1.4 deg in `iea15mw_umaine_mixed_cabledyn.dat`, 0.5 deg
  in `torsion_lazy_wave_hangoff_twist.dat`) and 0.6 deg in the `FairIncl1` history of
  `lazy_wave_vessel_motion.dat`, and by 0.2 deg or less on the other finite-EI examples.
  Positions, forces, tensions, curvatures and every `EI = 0` line are unchanged.
- The VIV lift of a line written fairlead first changes direction (see Fixed); a deck run with VIV
  gives MoorDyn's response on either deck order.
- The static tensions of a one-section Syrope line move by up to 3e-4 (relative); the Syrope
  example is unchanged.
- On the C API and Python point route, a deck in a current that varies in space starts from the
  driver's static state and stays at rest when held.

## [0.4.1] - 2026-11-08

### Added

- In-process stepping in moving water (ABI 1.4). On decks with finite-EI lines, bodies or rods
  the C API and Python march a steady deck current (`current`, WaterKin `CurrentMod 1`, MoorDyn-C
  `Currents 1`), in the static start and in every step. A host can instead supply the fluid at
  every line node: `CableDyn_SetHostFluid`, `CableDyn_NFluidNodes`,
  `CableDyn_GetFluidNodePositions` and `CableDyn_UpdateFluidFields`, in Python `set_host_fluid`,
  `n_fluid_nodes`, `fluid_node_positions` and `update_fluid_fields`. The field is sampled and held
  as in the standalone march and in OpenFAST; in current and waves a stepped cable matches the
  standalone driver to the digits of its output.
- `Line.section_curvature()` and the C API quantity `CD_C_LINE_SECTION_CURVATURE` return `CurvX`
  and `CurvY` at every node of a finite-EI line in one evaluation.
- `CableDyn_GetInitNotes` in the C API and `CableDyn.init_notes` in Python: the notes of the last
  deck initialisation on the point route and the aggregate, for a host that does not read the
  standard streams.
- Python: `CableDyn.init_line`, `init_lines` and `calc_output_derivatives` bind the raw-array line
  calls and the load Jacobians of the C API.
- Python: `read_output` reads both tables of `<root>.modes.out` into `NaturalModes` and
  `ModeShapes`; `DriverResult` gains `modes_output` and `read_modes()`.
- Range graphs in coupled OpenFAST runs: the `LINES` `Outputs` flag `r` and `RangeStart` now write
  `<RootName>.CD.Line<L>.range.out` in a single-turbine run, from the committed `dtM` steps of
  `.CD.out`, once per step when OpenFAST retries a step, and across a checkpoint restart. A
  turbine's own instance in FAST.Farm writes `<RootName>.T<n>.CD.Line<L>.range.out`. A FAST.Farm
  shared mooring and the C API reject the flag by name.
- An OpenFAST initialisation note when the deepest interval of the SeaState depth grid exceeds 5 %
  of the depth and a line lies in it: the field is linear there, unlike a deck depth table.
- An initialisation note names the lines that a current can move along a seabed without friction.
- `WaveKin 7`: each row of `wave_frequencies.txt` may carry its own `beta`, as MoorDyn-C reads it,
  so that a component file can describe a short-crested sea; vessel RAOs take each row's heading.
- `WaveRefX` and `WaveRefY` options: the point that an elevation record or a component file
  (`WaterKin WaveKinMod 1`, `WaveKin 3` and `7`) refers to. An extension of CableDyn; default 0, 0.
- CI: a Linux job runs the full test suite on the Prescott OpenBLAS kernel and fails on a fallback
  note in any shipped example deck.

### Changed

- A standalone deck with `TMax 0` no longer needs `dtM`: the static check marches no step, so it
  runs without one on every standalone route and writes the same `t = 0` row as with one. A
  mixed deck that marches no step no longer prints the `dtM` advisory.
- Wave kinematics cost half to a fifth as much, depending on the compiler: on a 298-node line
  in a 4,200 s elevation record of 2,400 components the sum falls from 6.0 to 3.0 ms per step
  in the release build and from 18 to 3.6 ms in a GNU AVX2 build. Results change at round-off.
- `CableDyn_GetLineValues` evaluates the position, velocity, acceleration, tension, curvature,
  bend moment, declination and azimuth of a line in one pass, without a text token per node. The
  values are unchanged bit for bit. A read of `EI = 0` tension was O(n²) and is now linear.
- A coupled run restarts from a checkpoint at any glue step: `ChkptTime` need not be a multiple of
  `dtM`, and the restarted run matches the uninterrupted one bit for bit.
- Range graphs are written when the host reports a completed run, so also at FAST.Farm's last
  whole `DT_Low` and after `CalcSteady`. An earlier run's range graphs are removed as soon as the
  deck is parsed, and a run that stops on an error writes none.
- The Python deck validator reads the files a deck names (WaterKin, the MoorDyn-C kinematics
  files, motion and vessel records, the RAO table, bathymetry, Syrope) and refuses what the solver
  refuses.
- A direction bin below the smallest normal weight holds no energy: its components are exactly
  zero, and a vessel RAO table needs no heading for it.
- The C API refuses the flag `r` on `EI = 0` decks too, which it accepted without writing a file.

### Fixed

- Nodal curvature under a tapered bend stiffener: a node took the stiffness of the softer
  neighbouring element, which steps at every node of a taper, and so overstated the curvature
  by about `h |EI'| / (2 EI)`. It now takes the stiffness `EI(s)` at the node, and the softer
  side only at a real step of the section (the bare tip, stiffener rows that do not match, two
  line types).
- Element curvature under a tapered bend stiffener: the peaks of `.elements.out` and the node
  values of `OutputRecovery element` read the element's interpolation, which bends under one
  stiffness per element. Against the section its curvature is off by the same `h |EI'| / (2 EI)`,
  high where the curvature falls toward the tip and low where it rises. On an element with a
  sleeve they now report the section: the moment over `EI(s)`.
- Curvature and bend moment of a stretched finite-EI line: the node outputs read the conjugate of
  the tangent as the moment, which put `Curv` 2 ε and `BendMom` ε below their definitions.
  `Curv` is now the geometric curvature of the stretched line and `BendMom` the moment that
  balances the forces, `EI κ / (1 + ε)`.
- An `EI = 0` line whose deck chord heads within 45 degrees of +X reported its azimuth in [0, 360)
  instead of (-180, 180] outside the standalone `EI = 0` route: in the C API and Python, on the
  standalone mixed and multibody routes, and in OpenFAST. Its `L<L>N<J>Azi` channels, the
  `Azimuth` column of the static profile and the azimuth of the initialisation summary now follow
  the documented range on every route.
- A solver step retry in OpenFAST works at any `dtM/DT` and matches an unretried step exactly,
  including across a restart; it rebuilt the model at `dtM = DT` and stopped at `dtM > DT`.
- `CalcSteady` with several operating points no longer stops at the second, works at `dtM` larger
  than `DT`, and `.CD.out` and the range graphs run to the end of its run. `-VTKLin` works at `dtM`
  larger than `DT`. Linearisation after `CalcSteady` or after a restart keeps its line states.
- A restart before the first commit keeps a body or rod at its start, and a restart no longer
  rewrites `.CD.static.out`.
- Every initialisation note of a coupled line reaches the console; long lists were cut or dropped.
- The OpenFAST module driver runs a rotating motion in a single-precision build.
- A range-graph file that cannot be written completely is removed instead of left behind.
- A mean level in a MoorDyn-C kinematics file, a non-zero `omega = 0` row of `WaveKin 7` or the
  mean of a `WaveKin 3` record, is added to the elevation alone, as MoorDyn-C does: the wave
  numbers stay those of `WtrDpth` and the stretching maps the water under the total elevation.
  CableDyn took the wave numbers at `WtrDpth` plus the level. With a 0.8 m level in 50 m of water
  and six components in six directions, `WaveKin 7` now matches MoorDyn-C v2.7.2 to 1e-8 instead
  of 7.7e-3 m in elevation and 1 % in velocity. The mean of a WaterKin `WaveKinMod 1` record still
  raises the still-water level; MoorDyn-F drops it.
- The C API messages of `CableDyn_UpdatePointFluidFields` and `CableDyn_CalcOutputDerivatives` on
  the coupled aggregate name its real scope: decks with finite-EI lines, bodies or rods.

### Upgrading

- `Curv`, `CurvX`, `CurvY`, `BendMom` and `StfMom`, and the `Curvature` and `BendMoment` of the
  static profile and the range graphs, change at nodes inside a bend stiffener. Curvature and
  `BendMom` fall by that first-order error, on `lazy_wave_bend_stiffener.dat` by about 5 % on
  0.2 m elements, 4 % on 0.15 m, 2 % on 0.1 m and 0.7 % on 0.05 m; `StfMom` rises by the same
  moment, so the two still add up to the section moment. A line end on a conical root
  changes likewise, and a step between rows on a taper now compares the two stiffnesses at the
  node. Positions, forces, the section moment and every node outside a stiffener are unchanged.
- `PeakCurvature`, `BendMomentAtPeak` and `PeakXi` of `.elements.out`, so `bend_check` and
  `element_range_graph` on that table, change on elements with a stiffener sleeve, and so do
  `Curv`, `CurvX` and `CurvY` under `OutputRecovery element` at their nodes, where they now equal
  the default recovery. The peaks fall by 1.6 / 3.1 / 5.8 % on 0.05 / 0.1 / 0.2 m elements of a
  hang-off whose curvature falls toward the tip, and rise by up to 4.4 % on the 0.15 m elements of
  `lazy_wave_bend_stiffener.dat`, whose curvature rises. Elements without a sleeve are unchanged,
  and `CD_HermiteCable_Dyn_Curvature_Exact` stays the geometric trace.
- `Curv`, `CurvX`, `CurvY`, `BendMom` and `StfMom`, and the `Curvature` and `BendMoment` of the
  static profile and the range graphs, rise on every finite-EI line: curvature by twice the axial
  strain, the moments by the strain, at most 0.024 % and 0.012 % on the examples. `BendMom` equals
  `EI × Curv` only to within the strain. Tension, positions and forces are unchanged, and so are
  `OutputRecovery element` values on elements without a stiffener sleeve.
- Azimuth values of the `EI = 0` lines named above read 360 degrees lower on those routes.
- On a `WaveKin 3` or `WaveKin 7` deck whose mean level is not zero, the elevation away from the
  origin, the fluid velocity and acceleration, and so the loads and every output, change by the
  order of the level over the depth: up to 1 % in velocity at 0.8 m in 50 m. A deck with no mean
  level is unchanged bit for bit.
- OpenFAST checkpoints change format: they carry the range graphs and the input of the last
  commit, so a checkpoint written by an earlier CableDyn cannot be restarted with this one.

## [0.4.0] - 2026-11-04

### Added

- Full torsion of finite-EI lines: in the dynamics a twist angle at every node, with the polar
  inertia `Irn` and torsional damping (`GJ|K|Bt`), so the torque varies along the line and
  travels as a torsional wave; the statics stay condensed. Lines restrained at one end only
  (the other free to twist), lines hanging from a `Fixed` rod end (I-tube, J-tube), `CONTROL`,
  `ATTACHMENTS` and modal analysis all take torsion. Torsional modes match the continuum within
  the lumped-inertia error (2.6e-4 on the first).
- Torque–tension coupling of armoured cables and wire ropes (`GJ|K`: `T = EA ε + K τ`,
  `M = GJ τ + K ε`) in statics, dynamics, linearisation and the tensile audits; `GJ|0` is the
  uncoupled cable bit for bit.
- OpenFAST linearisation with the line dynamics, as MoorDyn-F's: interior node positions and
  velocities of `EI = 0` lines, the free degrees of freedom of finite-EI cables, and the twist
  angles of lines restrained in torsion. On the UMaine chains the reduced stiffness matches
  MoorDyn-F's to 0.1 % and the lowest nine line-mode frequencies to 0.3 %. Replaces the
  quasi-static linearisation without states. A single-precision OpenFAST (the release
  `openfast.exe`) linearises from CableDyn's double-precision loads, as a double-precision one.
- Section-frame curvature channels `CurvX<L>N<J>`/`CurvY<L>N<J>` on finite-EI lines, for the
  fatigue of an armour wire or conductor at a fixed point of the section; the axes follow the
  twist.
- Cross-flow VIV (the Thorsen et al. model of MoorDyn v2, LINE TYPES `Cl`, `dF`, `cF`) on
  `EI = 0` lines and, as a distributed lift, on finite-EI cables, standalone and on the coupled
  routes, with the LINES output flag `V`. Lock-in follows MoorDyn-F to two to three digits.
- Bend stiffeners (`STIFFENERS`): a tapered linear-elastic sleeve over a finite-EI line end;
  a clamped hang-off follows the planar elastica within 0.2 % of the root moment and OrcaFlex
  11.6d's curvature within 0.8 %. Channels `StfMom`, `FairDefl`/`AnchDefl`.
- Finite-EI lines with two moving ends (a cable shared by two floaters, a FAST.Farm shared
  line) standalone, in OpenFAST, FAST.Farm and the C API; and between two objects on the
  multibody march. The retired Cosserat compatibility route no longer runs them.
- `CoupledPinned`/`VesselPinned` bodies in OpenFAST, as MoorDyn-F's coupled pinned body.
- Active line control (`CONTROL`) of Syrope and viscoelastic segments and of finite-EI cables
  restrained in torsion; composite Syrope lines (chain–polyester–chain).
- Deck currents, prescribed motion, torsion and `TURBINES` rows on the standalone mixed
  `EI = 0` + finite-EI deck; MoorDyn-C `Currents 2` and `5` (time-varying and gridded) on the
  standalone routes, identical to MoorDyn-C v2.7.1 at 739 points and times.
- C API host rotations (ABI 1.3, `CableDyn_InitDeckRotating`, `CableDyn_UpdateRotations`,
  `CableDyn_GetCoupledMoments`), so torsion decks and `Rigid` end connections run there; Python
  `init_deck_rotating`.

### Changed

- Coupled OpenFAST runs start from the equilibrium in SeaState's steady current (`CurrMod 1`)
  instead of the still-water shape.
- A finite-EI cable on the coupled aggregate (mixed decks, OpenFAST, FAST.Farm, the C API) steps
  to the deck's `dynamic_solver` tolerance instead of a fixed 5e-3. The looser step gave wrong
  tensions (a fairlead peak of 4.3e5 N against 1.9e4 N) and a coupled cable that did not damp
  out its residual; the routes now agree to 5e-8 of the peak tension.
- A finite-EI cable pinned to a light moving object is coupled implicitly in the multibody step
  (it was explicit and diverged on light objects).
- Waves: `WvHiCOff` (default 0.5 Hz) cuts an elevation record's components, and the wave
  kinematics vectorise (irregular seas 20 to 33 % faster); `WaveKinMod 1` decks run two to four
  times faster.
- Every Intel ifx build uses the value-safe floating-point model (`/fp:precise`) and automatic
  local variables; ifx results change at round-off.
- Syrope lines take the seabed, Morison loads, current, waves, host fluid and VIV.
- The macOS wheel needs macOS 15 or newer on Apple silicon.
- `TURBINES` decks read and turn finite-EI end frames in each turbine's axes, as FAST.Farm does.
- The CableDyn-enabled `openfast.exe` names itself `OpenFAST-v5.0.0-CableDyn-0.4.0`.
- Speed: on the 51 example decks that 0.3.0 also runs, 0.4.0 is 6 % faster (geometric mean of
  the per-deck times; gfortran, one thread), the wave decks 16 to 30 %. Two decks are slower for
  the fixes above: `mixed_body_rods_points` 52 % (the implicit coupling of a pinned cable) and
  `torsion_lazy_wave_hangoff_twist` 25 % (the nodal twist), and a coupled finite-EI cable step
  costs about 38 % more (the deck tolerance).

### Fixed

- Thread safety of the Intel builds: concurrent handles crashed (shared closure trampolines,
  static local storage), and `CableDyn_Close` paused the OpenMP runtime of the whole process.
- Static starts that failed or depended on round-off: a cable whose End A rests on the seabed,
  a lazy wave restrained in torsion in current (at any pretwist, on every BLAS kernel), torsion
  between two bodies, neutral, weightless and straight lines, pinned and attachment-carrying
  cables on bodies and rods.
- Physics: an `EI = 0` line above the still-water level on a deck without a seabed was modelled
  fully submerged (13 % light in air); lines and attachments above the surface now carry their
  dry weight in the static start; the anchor force on a sloped seabed; the static start in a
  sheared current; modal analysis with end connections and attachments.
- OpenFAST: restarts with a finite-EI cable continue bit for bit; Free and pinned objects start
  from their solved acceleration; channel values below 1e-99 no longer print as asterisks.
- Stack overflows of non-static ifx builds and of `FAST.Farm.exe` built with MinGW, and a crash
  of the ifx run-time on a failing `OPEN` of a long path.
- Messages that said something untrue (SeaState kinematics, body/rod start moves, deck current
  source, torsion twist, FAST.Farm `DT_Mooring`), and a coupled deck mixing bodies and rods now
  says where it runs.
- Output files: the driver refuses an output root whose `.modes.out` or `.Line<N>.V.out` would
  overwrite an input; the Python `overwrite` run keeps aside and restores the `.V.out`,
  `.range.out` and `.modes.out` files as well (an existing one now needs `overwrite`);
  `read_output` reads a `.V.out` lift file; a study refuses a case name such as
  `base.Line1.V`, `base.Line1.range` or `base.modes` beside a case `base`; renaming a line in
  `DeckModel` carries its `CurvX`/`CurvY` channels.
- Python deck validation accepts VIV on an EI = 0 line without a seabed (for example in a
  MoorDyn-C `Currents` profile), as the driver does: the line has its still-water drag either way.

### Upgrading

- OpenFAST checkpoints written by 0.3.0 for decks with finite-EI lines restrained in torsion do
  not reload.
- Decks with torsion need the section's real polar inertia `Irn` (the column was unused).
- Results change beyond round-off on decks with torsion, pinned cables on bodies, coupled
  finite-EI cables (the tolerance), coupled runs in a SeaState current (the static start),
  `TURBINES` decks with rotated turbines, elevation records with components above `WvHiCOff`,
  and `EI = 0` lines above the surface without a seabed.

## [0.3.0] - 2026-10-23

### Added

- `pip install cabledyn`: the package is on PyPI, with wheels for Windows x64 and Linux x86-64
  (processors with AVX2) and macOS on Apple silicon that carry the solver library and the
  standalone driver, so it runs decks without the release executables; other platforms build
  from the source distribution. The release wheels are built and smoke-tested in CI and published
  through PyPI Trusted Publishing.
- OpenFAST with `dtM` larger than `DT`: between CableDyn solves the coupled loads are extrapolated
  from the last two solves instead of held (deck `OPTIONS predictLoads`, default `True`). On the
  IEA-15 MW VolturnUS-S at `dtM = 0.1 s` and `DT = 0.025 s` the platform motions differ from a
  `dtM = DT` run by at most 0.12 % of their standard deviation, against 0.42 % held. Runs at
  `dtM = DT` (the default) do not change.
- Initialisation notes, none of which changes results: a `dtM` that resolves a line's axial
  period in fewer than six steps, with the `dtM` that resolves it; and a finite-EI line whose
  grounded elements lock more seabed friction than 15 % of the touchdown tension, with the
  grounded element length that resolves the tension of the laid part.
- `validation/scripts/openfast_supercycle_ab.py`, which scores coupled runs at a coarser `dtM`
  against `dtM = DT` (`VALIDATION.md`, supercycling verification).
- The run-time profile (`CABLEDYN_PROFILE=1`) splits the line and cable steps into their kernels
  and assembly sections, and the OpenFAST `CalcOutput` and SeaState sampling into their parts.

### Changed

- Speed: the Windows release executables are compiled for processors with AVX2 (x86-64-v3:
  Intel Haswell and AMD Excavator or newer), which makes the driver 13-33 % faster on the
  benchmark decks; on an older processor they stop at start with a message naming the missing
  instructions. In OpenFAST, `CalcOutput` no longer evaluates cable reactions it discarded and
  assembles a fairlead reaction from the elements at its node (a 600 s IEA-15 MW run with a
  248-element power cable: 227 s to 194 s). Results change at round-off only.
- A static solve in a current that seabed friction cannot hold fails closed sooner (22 s to
  17.7 s on a 1000 m lazy wave), with the same message.
- The manual explains the mesh dependence of the negative `BA` (damping ratio) form and of
  node-lumped seabed friction, and the measured trade-off of `modified_newton`, which stays off.

### Fixed

- Finite-EI node tension, curvature and bend moment at touchdown understated the last suspended
  node's tension by half an element's floor reaction (5.3 % on a 10 m lazy-wave mesh); the coarse
  mesh now follows a four times finer one within 3 %. End forces and the solution do not change.
- OpenFAST restarts with `dtM` larger than `DT` now continue the run bit for bit (the checkpoint
  carries the held SeaState fields). A checkpoint written by an earlier CableDyn cannot be
  restarted with this one.
- A restore (`CableDyn_RestoreState`, OpenFAST correction iterations) of a finite-EI cable with
  seabed friction now continues bit for bit like the step it repeats.
- The FAQ and the OpenFAST tutorial gave 0.1 s as the default `dtM` in OpenFAST; it is the glue
  `DT`.

## [0.2.0] - 2026-10-20

### Added

- Seabed friction in the static solve toward the as-laid position (`staticsFriction asLaid`,
  with `layAzimuth` and `asLaidTension`), as in OrcaFlex. The default stays `none`, so existing
  decks run as before. A 700 m chain on a 5° slope that the frictionless statics folds 24 m past
  its anchor now holds where it was laid.
- Active tensioning (`CONTROL`) of finite-EI cables in OpenFAST, alone or in a deck with
  `EI = 0` lines.
- Sub-stepping of tension-only (`EI = 0`) lines through fast segment rotation and slack-to-taut
  snaps, on by default (`ei0_substeps auto|off`, `ei0_substep_angle`, `ei0_substep_max`).
  It brings snap-load peaks at coarse time steps closer to converged runs; `off` restores the
  previous results.
- Torsion of finite-EI lines in coupled OpenFAST (`CompMooring = 5`) and FAST.Farm runs.
- `Pinned` and `CoupledPinned`/`VesselPinned` rods in coupled OpenFAST runs.
- Seabed contact for `Free`/`Connect` points and `Point3` buoys: a heavy clump no longer sinks
  through the seabed.
- Anchor uplift channels `AnchFz<L>`, `AnchFH<L>` and `TDP<L>Grd` for drag-anchor checks.
- C ABI 1 minor extension 2 for hosts that drive `Coupled` points (for example CFD solvers):
  `CableDyn_InitDeckAt`, `CableDyn_SaveState`/`CableDyn_RestoreState` and
  `CableDyn_GetCoupledLayout`, with matching Python methods. Existing functions are unchanged.
- `OutputRecovery equilibrium|element` option and the `CD_HermiteCable_Dyn_Curvature_Exact` and
  `CD_HFMF_Curvature_Exact` functions (see Changed).
- Run-time profile of the standalone driver (`CABLEDYN_PROFILE=1`).
- New diagnostics, none of which changes results:
  - run audit of `EI = 0` lines in the standalone driver: tension spikes, fast segment turns
    and unresolved snaps, and a note for `rhoInf` above 0.95;
  - a note when the static state of a finite-EI line is unstable out of its vertical plane;
  - a note when the static layout of an `EI = 0` line folds back on the seabed, naming the
    cause and the remedy;
  - notes for a line stretched far beyond its elastic range and for a section too coarse for
    its line;
  - a warning when line nodes of a coupled OpenFAST run lie outside the SeaState
    wave-kinematics grid.

### Changed

- Finite-EI node tension, curvature and bend moment (and `.t.out` segment tensions) are now
  recovered from nodal equilibrium. On the lazy-wave example the largest tension error falls from
  1552 N to 60 N on its former 87-element mesh, and oscillations near touchdown on a coarse mesh
  are removed. End tensions and positions are unchanged. `OutputRecovery element` restores the
  previous definitions.
- `EI = 0` lines step with a generalised-α force blend, as finite-EI lines do. Tension spikes of
  lines that go slack are gone: a light cable under 3 m heave reported 4.2 MN where converged
  runs give 0.093 MN. Tension statistics of the shipped examples change by at most 0.23 % (mean)
  and 0.9 % (maximum). `False alpha_force_blend` selects the former scheme.
- Active tensioning of `EI = 0` lines follows MoorDyn-F through length ramps: fairlead tensions
  within 0.13 % instead of up to 6.3 %. A command outside MoorDyn-F's bounds stops the run
  instead of printing a warning, and the command acts on the segment at the host-driven
  (fairlead-side) end, as in MoorDyn-F.
- In OpenFAST, a deck without `dtM` now solves every glue step (`dtM = DT`) instead of about
  every 0.1 s, so the mooring loads reach the platform without delay. A deck `dtM` that is a
  multiple of `DT` still trades this for speed (see Known issues).
- The touchdown point (`TDP<L>`) now moves continuously instead of in steps of one element.
- Finite-EI statics refine the mesh locally instead of as a whole, which cuts solve time (for
  example 10.0 s to 0.33 s on a 462-element lazy wave). Decks that do not refine are unchanged.
- The power cable of `examples/iea15mw_umaine_mixed_cabledyn.dat` is re-meshed from 87 to 248
  elements. Its static fairlead tension changes by 0.2 %.
- Faster runs: directional and multi-train wave kinematics (17 %), finite-EI cables clamped to
  bodies or rods (66 %), and decks of `EI = 0` lines (13 %). Results can differ in the last digit
  with the Intel compiler.
- The OpenFAST linearisation check and the FAST.Farm shared-mooring comparison against MoorDyn
  are extended: per-fairlead stiffness agrees to 0.1 % (0.29 % for the transverse term) and
  shared-mooring tension means to 0.02 %.

### Fixed

- Node output channels of a finite-EI line whose mesh the static solve refined now read the
  deck node named, not the same index on the refined mesh.
- Static solves that failed or gave the wrong answer:
  - creased gridded bathymetry (trenches, valleys) now has a static equilibrium;
  - a finite-EI line over a rough, non-planar bathymetry no longer fails on a few centimetres
    of roughness;
  - a 3D finite-EI solve on a coarse mesh no longer stops with "unstable equilibrium";
  - a finite-EI line with `ATTACHMENTS` in a cross current on a frictional seabed now solves.
- The anchor tension of a finite-EI cable laid on the seabed no longer jumps when the line
  moves out of its plane.
- Explicit sub-stepping of free and pinned rods and Rigid6 bodies now accounts for seabed
  contact, free-surface crossing and decks without lines, and seabed friction of rods and
  bodies is applied implicitly (no more chatter on a frictional bed).
- `modified_newton` on `EI = 0` lines rebuilds the tangent as documented.
- Junction end tangent of a tension-only line step that ends right after a fresh tangent
  evaluation.
- Error messages are no longer truncated, and now name the cause and workaround for neutral
  buoyancy, unsupported couplings and anchors below the seabed.
- The development environment excludes OpenBLAS 0.3.34, which crashed the modal tests on some
  AMD CPUs. Results are unchanged.

### Known issues

- In OpenFAST, a deck `dtM` larger than `DT` holds the loads between CableDyn's steps, so they
  reach the platform about `dtM/2` late. The lag matters for stiff (taut or tension-leg)
  moorings and for tension statistics; check such results at a smaller `dtM`. See the note on
  the manual's OpenFAST page.

## [0.1.1] - 2026-10-09

### Added

- Torsion of finite-EI lines in the standalone driver (condensed, quasi-static, uniform torque):
  `END CONNECTIONS` columns `TorsStiffness NxX NxY NxZ [Pretwist]`, a `motionFile` roll column,
  the torque returned to Rigid6 bodies, channels `Torq<L>N<J>`, `Twist<L>N<J>` and `Twist<L>`,
  range-graph columns, `DeckModel` and channel support in Python, and the example
  `torsion_lazy_wave_hangoff_twist.dat`. Validated in VALIDATION.md (Torsion). Routes outside
  its scope, coupled OpenFAST (NLR) runs included, stop with a named error; results without
  torsion are unchanged.

### Changed

- Python: NumPy arrays in the public functions carry explicit element types, and the package
  type-checks under `mypy --strict` on Python 3.10 and on current NumPy. Tests that need the
  native shared library are skipped with a reason when it has not been built.
- The test suite runs in parallel (`ctest -j`) and holds on hosted CI runners: the catenary
  reference solve converges from a robust start on every platform, and the driver-path tests
  check the case-insensitive spelling of an output root only on Windows.

### Fixed

- The standalone driver no longer ends without a word when its process is interrupted or hits a
  fatal fault. Ctrl+C, Ctrl+Break, closing the console window, `SIGINT`, `SIGTERM` and `SIGHUP`
  are reported as `CableDyn_driver: stopped by <cause>`, and an access violation, a stack
  overflow or another fatal fault as `CableDyn_driver: fatal error: <cause>`. Both reports give
  the simulated time of the last committed step, and the exit status is unchanged. On Windows a
  fault report also names the module and offset of the fault and, for an access violation, the
  address read or written. Previously a stack overflow in a Windows GNU build ended the process
  with no message. Every thread that enters an OpenMP parallel region keeps room to report its
  own stack overflow, and on Linux and macOS a hardware fault reaches the handler that was there
  before (the Fortran runtime's backtrace, or the default action and its core dump) with its
  original address and context, and a previous handler runs under its own flags and signal mask;
  a fault signal sent by another process (`kill`) is passed on as sent. A signal the driver was
  started with ignored (for example under `nohup`) stays ignored.
- Every non-zero exit the driver makes itself now ends stderr with the closing line
  `CableDyn_driver: ended with exit code <n>`. A process ended from outside (`taskkill /F`, *End
  task*, `kill -9`) runs none of its own code and cannot report anything; the missing closing
  line now identifies it, since `taskkill /F` leaves exit code 1, the same code as a refused
  input. The driver states this at start, after the banner, in an `Exit status:` line.
  `CableDynDriver.run`, `cabledyn-run` and `cabledyn-study` report such a run as ended early,
  with the time its output reached, instead of relaying the start-up log as the error; with a
  driver that does not write the `Exit status:` line (0.1.0 and earlier), a failure is reported
  with the driver's own text as before. The documentation explains how to recognise each kind of
  early end and warns that `taskkill /IM CableDyn_driver.exe /F` ends every CableDyn run on the
  computer. A run the Fortran runtime ends with its own error (for example when memory runs out)
  is reported as ended with a Fortran runtime error, quoting the runtime's line.
- The static solve of a taut, neutrally buoyant finite-EI line (mass per length equal to
  the displaced mass) no longer depends on the sign of the round-off weight: a line whose
  total weight is below 1e-12 of its axial stiffness is seeded as a straight, uniformly
  stretched line. Previously the catenary seed could fail to close on some platforms.
- Windows builds with gfortran: the `modal` test could stop with a stack overflow on some
  CPUs, because it kept 1.7 MB of dense matrices on the stack. Large test arrays and the
  initialisation workspaces of the coupled aggregate and the C API are now allocated on the
  heap, every executable of such a build reserves a 64 MiB stack, and the new `stack` tests
  run the library on a 1 MiB thread stack. Results are unchanged.
- The static Windows `openfast.exe` compiles the CableDyn adapter with `/heap-arrays:1024`,
  like the CableDyn core, so its run-time-sized arrays no longer use the
  `openfast.exe` stack.
- Builds with gfortran 16 are free of `-Wuninitialized` warnings; the reported values (the
  bounds of unallocated components) were never read.
- The EPUB edition of the manual no longer contains the `.nojekyll` marker file.
- Python: `DeckFile` messages for an `END CONNECTIONS` row name the line, the end and the
  offending value, and the unit of a main-output channel written with leading zeros in its ids
  (`Ten01N04`, `Torq03N4`) is recognised, as the driver accepts such names.
- Torsion: an imposed static twist `Pretwist(B) − Pretwist(A)` above 1000 turns (for example
  a value given in the wrong units) now stops with a message naming the line and the value.
  Before, the static twist ramp could run for millions of stages.
- Torsion: installing a torsion description on a dynamic cable now invalidates its step
  snapshot, as a new end connection does, so a later restore cannot rewind to a state taken
  under the previous loads; a rejected description leaves the cable and its snapshot as they
  were, and ending a cable module also clears its torsion frame. End connections set after
  the torsion, and a torsion director that is not the rigid connection direction, are refused
  by name.
- `END CONNECTIONS` row errors now name the line, the end and the offending value.

### Known issues

- An intermittent access violation in the modal analysis tests has been seen on some hosted
  CI runners with GNU builds that use OpenBLAS 0.3.34. The cause is under investigation. The
  released Windows driver uses reference LAPACK and is not affected.

## [0.1.0] - 2026-10-01

First public release. Deck keywords, Python interfaces, and the C ABI are
versioned but may change before `1.0.0`. The validation evidence for every item
below is in
[VALIDATION.md](https://github.com/SMI-Lab-Inha/CableDyn/blob/main/VALIDATION.md).

### Added

#### Lines and materials

- Geometrically nonlinear tension-only (`EI = 0`) elements for chains, wire ropes,
  and fibre ropes, and cubic-Hermite finite-bending elements for dynamic power
  cables, with continuous centreline curvature and no rotational degrees of
  freedom.
- Linear axial stiffness, Kelvin–Voigt damping, series-Kelvin viscoelasticity, and
  the Syrope polyester working-curve model with load-history initialisation. A
  `SYROPE IC` line starts in the static equilibrium solved on its `Tmax0` working
  curve; `Tmean0` is accepted for MoorDyn compatibility but does not enter the
  state.
- Discrete attachments on finite-EI cables (`ATTACHMENTS`): buoyancy modules and
  clumps (mass, displaced volume, normal and axial drag, added mass) at single arc
  lengths or `first:pitch:last` series, loaded by currents and waves in statics and
  dynamics, standalone and coupled. `EQUIVALENT BUOYANCY` remains the smeared
  alternative.
- Topology: fixed, coupled, free, and connected points; clump weights; rigid bodies
  and rods; finite-stiffness, clamped (`Rigid`), or moment-free cable-end
  connections; line failure; and active unstretched-length control for
  tension-only lines.

#### Statics

- Newton solution with catenary seeding, load continuation, mesh sequencing,
  adaptive meshing, section-interface preservation, and flat or gridded seabed
  contact. The initial condition of every run is the static equilibrium, solved
  directly.
- Tension-only lines are seeded from the exact elastic catenary with
  frictionless-seabed complementarity, by one initialiser shared by the static and
  dynamic routes. Slack, taut, vertical, and finely meshed lines, soft or sloped
  seabeds, and anchors resting on the seabed are covered; compressed branches are
  rejected.
- Finite-EI cables are solved from the exact `EI = 0` catenary by continuation in
  `EI`, with energy-minimising stages and a physical-branch audit (no self-contact,
  stable tangent); `cable_statics` (default `continuation`) selects whether the
  continuation or the mesh-sequenced route runs first. A mesh that cannot resolve
  the equilibrium curvature is refined, graded toward rotationally restrained ends,
  and reported, and a mesh finer than `sqrt(EI/EA)` is named before the solve; a solve
  that stalls on such a mesh stops within seconds. A line too long for its span to hang
  as a catenary (over a flat or uniformly sloped seabed) is solved in the equilibrium its
  bending stiffness holds, reached by walking the anchor back into place from where the
  catenary exists. Over a flat seabed in still water, when that walk fails or reaches a
  state that loops through itself, the bow behind the fairlead is traced instead: the
  anchor starts beyond the fairlead, the grounded run is folded back to its side once it
  reaches it, and the anchor is walked into place. When neither is reached the solve stops
  naming the geometry. With `tensile_safety True` the static refinement of a
  compression stops, naming it, once the compression is the reaction of a held end or a
  refined polish cannot follow it, and a walked bow compressed beyond a tenth of its
  peak tension is rejected before any refinement.
- The frictionless contact of a finite-EI line with a sloped structured seabed acts
  along the surface normal, as for tension-only lines, in statics and dynamics: the
  tension of a grounded run changes along the slope by the weight component.
- A steady current (uniform or a depth profile) enters the static equilibrium,
  including the out-of-plane offset. A finite-EI line whose grounded run the current
  drives into compression is solved out of its plane; a current that leaves a line
  no tension-only equilibrium stops the solve with the compression named; in the
  plane of the line that diagnosis is not repeated on a refined mesh or at a looser
  tolerance, and the drag of the current is evaluated in parallel. A cable
  laid on the seabed with friction reaches its equilibrium in any current direction.
  A very strong current on a frictionless seabed can fold the line back past its
  anchor (a hairpin); that stable equilibrium is kept and a note names it. In a current
  along the plane of the line the equilibrium is selected on the deck mesh coarsened to
  the bending length, so a refined `NumSegs` reaches the same equilibrium, and a planar
  equilibrium that is unstable out of its plane gives way to the stable 3D one.
- Free `Rigid6` bodies, free rods, and `Free`/`Connect` points start at their static
  equilibrium (`bodyIC`, default `static`; `deck bodyIC` keeps the deck pose). The
  solve converges from poor deck poses and never returns an unstable equilibrium.
- A failed initialisation names the line or object, the seeds and solver stages
  tried, and the reason.

#### Dynamics

- Implicit generalised-α integration with consistent structural, hydrodynamic,
  contact, and prescribed-motion terms, and internal step subdivision that never
  commits a partial state.
- Finite-EI cables blend the internal forces of the two step ends
  (`alpha_force_blend`, default `True`); `False alpha_force_blend` selects the
  configuration blend of the journal article.
- Rigid6 bodies, `Point3` buoys, free and pinned rods, and `Free`/`Connect` points
  step monolithically with their lines (`bodyScheme`, default `monolithic`): one
  implicit step with a Newton iteration on the object and point accelerations, each
  line returning its end reaction and condensed end stiffness. Bodies and rods are
  integrated at second order without numerical dissipation. By default
  (`accuracy bodySubstep`) the step is sub-divided to the phase accuracy of the
  stiffest body-mooring mode; `none bodySubstep` takes `dtM` as given.
  `staggered bodyScheme` keeps the staggered predictor-corrector for one release;
  decks with a `motionFile` or a `FAILURE` section, and the OpenFAST and C-API
  coupled routes, use it.
- A finite-EI cable end on a Rigid6 body point or a rod end can be clamped or carry a
  rotational spring; the connection turns with the object and returns its moment to
  it, in statics and dynamics.
- Line modal analysis (`nModes`): natural frequencies and mode shapes of every line
  about its static equilibrium, for `EI = 0` and cubic-Hermite lines, written to
  `<root>.modes.out`, by a banded solver that computes only the requested modes.
- The finite-EI tensile audit (`tensile_safety`) judges the element-mean axial force
  averaged over three elements, the force that enters equilibrium, in the dynamic step
  and in the static contract alike, instead of the pointwise resultant, whose
  oscillation grows with the element length. A coarse mesh whose tensions and
  curvatures are converged is no longer read as compressed or refined for it (the Gulf
  of Mexico 80 m lazy wave under heave passes at 48 elements), and a genuine compression is still
  rejected on every mesh.
- A plausibility guard (`maxStrain`, default `0.5`) stops a run whose `EI = 0` lines
  reach a non-finite state or an element strain beyond the bound.
- After its first steps, a coupled step makes no heap allocation.

#### Environment

- Buoyancy, Morison drag, added mass, Froude–Krylov loading, axial hydrodynamic
  loading, wetting, and current profiles. Finite-EI buoyancy at the free surface
  follows the partial immersion of the circular section.
- Waves: Airy; random-phase `jonswap` seas (`WaveSeed`); ISSC/Pierson–Moskowitz,
  Torsethaugen, and Ochi–Hubble spectra; cos-2s directional spreading
  (`WaveSpreading`, `WaveDirections`); up to 16 superposed wave trains
  (`wavetrain`); Dean stream-function waves (`stream`, `StreamOrder`); and a
  half-cosine wave ramp (`rampTime`).
- MoorDyn-C water kinematics: `WaveKin 3` (`wave_elevation.txt`), `WaveKin 7`
  (`wave_frequencies.txt`), and `Currents 1` (`current_profile.txt`). The other
  MoorDyn-C modes fail closed by name.
- Seabed contact on flat and sloped bathymetry (along the surface normal) with the
  same law in statics and dynamics, and stick-slip seabed friction on `EI = 0` and
  finite-EI lines, isotropic (`frictionMu`) or anisotropic (`frictionMuAxial`,
  `frictionMuLateral`); rods and bodies use a velocity-regularised law. The friction
  state is committed with the step, the snapshots, and the OpenFAST checkpoint.

#### Bodies, rods, and points

- Rigid6 bodies with weight at the centre of gravity, buoyancy at the centre of
  buoyancy, the full rigid-body mass matrix, and hydrostatic restoring (`C44`/`C55`)
  about the body's own axes. MoorDyn v2 14-column `BODIES` rows are read. Buoyancy,
  drag, fluid inertia, and added mass follow the submerged fraction of an equivalent
  sphere (`bodyWetting sphere`, default); `bodyWetting moordyn` and
  `bodyHydro moordyn` reproduce MoorDyn's always-wet body.
- Rigid rods (MoorDyn `ROD TYPES`/`RODS`) with loads integrated over `NumSegs`
  segments, exact wet cross-sections at any tilt, and MoorDyn's end added mass, end
  drag, and end fluid inertia, plus the axial Froude–Krylov force on the end caps.
  `ROD TYPES` columns 6–7 are MoorDyn's `CdEnd CaEnd`; the axial side coefficients
  `CdAx CaAx` are optional columns 8–9. `rodHydro moordyn` reproduces MoorDyn's
  surface-piercing rod moment.
- Rod topologies: rods fixed to a body (`Body<N>`), pinned rods (`Pinned`), rods
  pinned to a body (`Body<N>Pinned`), zero-length rods, the MoorDyn `RODS` attachment
  aliases and `R<N>A`/`R<N>B` line attachments, and decks of bodies and rods without
  lines. One standalone march covers any mix of bodies, rods, points, `EI = 0` lines,
  and finite-EI cables.
- External loads (MoorDyn-F `EXTERNAL LOADS`): constant force and linear or
  quadratic translational damping on Rigid6 bodies, in the global or body frame.
- A `FAILURE` row may detach a line from a free Rigid6 body (standalone), for
  accidental-limit-state runs; the detached end moves as a free point.
- Standalone farm decks: a `TURBINES` section runs FAST.Farm `Turbine<J>` decks in
  the standalone driver, with per-turbine motion records in the `motionFile`.

#### Prescribed motion

- `motionFile` records for coupled points, bodies, and rods.
- 6-DOF vessel motion (`vesselMotion`, about `vesselRef`): position and roll, pitch,
  and yaw in the OrcaFlex `Rz·Ry·Rx` convention or a unit quaternion, with velocities
  and accelerations. Every `Coupled`/`Vessel` point moves rigidly with the vessel,
  and a finite or `Rigid` end connection turns with it.
- RAO-driven vessel motion (`vesselRAO`): a displacement RAO table in the OrcaFlex
  convention, driven by the deck's linear sea (regular, spectral, spread, wave-train,
  or WaterKin) with the same component phases and ramp as the line kinematics.

#### Outputs

- `FairTen`/`AnchTen` and the end-node `Ten<L>N<J>` channels report the line-end
  force, as MoorDyn and OrcaFlex do: the end element's force with axial damping and
  bending shear, plus the end node's share of weight, seabed contact, and drag,
  without the end node's inertia. At rest it is the static end reaction on every
  route. Finite-EI node tensions are segment tensions, as on `EI = 0` lines;
  `.elements.out` keeps the pointwise extrema.
- Body, rod, and point channels with MoorDyn-F names (`Body<N>…`, `Rod<N>…`,
  `Point<P>Fx/Fy/Fz/FH`), standalone and in OpenFAST.
- Range graphs (`LINES` `Outputs` flag `r`): the minimum, maximum, and mean of
  effective tension, curvature, bend moment, declination, and seabed clearance at
  every node, in `<root>.Line<L>.range.out`; `RangeStart` leaves out a start-up
  transient.
- Touchdown channels `TDP<L>s`, `TDP<L>x/y/z`, `TDP<L>Lay`, and `TDP<L>Exc` for a
  line grounded at one end, on every route including OpenFAST.

#### Standalone driver

- `CableDyn_driver` with documented input, output, exit-code, and convergence
  behaviour. Inputs are range-checked on every row, and errors name the deck line.
  Every number in a deck row, an option, or an auxiliary file must be finite and
  not subnormal, input magnitudes are bounded where larger ones would overflow the
  solver (listed in the deck format reference), and line attachments are unquoted
  point ids or rod ends read whole. Non-fatal notes flag an axial start-up shock from
  a prescribed motion, a slack line below its anchor on a deck without a seabed, an
  over-soft `kBot`, time steps or meshes too coarse for a finite-EI line, and a
  static layout folded back past its anchor.
- The initialisation report, standalone and coupled to OpenFAST, prints the fairlead
  end-force vector with its own inclination and the line tangent angles on a separate
  `line tangent` row; the two angles differ by
  the end node's share of the distributed load and, on a finite-EI line, the end
  shear.
- Arguments and file names are read as Unicode. The Windows release executables
  run with UTF-8 as their code page, so decks, outputs, and working folders may be
  named in any script whatever the system locale. The driver opens exactly the named
  file or refuses it with a reason (over-long paths and reserved device names, and,
  in a GNU source build, names the ANSI code page cannot spell). It never overwrites
  an input file and locks its output root.

#### OpenFAST module

- `CompMooring = 5`: mixed mooring and power-cable systems, SeaState kinematics, an
  independent CableDyn time step (the largest multiple of the glue `DT` not exceeding
  it), correction iterations, initial platform offset (`PtfmInit`),
  checkpoint/restart, quasi-static linearisation, active line control, and FAST.Farm
  shared moorings.
- `Coupled`/`Vessel` bodies and rods follow the platform as 6-DOF nodes of the
  coupling mesh and return the force and moment of their lines, hydrostatics,
  SeaState Morison loads, contact, external loads, and inertia. Coupled rods sample
  SeaState along their segments. Free Rigid6 bodies and rods share the deck with
  them and start at their static equilibrium with the platform at `PtfmInit`.
- Discrete cable attachments run on the coupled route with the host's SeaState
  kinematics.
- Linearisation fails closed on a deck with Rigid6 bodies or rods.
- The coupled initialisation report and `<root>.CD.static.out` give the static
  equilibrium, solved before the SeaState kinematics act. The requested `OUTPUTS`
  printed at initialisation, the first `<root>.CD.out` row and the first OpenFAST
  output row give the t = 0 values, which include the SeaState load at t = 0 on the
  line end nodes; the console labels each state.

#### C interface

- Opaque model handles, checked lifecycle calls, fluid-kinematics exchange, motion
  input, load output, and C ABI version 1. Initialisation is thread-safe, and steps
  on distinct handles run concurrently. `CableDyn_Close` releases the calling
  thread's OpenMP worker pool. OpenBLAS uses one thread per calling thread by
  default (`CABLEDYN_BLAS_THREADS`); a Windows GNU build that cannot load OpenBLAS
  fails with a message naming the library and each location tried.
- ABI 1 minor extension 1 (`CableDyn_GetAbiMinor`) adds object queries:
  `CableDyn_NObjects`, `CableDyn_GetObjectInfo`, `CableDyn_GetLineValues`,
  `CableDyn_GetPointState`, `CableDyn_GetBodyState`, `CableDyn_GetRodState`, and
  `CableDyn_EvalChannel`, which read through the evaluator behind the output
  channels.
- `CableDyn_InitDeck` runs decks with finite-EI lines, `Point3` buoys, free `Rigid6`
  bodies, and free, fixed, or pinned rods on the coupled aggregate (still water).

#### Python package (`cabledyn`)

- Native coupling through the C interface and standalone execution
  (`cabledyn-run`), with atomic result replacement on `overwrite=True`.
- Deck validation and loss-aware editing (`cabledyn-deck`), parameter grids, and
  batch studies (`cabledyn-study`) with provenance manifests.
- `DeckModel`: an object model to build and edit decks, with reference-safe rename
  and remove, validated through `DeckFile`.
- Readers for CableDyn, OpenFAST (text and binary), and MoorDyn outputs, including
  the output files of coupled runs. A channel that an OpenFAST OutList repeats is
  kept, the repeats renamed `<name>_2`, `<name>_3`, ... with a warning.
- Post-processing (`cabledyn-post`): run comparison, resampling and zero-phase
  filtering, spectra and coherence, rainflow counting and damage-equivalent ranges,
  block and up-crossing extremes with Gumbel and Weibull fits, and line geometry.
- Fatigue and design checks for moorings and dynamic power cables: S-N and T-N
  curves with the published DNV-RP-C203, DNV-OS-E301, and API RP 2SK constants,
  Palmgren-Miner damage with an optional Goodman correction, damage along the arc,
  lifetime damage over the sea states of a batch study, MBR bend checks, and tension
  checks against MBL.
- Range graphs, touchdown histories, results at a time as arc-length profiles, seabed
  and line-to-line clearance, and per-channel and per-line summary tables.
- In-process object views (`CableDyn.lines`, `points`, `bodies`, `rods`) and
  `channel()` for any output channel.
- `Snapshots`: time-indexed geometry of every object with the seabed and free
  surface, recorded in-process or collected from driver output files, stored as
  `.npz`, and played by `animate()` in Matplotlib.

#### Examples, validation, and distribution

- Examples: catenary, taut, and semi-taut moorings; synthetic ropes; connected
  objects; bodies and rods; regular and irregular forcing; vessel motion; the IEA
  15 MW VolturnUS-S platform; and the 80, 200, and 800 m reference lazy-wave power
  cables. The 80 m cable under prescribed heave runs on 64 elements, within 0.5 % of a
  1024-element solution in fairlead tension and peak curvature, in under a second.
- Validation record: analytical tests, comparisons with MoorDyn and OrcaFlex, the
  Holcombe lazy-wave and Bergdahl dynamic-chain experiments, coupled OpenFAST tests,
  refinement studies, performance measurements, and the reproduction of the journal
  article
  ([validation/PAPER_REPRODUCTION.md](https://github.com/SMI-Lab-Inha/CableDyn/blob/main/validation/PAPER_REPRODUCTION.md)).
  OrcaFlex comparisons are kept as the summary values the tests check; the scripts
  that regenerate the full OrcaFlex output for licence holders are included.
- Acknowledgements of MoorDyn, OpenFAST, and OrcaFlex in the README and the manual.
- Statically linked Windows executables (`CableDyn_driver.exe`, `openfast.exe`)
  built with Intel IFX against the reference LAPACK/BLAS; Python wheel and source
  distribution; SHA-256 checksums; a Sphinx user manual; and cross-platform
  continuous integration.

### Fixed

Corrections made during the pre-release review.

- `EXTERNAL LOADS` reads the MoorDyn-F column order `ID Object Fext Blin Bquad CSys`.
  Rows with `CSys` in the third column are still read, and several rows on one object
  add up. IDs run 1, 2, 3, … in row order. A row on a `Point3` body stops with an
  error (external loads apply to Rigid6 bodies only).
- On the coupled OpenFAST route, a deck `waves` option stops with an error, because the
  host's SeaState supplies the waves. A deck `current` is kept as a steady current only on a
  single-turbine, pure `EI = 0` deck without Rigid6 bodies or rods whose SeaState carries no
  waves or current; otherwise it stops with an error. `DeckFile(caller_driven=True)` in the
  Python package applies the parts of this rule that the deck alone decides.
- The `EI = 0` element tension behind the `Ten` channels, range graphs and line tension
  files includes the axial Kelvin–Voigt (`BA`) share, as the end forces already did.
- On sloped bathymetry, `EI = 0` seabed damping and the friction capacity act along the
  floor normal, as on the finite-EI path; a level floor is unchanged.
- The static drag continuation follows its path in one consistent metric near a limit
  point.
- A coupled step that fails after the body and rod update returns bodies and rods,
  as well as lines, to the start of the step. `CableDyn_Step` reports
  `converged = stalled = false` and `n_iter = 0` for any step that does not commit, on
  every route. `CableDyn_EvalChannel` accepts a buffer length with an embedded `NUL`.
- Checkpoint restart and linearisation rebuild from a temporary deck copy written
  beside the `MooringFile` and removed after use, so the files the deck names
  (bathymetry, WaterKin, Syrope tables) resolve as in the original run. The OpenFAST
  module says at initialisation that it provides no VTK visualisation meshes.
- A very large `WaveComponents` × `WaveDirections` request is rejected instead of
  overflowing the component count.
- `OPTION nModes` on a deck that mixes `EI = 0` and finite-EI lines stops with a named
  error; that route writes no modal files.
- MoorDyn friction keywords (`mu_kT`, `mu_kA`, `mc`, `cv`, `FricDamp`,
  `StatDynFricScale`), `CoupledPinned`/`VesselPinned` rods, `N0` line-node channels and
  numbers with a sign inside the mantissa fail with a named error. A relative
  `WaveKinFile` is resolved against the deck folder first, as in MoorDyn-F, then the
  WaterKin file's folder.
- Python: `tension_check` takes `strength_factor` (default 0.95, exported as
  `DNV_OS_E301_STRENGTH_FACTOR`); an `analysis` or `consequence_class` argument that
  does not belong to the chosen standard is rejected.
- Python: `RangeGraph.line_id` may be `None`, and `SeabedClearance` has a `line_id`;
  `PowerSpectrum.window` is stored in canonical form (`"hann"`, `"boxcar"`); MoorDyn-F
  `Node<J>ax/ay/az` channels are read.
- Python: `generate_deck_cases` and `DeckModel.save(rebase=True)` copy the MoorDyn-C
  kinematics files (`wave_elevation.txt`, `wave_frequencies.txt`, `current_profile.txt`)
  next to the new decks, and `cases.json` records them under `companion_files`.
- Python: `DeckFile` rejects the decks the solver rejects: the `WaveKin 3/7` and
  `Currents 1` rules, the `nModes` rules, output-channel and `FAILURE` rules, a
  non-positive `dtWave`, a JONSWAP `gamma` out of range, and an attachment beyond the
  line length.
- Documentation: every command in the manual, the examples and the validation records
  creates its output folder first; the source-build driver name (`cabledyn`) and the
  release name (`CableDyn_driver.exe`) are both given; the validation record quotes the
  values of the shipped example decks and states which tension (end element or
  `FairTen` end force) each comparison uses.

[Unreleased]: https://github.com/SMI-Lab-Inha/CableDyn/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.6.0
[0.5.3]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.5.3
[0.5.2]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.5.2
[0.5.1]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.5.1
[0.5.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.5.0
[0.4.3]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.4.3
[0.4.2]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.4.2
[0.4.1]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.4.1
[0.4.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.4.0
[0.3.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.3.0
[0.2.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.2.0
[0.1.1]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.1.1
[0.1.0]: https://github.com/SMI-Lab-Inha/CableDyn/releases/tag/v0.1.0
