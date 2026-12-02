! File: src/CableDyn_WaveGrid.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
MODULE CableDyn_WaveGrid
  !! The rules by which the coupled route judges a gridded wave field (the OpenFAST SeaState
  !! grid) against the sea it carries and the nodes that sample it: the wave-grid guard of the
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
  USE CableDyn_Precision, ONLY: wp
  IMPLICIT NONE
  PRIVATE

  PUBLIC :: CD_WaveGrid_Along_Axis, CD_WaveGrid_Coarse_Axes, CD_WaveGrid_Off_Vertex

  !> the tolerance on a wave direction taken as along a grid axis (deg)
  REAL(wp), PARAMETER, PUBLIC :: CD_WAVEGRID_DIR_TOL = 1.0E-4_wp
  !> the largest SeaState NX or NY (points on each half of the axis) that the guard calls coarse
  INTEGER, PARAMETER, PUBLIC :: CD_WAVEGRID_COARSE_HALF_NODES = 2

CONTAINS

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

  PURE LOGICAL FUNCTION CD_WaveGrid_Off_Vertex(c, lo, delta, npts, tol) RESULT(off)
    !! Whether the coordinate c lies inside the grid axis of npts points lo + k delta
    !! (k = 0 .. npts - 1) but more than tol from every point, so that the grid interpolates
    !! there. A coordinate outside the axis by more than tol is not off a vertex: the grid gives it
    !! the boundary point's kinematics, which the out-of-grid check reports.
    REAL(wp), INTENT(IN) :: c, lo, delta, tol
    INTEGER, INTENT(IN) :: npts
    REAL(wp) :: s, hi

    off = .FALSE.
    IF (npts < 2 .OR. .NOT. (delta > 0.0_wp)) RETURN
    hi = lo + REAL(npts - 1, wp)*delta
    IF (c < lo - tol .OR. c > hi + tol) RETURN
    s = (c - lo)/delta
    off = ABS(s - ANINT(s))*delta > tol
  END FUNCTION CD_WaveGrid_Off_Vertex

END MODULE CableDyn_WaveGrid
