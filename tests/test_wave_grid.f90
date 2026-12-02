! File: tests/test_wave_grid.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_wave_grid
  !! The rules of the coupled wave-grid guard (CableDyn_WaveGrid):
  !!   * a direction is along x at multiples of 180 deg and along y at 90 deg plus multiples of
  !!     180 deg, within 1e-4 deg, in either sense and for negative angles;
  !!   * NY = 2 is coarse for every long-crested sea not along x (30, 60 and 90 deg) and for a
  !!     short-crested sea; NX = 2 for every sea not along y; an aligned sea (NY = 2 at 0 or
  !!     180 deg, NX = 2 at 90 or 270 deg) and a finer grid (NX = NY = 3) are never coarse;
  !!   * a coordinate is off a vertex only inside the axis and more than the tolerance from every
  !!     grid point;
  !!   * OPTION waveGridCheck reaches the coupled aggregate (the mixed IEA-15 MW example deck, the
  !!     first argument): error by default and as written, warn as written, any other value is
  !!     refused by name.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_WaveGrid, ONLY: CD_WaveGrid_Along_Axis, CD_WaveGrid_Coarse_Axes, CD_WaveGrid_Off_Vertex, &
                               CD_WAVEGRID_DIR_TOL
  USE CableDyn_OpenFAST_Aggregate, ONLY: CD_AGG_ModuleType, CD_AGG_Init_From_Deck, CD_AGG_End, CD_AGG_OK
  USE, INTRINSIC :: IEEE_ARITHMETIC, ONLY: IEEE_VALUE, IEEE_QUIET_NAN
  IMPLICIT NONE

  INTEGER :: nfail, k
  CHARACTER(1024) :: deck
  LOGICAL :: coarse(2)
  REAL(wp) :: spread(7), nan

  nfail = 0

  ! directions along an axis
  CALL require(CD_WaveGrid_Along_Axis(0.0_wp, 1), '0 deg is along x')
  CALL require(CD_WaveGrid_Along_Axis(180.0_wp, 1), '180 deg is along x')
  CALL require(CD_WaveGrid_Along_Axis(-180.0_wp, 1), '-180 deg is along x')
  CALL require(CD_WaveGrid_Along_Axis(360.0_wp, 1), '360 deg is along x')
  CALL require(CD_WaveGrid_Along_Axis(0.5_wp*CD_WAVEGRID_DIR_TOL, 1), 'half the tolerance is along x')
  CALL require(CD_WaveGrid_Along_Axis(180.0_wp - 0.5_wp*CD_WAVEGRID_DIR_TOL, 1), &
               '180 deg less half the tolerance is along x')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(2.0_wp*CD_WAVEGRID_DIR_TOL, 1), 'twice the tolerance is not along x')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(30.0_wp, 1), '30 deg is not along x')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(90.0_wp, 1), '90 deg is not along x')
  CALL require(CD_WaveGrid_Along_Axis(90.0_wp, 2), '90 deg is along y')
  CALL require(CD_WaveGrid_Along_Axis(270.0_wp, 2), '270 deg is along y')
  CALL require(CD_WaveGrid_Along_Axis(-90.0_wp, 2), '-90 deg is along y')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(90.0_wp + 2.0_wp*CD_WAVEGRID_DIR_TOL, 2), &
               '90 deg plus twice the tolerance is not along y')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(0.0_wp, 2), '0 deg is not along y')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(60.0_wp, 2), '60 deg is not along y')
  nan = IEEE_VALUE(nan, IEEE_QUIET_NAN)
  CALL require(.NOT. (CD_WaveGrid_Along_Axis(nan, 1) .OR. CD_WaveGrid_Along_Axis(nan, 2)), &
               'a NaN direction is along neither axis')
  CALL require(.NOT. CD_WaveGrid_Along_Axis(0.0_wp, 3), 'there is no third axis')

  ! long-crested seas: NY = 2 across the waves
  CALL CD_WaveGrid_Coarse_Axes([37, 2], [0.0_wp], coarse)
  CALL require(.NOT. ANY(coarse), 'NY = 2 at 0 deg is not coarse')
  CALL CD_WaveGrid_Coarse_Axes([37, 2], [180.0_wp], coarse)
  CALL require(.NOT. ANY(coarse), 'NY = 2 at 180 deg is not coarse')
  CALL CD_WaveGrid_Coarse_Axes([37, 2], [30.0_wp], coarse)
  CALL require(coarse(2) .AND. .NOT. coarse(1), 'NY = 2 at 30 deg is coarse in y only')
  CALL CD_WaveGrid_Coarse_Axes([37, 2], [60.0_wp], coarse)
  CALL require(coarse(2) .AND. .NOT. coarse(1), 'NY = 2 at 60 deg is coarse in y only')
  CALL CD_WaveGrid_Coarse_Axes([37, 2], [90.0_wp], coarse)
  CALL require(coarse(2) .AND. .NOT. coarse(1), 'NY = 2 at 90 deg is coarse in y')
  ! NX = 2
  CALL CD_WaveGrid_Coarse_Axes([2, 73], [90.0_wp], coarse)
  CALL require(.NOT. ANY(coarse), 'NX = 2 at 90 deg is not coarse')
  CALL CD_WaveGrid_Coarse_Axes([2, 73], [270.0_wp], coarse)
  CALL require(.NOT. ANY(coarse), 'NX = 2 at 270 deg is not coarse')
  CALL CD_WaveGrid_Coarse_Axes([2, 73], [0.0_wp], coarse)
  CALL require(coarse(1) .AND. .NOT. coarse(2), 'NX = 2 at 0 deg is coarse in x only')
  CALL CD_WaveGrid_Coarse_Axes([2, 73], [45.0_wp], coarse)
  CALL require(coarse(1) .AND. .NOT. coarse(2), 'NX = 2 at 45 deg is coarse in x only')
  CALL CD_WaveGrid_Coarse_Axes([2, 2], [45.0_wp], coarse)
  CALL require(ALL(coarse), 'NX = NY = 2 at 45 deg is coarse in both')
  CALL CD_WaveGrid_Coarse_Axes([3, 3], [45.0_wp], coarse)
  CALL require(.NOT. ANY(coarse), 'NX = NY = 3 is never coarse')

  ! short-crested seas: a spread of directions about 0 deg (WaveDirMod 1) or 90 deg
  spread = [(-30.0_wp + 10.0_wp*REAL(k, wp), k=0, 6)]
  CALL CD_WaveGrid_Coarse_Axes([37, 2], spread, coarse)
  CALL require(coarse(2) .AND. .NOT. coarse(1), 'NY = 2 under a short-crested sea about 0 deg is coarse in y')
  CALL CD_WaveGrid_Coarse_Axes([2, 37], spread, coarse)
  CALL require(coarse(1) .AND. .NOT. coarse(2), 'NX = 2 under a short-crested sea about 0 deg is coarse in x')
  CALL CD_WaveGrid_Coarse_Axes([2, 37], spread + 90.0_wp, coarse)
  CALL require(coarse(1), 'NX = 2 under a short-crested sea about 90 deg is coarse in x')
  CALL CD_WaveGrid_Coarse_Axes([37, 37], spread, coarse)
  CALL require(.NOT. ANY(coarse), 'a fine grid under a short-crested sea is not coarse')
  CALL CD_WaveGrid_Coarse_Axes([2, 2], spread(1:0), coarse)
  CALL require(.NOT. ANY(coarse), 'a sea with no component is never coarse')

  ! nodes between grid points: the axis -45, 0, 45 m (NY = 2, Y_HalfWidth = 45 m), tolerance 0.45 m
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(0.0_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), 'y = 0 is a vertex')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(-45.0_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), 'y = -45 m is a vertex')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(44.6_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), &
               'y = 44.6 m is within the tolerance of a vertex')
  CALL require(CD_WaveGrid_Off_Vertex(44.5_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), 'y = 44.5 m is off the vertices')
  CALL require(CD_WaveGrid_Off_Vertex(20.0_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), 'y = 20 m is off the vertices')
  CALL require(CD_WaveGrid_Off_Vertex(-22.5_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), 'y = -22.5 m is off the vertices')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(45.3_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), &
               'y = 45.3 m is within the tolerance of the edge')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(60.0_wp, -45.0_wp, 45.0_wp, 3, 0.45_wp), &
               'y = 60 m is outside the grid, not off a vertex')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(20.0_wp, -45.0_wp, 45.0_wp, 1, 0.45_wp), 'a one-point axis has no interior')
  CALL require(.NOT. CD_WaveGrid_Off_Vertex(20.0_wp, -45.0_wp, 0.0_wp, 3, 0.45_wp), 'a zero spacing has no interior')

  ! the deck option, through the aggregate the OpenFAST shell reads it from
  IF (COMMAND_ARGUMENT_COUNT() < 1) THEN
    WRITE (*, '(A)') 'FAIL: the mixed example deck path argument is required'
    ERROR STOP 1
  END IF
  CALL GET_COMMAND_ARGUMENT(1, deck)
  CALL check_option('', .TRUE., .FALSE., '')
  CALL check_option('error    waveGridCheck', .TRUE., .FALSE., '')
  CALL check_option('warn     waveGridCheck', .TRUE., .TRUE., '')
  CALL check_option('WARN     wave_grid_check  - downgraded', .TRUE., .TRUE., '')
  CALL check_option('strict   waveGridCheck', .FALSE., .FALSE., 'OPTION waveGridCheck "strict" must be error or warn')

  IF (nfail > 0) THEN
    WRITE (*, '(A,I0,A)') 'FAIL: ', nfail, ' assertion(s) failed'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'PASS: the wave-grid guard rules (directions along the axes, coarse axes, off-vertex nodes) '// &
    'and OPTION waveGridCheck'

CONTAINS

  SUBROUTINE check_option(row, accepted, warn, message)
    !! A copy of the deck with `row` after its dtM row (none for an empty row), in the working
    !! directory: initialised as the coupled aggregate, it is accepted or refused with `message`,
    !! and an accepted deck carries wave_grid_warn = warn.
    CHARACTER(*), INTENT(IN) :: row, message
    LOGICAL, INTENT(IN) :: accepted, warn
    CHARACTER(*), PARAMETER :: COPY = 'wave_grid_option.dat'
    TYPE(CD_AGG_ModuleType), ALLOCATABLE :: agg
    CHARACTER(4096) :: line
    CHARACTER(1024) :: em
    INTEGER :: uin, uout, ios, es

    OPEN (NEWUNIT=uin, FILE=TRIM(deck), STATUS='OLD', ACTION='READ', IOSTAT=ios)
    CALL require(ios == 0, 'the deck opens: '//TRIM(deck))
    IF (ios /= 0) RETURN
    OPEN (NEWUNIT=uout, FILE=COPY, STATUS='REPLACE', ACTION='WRITE', IOSTAT=ios)
    CALL require(ios == 0, 'the deck copy opens')
    IF (ios /= 0) THEN
      CLOSE (uin)
      RETURN
    END IF
    DO
      READ (uin, '(A)', IOSTAT=ios) line
      IF (ios /= 0) EXIT
      WRITE (uout, '(A)') TRIM(line)
      IF (INDEX(line, ' dtM ') > 0 .AND. LEN(row) > 0) WRITE (uout, '(A)') row
    END DO
    CLOSE (uin)
    CLOSE (uout)
    ALLOCATE (agg)
    CALL CD_AGG_Init_From_Deck(agg, COPY, 0.025_wp, es, em)
    IF (accepted) THEN
      CALL require(es == CD_AGG_OK, '"'//row//'" is accepted: '//TRIM(em))
      IF (es == CD_AGG_OK) CALL require(agg%wave_grid_warn .EQV. warn, '"'//row//'" sets waveGridCheck')
    ELSE
      CALL require(es /= CD_AGG_OK .AND. INDEX(em, message) > 0, '"'//row//'" is refused by name: '//TRIM(em))
    END IF
    CALL CD_AGG_End(agg, es, em)
  END SUBROUTINE check_option

  SUBROUTINE require(ok, what)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: what
    IF (.NOT. ok) THEN
      nfail = nfail + 1
      WRITE (*, '(A)') 'FAIL: '//what
    END IF
  END SUBROUTINE require

END PROGRAM test_wave_grid
