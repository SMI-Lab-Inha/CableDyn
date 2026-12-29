! File: src/CableDyn_WaveGrid.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
MODULE CableDyn_WaveGrid
  !! The rules by which the coupled route judges a gridded wave field (the OpenFAST SeaState
  !! grid) against the sea it carries: the wave-grid guard of the
  !! OpenFAST shell (check_wavefield_grid and check_wavefield_resolution in
  !! src/openfast/CableDyn_OF.f90, OPTION waveGridCheck). Pure functions of plain numbers, so
  !! the rules are tested without OpenFAST (tests/test_wave_grid.f90).
  !!
  !! SeaState's horizontal grid has NX points on each half of [-X_HalfWidth, X_HalfWidth] (its
  !! input NX; 2 NX - 1 points in all, spaced X_HalfWidth/(NX - 1)), and likewise in y. With
  !! NX = 2 there are three points, at -X_HalfWidth, 0 and X_HalfWidth, and a node between two of
  !! them gets an interpolation of their kinematics across a whole half-width (SeaState's
  !! GridInterp takes the quadratic through the three points). That is exact only for a field
  !! constant along x: a long-crested sea travelling along y. A sea whose components travel in
  !! any other direction varies along x, and the interpolation across the half-width, often a
  !! large part of a wavelength, is wrong in amplitude and phase. The same holds for NY = 2
  !! unless every component travels along x.
  !!
  !! A direction is along x when it is a multiple of 180 deg and along y when it is 90 deg plus
  !! a multiple of 180 deg, each within CD_WAVEGRID_DIR_TOL. At 1e-4 deg, a direction that is
  !! taken as aligned changes the phase across a half-width h by at most k h sin(1e-4 deg), less
  !! than 2e-6 k h: 1e-5 rad over half a wavelength.
  !!
  !! Externally supplied kinematics (SeaState WaveMod 6) carry no component directions, and
  !! SeaState does not use WaveDir in that mode: the grid data are the sea. A coarse axis is then
  !! judged from the data themselves (CD_WaveGrid_Field_Varies): the field must be the same at
  !! every grid point along that axis, within CD_WAVEGRID_FIELD_RTOL of its largest magnitude.
  !!
  !! The module also holds the point at which the host's fields are read for a node
  !! (CD_WaveGrid_Sample_Point): a node resting in the seabed takes the kinematics at the seabed;
  !! and the levels at which the host's steady current is tabulated for the static start of a deck
  !! that evaluates it at the nodes (CD_WaveGrid_Current_Levels).
  USE CableDyn_Precision, ONLY: wp
  USE, INTRINSIC :: ISO_FORTRAN_ENV, ONLY: REAL32
  IMPLICIT NONE
  PRIVATE

  PUBLIC :: CD_WaveGrid_Along_Axis, CD_WaveGrid_Coarse_Axes, CD_WaveGrid_Field_Varies, CD_WaveGrid_Advance, &
            CD_WaveGrid_Sample_Point, CD_WaveGrid_Current_Levels

  !> the tolerance on a wave direction taken as along a grid axis (deg)
  REAL(wp), PARAMETER, PUBLIC :: CD_WAVEGRID_DIR_TOL = 1.0E-4_wp
  !> the tolerance, relative to the field's largest magnitude, within which supplied grid
  !> kinematics count as the same along an axis (single-precision data written as text)
  REAL(wp), PARAMETER, PUBLIC :: CD_WAVEGRID_FIELD_RTOL = 1.0E-5_wp
  !> the largest SeaState NX or NY (points on each half of the axis) that the guard calls coarse
  INTEGER, PARAMETER, PUBLIC :: CD_WAVEGRID_COARSE_HALF_NODES = 2

CONTAINS

  PURE FUNCTION CD_WaveGrid_Sample_Point(x, depth) RESULT(xs)
    !! The point at which the host's wave and current fields are read for a node at x: x itself,
    !! raised to the seabed z = -depth when the node lies below it. A grounded line rests a small
    !! static penetration into the seabed springs, where the fluid acting on it is that at the
    !! seabed. SeaState returns no wave kinematics below -EffWtrDpth (OpenFAST 5.0.1; earlier
    !! versions clamped the depth themselves), so without this a grounded node would lose them.
    !!
    !! `depth` is the host's depth, converted exactly from the host's real kind. The result may
    !! then be converted back to that kind: rounding is monotone and -depth is one of its numbers,
    !! so no rounding puts the point below the host's seabed. A NaN stays a NaN.
    REAL(wp), INTENT(IN) :: x(3), depth
    REAL(wp) :: xs(3)

    xs = x
    IF (x(3) < -depth) xs(3) = -depth
  END FUNCTION CD_WaveGrid_Sample_Point

  PURE FUNCTION CD_WaveGrid_Current_Levels(h, z_ns) RESULT(z)
    !! The levels, ascending from the seabed z = -h to the still-water level z = 0, at which
    !! linear interpolation in z follows SeaState's CurrMod 1 current. They are uniform in
    !! ((z + h)/h)^(1/7), so that the 1/7 power law of the sub-surface part grows by the same
    !! step from one to the next, and include the lower end z_ns of the near-surface part where
    !! it lies between the two ends; the other parts are linear in z.
    !!
    !! The seventh power puts the first levels closer to the seabed than the spacing of the real
    !! numbers there, and z_ns may fall next to another level. A profile needs levels that
    !! increase clearly (CD_Current_Profile_Velocity), so a level less than 1e-9 h above the one
    !! before it is left out; the power law reaches 5 % of its surface value over such a height,
    !! and does so linearly between the levels kept.
    REAL(wp), INTENT(IN) :: h, z_ns
    REAL(wp), ALLOCATABLE :: z(:)
    INTEGER, PARAMETER :: N = 200
    REAL(wp), PARAMETER :: GAP = 1.0E-9_wp
    REAL(wp) :: zk, zs(N + 2)
    LOGICAL :: knee
    INTEGER :: k, m

    knee = z_ns > -h .AND. z_ns < 0.0_wp
    zs(1) = -h
    m = 1
    DO k = 1, N
      zk = -h + h*(REAL(k, wp)/REAL(N, wp))**7
      IF (k == N) zk = 0.0_wp
      IF (knee .AND. z_ns < zk) THEN
        knee = .FALSE.
        IF (z_ns - zs(m) > GAP*h) THEN
          m = m + 1
          zs(m) = z_ns
        END IF
      END IF
      IF (zk - zs(m) > GAP*h) THEN
        m = m + 1
        zs(m) = zk
      END IF
    END DO
    zs(m) = 0.0_wp
    z = zs(1:m)
  END FUNCTION CD_WaveGrid_Current_Levels

  PURE LOGICAL FUNCTION CD_WaveGrid_Along_Axis(direction, axis) RESULT(along)
    !! Whether a wave direction (deg, from +x toward +y, the direction of travel) is along the
    !! grid axis `axis` (1: x, 2: y) within CD_WAVEGRID_DIR_TOL. Either sense counts: 0 and
    !! 180 deg are along x, 90 and 270 deg along y. A non-finite direction is along neither.
    REAL(wp), INTENT(IN) :: direction
    INTEGER, INTENT(IN) :: axis
    REAL(wp) :: d

    along = .FALSE.
    IF (.NOT. (ABS(direction) <= HUGE(direction))) RETURN
    d = MODULO(direction, 180.0_wp)
    IF (axis == 1) THEN
      along = d <= CD_WAVEGRID_DIR_TOL .OR. d >= 180.0_wp - CD_WAVEGRID_DIR_TOL
    ELSE IF (axis == 2) THEN
      along = ABS(d - 90.0_wp) <= CD_WAVEGRID_DIR_TOL
    END IF
  END FUNCTION CD_WaveGrid_Along_Axis

  PURE SUBROUTINE CD_WaveGrid_Coarse_Axes(half_nodes, directions, coarse)
    !! The grid axes too coarse for the sea: coarse(1) when the grid has
    !! CD_WAVEGRID_COARSE_HALF_NODES or fewer points on each half of x (SeaState NX) and a
    !! component travels in a direction other than along y; coarse(2) likewise for y (NY) and
    !! a direction other than along x. `directions` holds the direction (deg) of every component
    !! the sea carries: one for a long-crested sea, the spread of a short-crested one. With no
    !! direction (a still sea) no axis is coarse.
    INTEGER, INTENT(IN) :: half_nodes(2)
    REAL(wp), INTENT(IN) :: directions(:)
    LOGICAL, INTENT(OUT) :: coarse(2)
    INTEGER :: i

    coarse = .FALSE.
    DO i = 1, SIZE(directions)
      IF (half_nodes(1) <= CD_WAVEGRID_COARSE_HALF_NODES .AND. .NOT. CD_WaveGrid_Along_Axis(directions(i), 2)) &
        coarse(1) = .TRUE.
      IF (half_nodes(2) <= CD_WAVEGRID_COARSE_HALF_NODES .AND. .NOT. CD_WaveGrid_Along_Axis(directions(i), 1)) &
        coarse(2) = .TRUE.
    END DO
  END SUBROUTINE CD_WaveGrid_Coarse_Axes

  PURE LOGICAL FUNCTION CD_WaveGrid_Field_Varies(f, axis, rtol) RESULT(varies)
    !! Whether a gridded field f(time, x, y, z, component) -- SeaState's WaveVel or WaveAcc layout
    !! -- differs along the grid axis `axis` (1: x, 2: y) by more than rtol times its largest
    !! magnitude at any time, point or component. A field that is zero everywhere, or with a single
    !! point along the axis, does not vary; nor does any field for an axis other than 1 or 2. A
    !! non-finite value along the axis counts as varying.
    REAL(REAL32), INTENT(IN) :: f(:, :, :, :, :)
    INTEGER, INTENT(IN) :: axis
    REAL(wp), INTENT(IN) :: rtol
    INTEGER :: it, ix, iy, iz, ic
    REAL(wp) :: tol, a, b

    varies = .FALSE.
    IF (axis /= 1 .AND. axis /= 2) RETURN
    IF (SIZE(f, axis + 1) < 2) RETURN
    tol = 0.0_wp
    DO ic = 1, SIZE(f, 5)
      DO iz = 1, SIZE(f, 4)
        DO iy = 1, SIZE(f, 3)
          DO ix = 1, SIZE(f, 2)
            DO it = 1, SIZE(f, 1)
              a = REAL(f(it, ix, iy, iz, ic), wp)
              IF (.NOT. (ABS(a) <= HUGE(a))) THEN
                varies = .TRUE.
                RETURN
              END IF
              tol = MAX(tol, ABS(a))
            END DO
          END DO
        END DO
      END DO
    END DO
    tol = rtol*tol
    DO ic = 1, SIZE(f, 5)
      DO iz = 1, SIZE(f, 4)
        DO iy = 1, SIZE(f, 3)
          DO ix = 1, SIZE(f, 2)
            IF (axis == 1 .AND. ix == 1) CYCLE
            IF (axis == 2 .AND. iy == 1) CYCLE
            DO it = 1, SIZE(f, 1)
              a = REAL(f(it, ix, iy, iz, ic), wp)
              IF (axis == 1) THEN
                b = REAL(f(it, 1, iy, iz, ic), wp)
              ELSE
                b = REAL(f(it, ix, 1, iz, ic), wp)
              END IF
              IF (ABS(a - b) > tol) THEN
                varies = .TRUE.
                RETURN
              END IF
            END DO
          END DO
        END DO
      END DO
    END DO
  END FUNCTION CD_WaveGrid_Field_Varies

  PURE FUNCTION CD_WaveGrid_Advance(x, x_last, t, t_last, t_target) RESULT(xs)
    !! The positions x of time t advanced to t_target by the velocity (x - x_last)/(t - t_last) of
    !! the positions x_last of the earlier time t_last: where the wave field is sampled for a
    !! sample time other than the time of the positions. x itself without a history (t_last not
    !! before t) or at its own time.
    REAL(wp), INTENT(IN) :: x(:, :), x_last(:, :), t, t_last, t_target
    REAL(wp) :: xs(SIZE(x, 1), SIZE(x, 2))
    IF (t > t_last .AND. ABS(t_target - t) > 0.0_wp) THEN
      xs = x + (x - x_last)/(t - t_last)*(t_target - t)
    ELSE
      xs = x
    END IF
  END FUNCTION CD_WaveGrid_Advance

END MODULE CableDyn_WaveGrid
