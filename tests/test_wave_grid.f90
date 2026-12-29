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
  !!   * positions read at one time and sampled at another are advanced by their velocity;
  !!   * a node below the seabed is sampled at the seabed, also after the point is rounded to the
  !!     host's single precision; any other point is sampled as it is;
  !!   * the levels of the steady current for the static start make a profile that the current
  !!     interpolation accepts in shallow and deep water, with the near-surface part ending
  !!     anywhere, and that follows the current between the levels;
  !!   * OPTION waveGridCheck reaches the coupled aggregate (the mixed IEA-15 MW example deck, the
  !!     first argument): error by default and as written, warn as written, any other value is
  !!     refused by name.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_WaveGrid, ONLY: CD_WaveGrid_Along_Axis, CD_WaveGrid_Coarse_Axes, CD_WaveGrid_Field_Varies, &
                               CD_WAVEGRID_DIR_TOL, CD_WAVEGRID_FIELD_RTOL, CD_WaveGrid_Advance, &
                               CD_WaveGrid_Sample_Point, CD_WaveGrid_Current_Levels
  USE CableDyn_Hydro, ONLY: CD_Current_Profile_Velocity, CD_SeaState_Steady_Current, CD_HYDRO_OK
  USE CableDyn_OpenFAST_Aggregate, ONLY: CD_AGG_ModuleType, CD_AGG_Init_From_Deck, CD_AGG_End, CD_AGG_OK
  USE, INTRINSIC :: IEEE_ARITHMETIC, ONLY: IEEE_VALUE, IEEE_QUIET_NAN
  USE, INTRINSIC :: ISO_FORTRAN_ENV, ONLY: REAL32
  IMPLICIT NONE

  INTEGER :: nfail, k
  CHARACTER(1024) :: deck
  LOGICAL :: coarse(2)
  REAL(wp) :: spread(7), nan
  REAL(REAL32), ALLOCATABLE :: field(:, :, :, :, :)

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

  ! supplied kinematics (WaveMod 6), judged from the data: f(time, x, y, z, component) on a 3 x 3 x 2
  ! grid, a wave along y (the same at every x), along x, and the same with round-off and a NaN
  ALLOCATE (field(4, 3, 3, 2, 3))
  field = 0.0_REAL32
  CALL require(.NOT. (CD_WaveGrid_Field_Varies(field, 1, CD_WAVEGRID_FIELD_RTOL) .OR. &
                      CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL)), 'a zero field varies along no axis')
  CALL wave_along(field, 2)
  CALL require(.NOT. CD_WaveGrid_Field_Varies(field, 1, CD_WAVEGRID_FIELD_RTOL), 'a wave along y does not vary along x')
  CALL require(CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL), 'a wave along y varies along y')
  CALL wave_along(field, 1)
  CALL require(CD_WaveGrid_Field_Varies(field, 1, CD_WAVEGRID_FIELD_RTOL), 'a wave along x varies along x')
  CALL require(.NOT. CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL), 'a wave along x does not vary along y')
  field(2, 1, 3, 1, 1) = field(2, 1, 3, 1, 1)*(1.0_REAL32 + 1.0E-6_REAL32)
  CALL require(.NOT. CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL), &
               'a difference below the tolerance does not vary')
  field(2, 1, 3, 1, 1) = field(2, 1, 3, 1, 1) + 1.0E-3_REAL32*MAXVAL(ABS(field))
  CALL require(CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL), 'a difference above the tolerance varies')
  CALL wave_along(field, 1)
  field(3, 2, 2, 2, 2) = REAL(nan, REAL32)
  CALL require(CD_WaveGrid_Field_Varies(field, 2, CD_WAVEGRID_FIELD_RTOL), 'a NaN in the field counts as varying')
  CALL wave_along(field, 1)
  CALL require(.NOT. CD_WaveGrid_Field_Varies(field(:, :, 1:1, :, :), 2, CD_WAVEGRID_FIELD_RTOL), &
               'a single point along the axis does not vary')
  CALL require(.NOT. CD_WaveGrid_Field_Varies(field, 3, CD_WAVEGRID_FIELD_RTOL), 'there is no third axis')

  ! the sample positions: nodes moving at a constant velocity, read at the start of a mooring
  ! step and sampled at its end, are sampled where they are at that time
  BLOCK
    REAL(wp) :: x0(3, 2), u(3, 2), xs(3, 2)
    x0 = RESHAPE([10.0_wp, -4.0_wp, -30.0_wp, 60.0_wp, 2.0_wp, -14.0_wp], [3, 2])
    u = RESHAPE([0.8_wp, -0.3_wp, 0.5_wp, -1.2_wp, 0.0_wp, 2.0_wp], [3, 2])
    xs = CD_WaveGrid_Advance(x0 + u*1.025_wp, x0 + u*1.0_wp, 1.025_wp, 1.0_wp, 1.05_wp)
    CALL require(MAXVAL(ABS(xs - (x0 + u*1.05_wp))) < 1.0e-12_wp, 'a sample position belongs to the sample time')
    xs = CD_WaveGrid_Advance(x0, x0, 1.0_wp, 1.0_wp, 1.05_wp)
    CALL require(.NOT. ANY(ABS(xs - x0) > 0.0_wp), 'without a history the positions are sampled as read')
    xs = CD_WaveGrid_Advance(x0 + u, x0, 1.0_wp, 0.5_wp, 1.0_wp)
    CALL require(.NOT. ANY(ABS(xs - (x0 + u)) > 0.0_wp), 'at their own time the positions are sampled as read')
  END BLOCK

  ! the point the host is asked at for a node in the seabed. The depths have no exact single- or
  ! double-precision value, and the penetrations go from below the round-off of the depth to 5 m
  BLOCK
    REAL(wp), PARAMETER :: DEPTHS(4) = [14.1_wp, 200.1_wp, 86.7_wp, 1830.3_wp]
    REAL(wp), PARAMETER :: PEN(7) = [0.0_wp, 1.0e-12_wp, 1.0e-7_wp, 1.0e-6_wp, 1.0e-4_wp, 0.02_wp, 5.0_wp]
    REAL(REAL32) :: h4, p4
    REAL(wp) :: h8, x(3), xs(3)
    INTEGER :: i, j
    DO i = 1, SIZE(DEPTHS)
      h4 = REAL(DEPTHS(i), REAL32)
      h8 = DEPTHS(i)
      DO j = 1, SIZE(PEN)
        ! a single-precision host: SeaState's test is pos(3) < -EffWtrDpth in REAL32
        x = [12.3_wp, -4.5_wp, -REAL(h4, wp) - PEN(j)]
        xs = CD_WaveGrid_Sample_Point(x, REAL(h4, wp))
        p4 = REAL(xs(3), REAL32)
        CALL require(.NOT. p4 < -h4 .AND. .NOT. p4 > -h4, 'a node in the seabed is sampled at the seabed (single)')
        CALL require(.NOT. ANY(ABS(xs(1:2) - x(1:2)) > 0.0_wp), 'its horizontal position is kept')
        ! the node of a double-precision deck depth, above or below the rounded host depth
        x(3) = -h8 - PEN(j)
        xs = CD_WaveGrid_Sample_Point(x, REAL(h4, wp))
        p4 = REAL(xs(3), REAL32)
        CALL require(.NOT. p4 < -h4, 'the round-off of the depth puts no node below the seabed')
        ! a double-precision host
        xs = CD_WaveGrid_Sample_Point(x, h8)
        CALL require(.NOT. ABS(xs(3) + h8) > 0.0_wp, 'a node in the seabed is sampled at the seabed (double)')
      END DO
      x = [12.3_wp, -4.5_wp, -h8 + 0.01_wp]
      CALL require(.NOT. ANY(ABS(CD_WaveGrid_Sample_Point(x, h8) - x) > 0.0_wp), &
                   'a node above the seabed is sampled where it is')
    END DO
    x = [0.0_wp, 0.0_wp, 3.0_wp]
    CALL require(.NOT. ANY(ABS(CD_WaveGrid_Sample_Point(x, 50.0_wp) - x) > 0.0_wp), &
                 'a node above the still-water level is sampled where it is')
    x(3) = nan
    xs = CD_WaveGrid_Sample_Point(x, 50.0_wp)
    CALL require(xs(3) /= xs(3), 'a NaN position is not hidden')
  END BLOCK

  ! the levels of the steady current for the static start
  DO k = 1, 7
    CALL check_current_levels([5.0_wp, 10.0_wp, 30.0_wp, REAL(30.1_REAL32, wp), 200.0_wp, 1000.0_wp, &
                               4000.0_wp], k)
  END DO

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
  WRITE (*, '(A)') 'PASS: the wave-grid guard rules (directions along the axes, coarse axes) '// &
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

  SUBROUTINE check_current_levels(depths, id)
    !! The profile at CD_WaveGrid_Current_Levels, for a current with all three parts of SeaState's
    !! CurrMod 1 at depth depths(id), against the current itself at 2001 heights.
    REAL(wp), INTENT(IN) :: depths(:)
    INTEGER, INTENT(IN) :: id
    REAL(wp), PARAMETER :: REF(9) = [0.0_wp, 1.0E-13_wp, 1.0E-11_wp, 0.3_wp, 0.5_wp, 1.0_wp - 1.0E-11_wp, &
                                     1.0_wp - 1.0E-14_wp, 1.0_wp, 2.0_wp]
    REAL(wp), ALLOCATABLE :: z(:), v(:, :)
    REAL(wp) :: h, v_ns, zq, a(3), b(3), worst
    INTEGER :: i, j, es
    CHARACTER(256) :: em
    CHARACTER(64) :: name

    h = depths(id)
    DO i = 1, SIZE(REF)
      WRITE (name, '(A,F8.2,A,ES10.3)') 'depth', h, ' m, near-surface part/depth', REF(i)
      ! a near-surface part of no height would be a step at the surface: none is given there
      v_ns = MERGE(0.4_wp, 0.0_wp, REF(i) > 1.0E-9_wp)
      z = CD_WaveGrid_Current_Levels(h, -REF(i)*h)
      CALL require(.NOT. (ABS(z(1) + h) > 0.0_wp .OR. ABS(z(SIZE(z))) > 0.0_wp), &
                   TRIM(name)//': the levels run from the seabed to the still-water level')
      IF (ALLOCATED(v)) DEALLOCATE (v)
      ALLOCATE (v(3, SIZE(z)))
      DO j = 1, SIZE(z)
        CALL CD_SeaState_Steady_Current(z(j), h, 1, 0.8_wp, 20.0_wp, REF(i)*h, v_ns, 70.0_wp, 0.3_wp, -40.0_wp, &
                                        v(:, j), es, em)
        CALL require(es == CD_HYDRO_OK, TRIM(name)//': the current at a level: '//TRIM(em))
      END DO
      worst = 0.0_wp
      DO j = 0, 2000
        zq = -h*(1.0_wp - REAL(j, wp)/2000.0_wp)
        CALL CD_Current_Profile_Velocity(zq, z, v, a, es, em)
        IF (es /= CD_HYDRO_OK) EXIT
        CALL CD_SeaState_Steady_Current(zq, h, 1, 0.8_wp, 20.0_wp, REF(i)*h, v_ns, 70.0_wp, 0.3_wp, -40.0_wp, &
                                        b, es, em)
        IF (es /= CD_HYDRO_OK) EXIT
        worst = MAX(worst, MAXVAL(ABS(a - b)))
      END DO
      CALL require(es == CD_HYDRO_OK, TRIM(name)//': the profile is accepted: '//TRIM(em))
      CALL require(worst < 1.0E-4_wp, TRIM(name)//': the profile follows the current')
    END DO
  END SUBROUTINE check_current_levels

  SUBROUTINE wave_along(f, axis)
    !! A long-crested wave travelling along grid axis `axis` (1: x, 2: y), with a different
    !! amplitude per component and depth, sampled at four times on a grid 30 m apart.
    REAL(REAL32), INTENT(OUT) :: f(:, :, :, :, :)
    INTEGER, INTENT(IN) :: axis
    INTEGER :: it, ix, iy, iz, ic
    REAL(wp) :: s

    DO ic = 1, SIZE(f, 5)
      DO iz = 1, SIZE(f, 4)
        DO iy = 1, SIZE(f, 3)
          DO ix = 1, SIZE(f, 2)
            DO it = 1, SIZE(f, 1)
              s = 30.0_wp*REAL(MERGE(ix, iy, axis == 1), wp)
              f(it, ix, iy, iz, ic) = REAL(REAL(ic, wp)*EXP(-0.1_wp*REAL(iz, wp))* &
                                           COS(0.069_wp*s - 0.8_wp*REAL(it, wp)), REAL32)
            END DO
          END DO
        END DO
      END DO
    END DO
  END SUBROUTINE wave_along

  SUBROUTINE require(ok, what)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: what
    IF (.NOT. ok) THEN
      nfail = nfail + 1
      WRITE (*, '(A)') 'FAIL: '//what
    END IF
  END SUBROUTINE require

END PROGRAM test_wave_grid
