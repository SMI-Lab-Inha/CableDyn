! File: tests/test_cable_release.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_cable_release
  !! A finite-EI cable whose end a FAILURE row releases, through the standalone driver, against
  !! exact results:
  !!   R1 taut recoil. A 200 m cable (EA 4e8 N, 60 kg/m, as heavy as the water it displaces, no
  !!      drag) held straight at 3 MN between two points at one depth. When End A is released the
  !!      unloading front runs at c = sqrt(EA/m) = 2582 m/s, 1.5 elements in the 1 ms step, and
  !!      the cable behind it moves at V = T/sqrt(EA m) = 19.36 m/s: until the front reaches End B
  !!      (77 ms) the end has moved V t (within 0.2 %) and a quarter-point carries T until the front
  !!      reaches it (at c within 3 %) and nothing behind its ripple (1 % of T); the end force of End A is
  !!      zero from the release on;
  !!   R2 the same release with a step twenty times as long (20 ms, 31 elements a step), which the
  !!      release subdivides: the end displacement at the common times agrees within 0.5 %;
  !!   R3 a hanging cable let go at the bottom. A 60 m cable in 100 m of water released at its lower
  !!      end comes to rest hanging straight down: FairTen is its submerged weight and the end is one
  !!      stretched length below the top;
  !!   R4 rows up to the release are those of the deck without a FAILURE section, and a row that
  !!      never fires changes nothing;
  !!   R5 FailTen: the row fires on the end's pull and not on the compression, larger than FailTen,
  !!      that the unloading wave of the other end's release brings;
  !!   R6 a LIMITS row changes no result;
  !!   R7 refusals by name: a row at an end that is free already, a cable beside a body, a LIMITS row
  !!      on an EI = 0 line, twice on one line, without a limit, on an unknown line.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_DeckDriver, ONLY: CD_Run_Deck_Driver, CD_DECKDRV_OK
  IMPLICIT NONE
  REAL(wp), PARAMETER :: PI = 3.14159265358979323846_wp, G = 9.80665_wp, RHO = 1025.0_wp
  REAL(wp), PARAMETER :: EA = 4.0e8_wp, M = 60.0_wp, SPAN = 200.0_wp, T0 = 3.0e6_wp
  INTEGER :: nfail = 0

  CALL check_recoil()
  CALL check_hanging()
  CALL check_tension_row()
  CALL check_refusals()
  IF (nfail > 0) THEN
    WRITE (*, '(A,I0,A)') 'FAIL: ', nfail, ' assertion(s) failed'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'PASS: released cable end gates'

CONTAINS

  INCLUDE 'nan_max_abs.inc'

  SUBROUTINE require(cond, label)
    LOGICAL, INTENT(IN) :: cond
    CHARACTER(*), INTENT(IN) :: label
    IF (cond) RETURN
    nfail = nfail + 1
    WRITE (*, '(A)') 'FAIL: '//TRIM(label)
  END SUBROUTINE require

  SUBROUTINE write_deck(path, cable, points, line, extra, dt, tmax, outs)
    !! cable: the LINE TYPES row; points, extra (whole sections) and outs: ';'-separated records.
    CHARACTER(*), INTENT(IN) :: path, cable, points, line, extra, outs
    REAL(wp), INTENT(IN) :: dt, tmax
    INTEGER :: u
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    WRITE (u, '(A)') '--------------------- CableDyn Input File ---------------------------------'
    WRITE (u, '(A)') 'released cable end gate'
    WRITE (u, '(A)') '----------------------- LINE TYPES ----------------------------------------'
    WRITE (u, '(A)') 'TypeName Diam Mass EA BA EI Cd_n Cd_t Ca_n Ca_t'
    WRITE (u, '(A)') '(-) (m) (kg/m) (N) (N-s) (N-m^2) (-) (-) (-) (-)'
    WRITE (u, '(A)') cable
    WRITE (u, '(A)') '----------------------- POINTS --------------------------------------------'
    WRITE (u, '(A)') 'ID Attachment X Y Z M V CdA CA'
    WRITE (u, '(A)') '(#) (-) (m) (m) (m) (kg) (m^3) (m^2) (-)'
    CALL records(u, points)
    WRITE (u, '(A)') '----------------------- LINES ---------------------------------------------'
    WRITE (u, '(A)') 'ID LineType AttachA AttachB UnstrLen NumSegs Outputs'
    WRITE (u, '(A)') '(#) (-) (#) (#) (m) (-) (-)'
    CALL records(u, line)
    CALL records(u, extra)
    WRITE (u, '(A)') '---------------------- OPTIONS --------------------------------------------'
    WRITE (u, '(A)') '1025.0 rhoW'
    WRITE (u, '(A)') '9.80665 g'
    WRITE (u, '(A)') '100.0 WtrDpth'
    WRITE (u, '(A)') '1.0e4 kBot'
    WRITE (u, '(A)') '1.0e3 cBot'
    WRITE (u, '(F0.6,A)') dt, ' dtM'
    WRITE (u, '(F0.6,A)') tmax, ' TMax'
    WRITE (u, '(A)') '---------------------- OUTPUTS --------------------------------------------'
    CALL records(u, outs)
    WRITE (u, '(A)') 'END'
    WRITE (u, '(A)') '------------------------- need this line ------------------------------'
    CLOSE (u)
  END SUBROUTINE write_deck

  SUBROUTINE records(u, text)
    INTEGER, INTENT(IN) :: u
    CHARACTER(*), INTENT(IN) :: text
    INTEGER :: i0, i1
    i0 = 1
    DO WHILE (i0 <= LEN_TRIM(text))
      i1 = INDEX(text(i0:), ';')
      IF (i1 == 0) THEN
        WRITE (u, '(A)') TRIM(text(i0:))
        EXIT
      END IF
      WRITE (u, '(A)') text(i0:i0 + i1 - 2)
      i0 = i0 + i1
    END DO
  END SUBROUTINE records

  FUNCTION failure(row) RESULT(text)
    CHARACTER(*), INTENT(IN) :: row
    CHARACTER(:), ALLOCATABLE :: text
    text = '--------- FAILURE ---------;FailID Point Lines FailTime FailTen;(-) (-) (-) (s) (N);'//row//';'
  END FUNCTION failure

  FUNCTION limits(row) RESULT(text)
    CHARACTER(*), INTENT(IN) :: row
    CHARACTER(:), ALLOCATABLE :: text
    text = '--------- LIMITS ----------;LineID BreakingLoad MinBendRadius;(-) (N) (m);'//row//';'
  END FUNCTION limits

  SUBROUTINE run(name, nchan, val, label)
    !! Run the deck name.dat and read its .out table: val(1:nchan + 1, row), time first.
    CHARACTER(*), INTENT(IN) :: name, label
    INTEGER, INTENT(IN) :: nchan
    REAL(wp), ALLOCATABLE, INTENT(OUT) :: val(:, :)
    INTEGER :: es, u, ios, n, pass
    LOGICAL :: conv
    REAL(wp) :: row(nchan + 1)
    CHARACTER(1024) :: em, line
    ALLOCATE (val(nchan + 1, 0))
    CALL CD_Run_Deck_Driver(name//'.dat', name, conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, label//' runs: '//TRIM(em))
    IF (es /= CD_DECKDRV_OK) RETURN
    DO pass = 1, 2
      OPEN (NEWUNIT=u, FILE=name//'.out', STATUS='OLD', ACTION='READ')
      n = 0
      DO
        READ (u, '(A)', IOSTAT=ios) line
        IF (ios /= 0) EXIT
        READ (line, *, IOSTAT=ios) row
        IF (ios /= 0) CYCLE
        n = n + 1
        IF (pass == 2) val(:, n) = row
      END DO
      CLOSE (u)
      IF (pass == 1) THEN
        DEALLOCATE (val)
        ALLOCATE (val(nchan + 1, n))
      END IF
    END DO
  END SUBROUTINE run

  INTEGER FUNCTION at_time(val, t) RESULT(k)
    !! The row of time t.
    REAL(wp), INTENT(IN) :: val(:, :), t
    k = MINLOC(ABS(val(1, :) - t), 1)
  END FUNCTION at_time

  SUBROUTINE check_recoil()
    REAL(wp), PARAMETER :: TREL = 0.02_wp
    CHARACTER(*), PARAMETER :: OUTS = 'FairTen1;AnchTen1;L1N1px;Ten1N33;Ten1N1'
    CHARACTER(200) :: cable, line
    CHARACTER(*), PARAMETER :: PTS = '1 Coupled 0 0 -50 0 0 0 0;2 Fixed 200 0 -50 0 0 0 0'
    REAL(wp), ALLOCATABLE :: fine(:, :), coarse(:, :), intact(:, :), never(:, :), lim(:, :)
    REAL(wp) :: c, v, t, x0, d
    INTEGER :: k, k0, kc
    c = SQRT(EA/M)
    v = T0/SQRT(EA*M)
    ! as heavy as the water it displaces: no weight, no seabed, no drag, no added mass
    d = SQRT(4.0_wp*M/(PI*RHO))
    WRITE (cable, '(A,F0.15,A)') 'cable 0', d, ' 60.0 4.0e8 0.0 1.0e4 0.0 0.0 0.0 0.0'
    WRITE (line, '(A,F0.12,A)') '1 cable 1 2 ', SPAN/(1.0_wp + T0/EA), ' 128 -'
    CALL write_deck('crel_fine.dat', TRIM(cable), PTS, TRIM(line), failure('1 1 1 0.02 0'), 0.001_wp, 0.12_wp, OUTS)
    CALL run('crel_fine', 5, fine, 'taut release, 1 ms')
    IF (SIZE(fine, 2) < 100) RETURN
    k0 = at_time(fine, TREL)
    x0 = fine(4, k0)
    CALL require(ABS(fine(2, k0 - 1) - T0) < 1.0e-6_wp*T0, 'R1 the cable is held at 3 MN')
    CALL require(nan_max_abs(fine(2, k0:)) <= 0.0_wp .AND. nan_max_abs(fine(6, k0:)) <= 0.0_wp, &
                 'R1 the released end carries nothing')
    DO k = k0 + 10, k0 + 76
      t = fine(1, k) - TREL
      CALL require(ABS(fine(4, k) - x0 - v*t) < 2.0e-3_wp*v*t, 'R1 the end recoils at T/sqrt(EA m)')
      ! node 33 of 129 is a quarter of the length away: the front, some elements wide and followed
      ! by a short dispersive ripple, passes it at 19.4 ms
      IF (c*t < 0.18_wp*SPAN) CALL require(ABS(fine(5, k) - T0) < 1.0e-2_wp*T0, 'R1 full tension ahead of the front')
      IF (c*t > 0.45_wp*SPAN) CALL require(ABS(fine(5, k)) < 1.0e-2_wp*T0, 'R1 no tension behind the front')
      IF (c*t < 0.9_wp*SPAN) CALL require(ABS(fine(3, k) - T0) < 1.0e-2_wp*T0, 'R1 End B feels nothing yet')
    END DO
    ! half the tension passes the quarter-point at the front's own speed
    k = k0 + COUNT(fine(5, k0 + 1:k0 + 40) > 0.5_wp*T0)
    t = fine(1, k) - TREL + 1.0e-3_wp*(fine(5, k) - 0.5_wp*T0)/(fine(5, k) - fine(5, k + 1))
    CALL require(ABS(c*t - 0.25_wp*SPAN) < 0.03_wp*0.25_wp*SPAN, 'R1 the front runs at sqrt(EA/m)')
    WRITE (*, '(A,F8.1,A,F8.1,A)') '  front speed ', 0.25_wp*SPAN/t, ' m/s, sqrt(EA/m) ', c, ' m/s'
    WRITE (*, '(A,F9.4,A,F9.4,A)') '  recoil speed ', (fine(4, k0 + 70) - x0)/(fine(1, k0 + 70) - TREL), &
      ' m/s, T/sqrt(EA m) ', v, ' m/s'

    CALL write_deck('crel_coarse.dat', TRIM(cable), PTS, TRIM(line), failure('1 1 1 0.02 0'), 0.02_wp, 0.12_wp, OUTS)
    CALL run('crel_coarse', 5, coarse, 'taut release, 20 ms')
    CALL require(SIZE(coarse, 2) == 7, 'R2 one row per nominal step')
    IF (SIZE(coarse, 2) /= 7) RETURN
    DO kc = 3, 5
      k = at_time(fine, coarse(1, kc))
      CALL require(ABS(coarse(4, kc) - fine(4, k)) < 5.0e-3_wp*(fine(4, k) - x0), &
                   'R2 a long step resolves the recoil')
    END DO

    CALL write_deck('crel_intact.dat', TRIM(cable), PTS, TRIM(line), '', 0.001_wp, 0.12_wp, OUTS)
    CALL run('crel_intact', 5, intact, 'taut cable without a release')
    CALL write_deck('crel_never.dat', TRIM(cable), PTS, TRIM(line), failure('1 1 1 5.0 1.0e9'), 0.001_wp, 0.12_wp, OUTS)
    CALL run('crel_never', 5, never, 'taut cable, a row that never fires')
    CALL write_deck('crel_lim.dat', TRIM(cable), PTS, TRIM(line), failure('1 1 1 0.02 0')//limits('1 2.0e6 50.0'), &
                    0.001_wp, 0.12_wp, OUTS)
    CALL run('crel_lim', 5, lim, 'taut release with limits')
    CALL require(nan_max_abs(intact(:, 1:k0 - 1) - fine(:, 1:k0 - 1)) <= 0.0_wp, 'R4 the rows before the release')
    CALL require(nan_max_abs(intact(:, 1:) - never(:, 1:)) <= 0.0_wp, 'R4 a row that never fires')
    CALL require(nan_max_abs(lim(:, 1:) - fine(:, 1:)) <= 0.0_wp, 'R6 a LIMITS row changes no result')
  END SUBROUTINE check_recoil

  SUBROUTINE check_hanging()
    REAL(wp), PARAMETER :: LEN = 60.0_wp, DIA = 0.2_wp, MASS = 70.0_wp, EAH = 5.0e8_wp
    REAL(wp), ALLOCATABLE :: val(:, :)
    REAL(wp) :: w
    INTEGER :: n
    w = (MASS - RHO*PI/4.0_wp*DIA**2)*G
    ! the axial drag of a rough line settles the swing within the run
    CALL write_deck('crel_hang.dat', 'cable 0.2 70.0 5.0e8 1.0e6 2.0e4 2.0 0.5 1.0 0.0', &
                    '1 Coupled 0 0 -15 0 0 0 0;2 Fixed 20 0 -60 0 0 0 0', '1 cable 1 2 60 40 -', &
                    failure('1 2 1 1.0 0'), 0.05_wp, 300.0_wp, 'FairTen1;AnchTen1;L1N41px;L1N41pz')
    CALL run('crel_hang', 4, val, 'hanging cable')
    n = SIZE(val, 2)
    IF (n < 100) RETURN
    WRITE (*, '(A,F10.2,A,F10.2,A,2F10.4)') '  hanging: FairTen ', val(2, n), ' N, w L ', w*LEN, ' N; end at ', &
      val(4:5, n)
    CALL require(nan_max_abs(val(3, at_time(val, 1.0_wp):)) <= 0.0_wp, 'R3 no force at the released end')
    CALL require(ABS(val(2, n) - w*LEN) < 1.0e-3_wp*w*LEN, 'R3 the top carries the submerged weight')
    CALL require(ABS(val(5, n) + 15.0_wp + LEN + w*LEN**2/(2.0_wp*EAH)) < 0.02_wp .AND. ABS(val(4, n)) < 1.0_wp, &
                 'R3 the cable hangs straight down')
  END SUBROUTINE check_hanging

  SUBROUTINE check_tension_row()
    CHARACTER(*), PARAMETER :: CABLE = 'cable 0.20 70.0 5.0e8 1.0e6 2.0e4 1.2 0.05 1.0 0.0'
    CHARACTER(*), PARAMETER :: PTS = '1 Coupled 0 0 -15 0 0 0 0;2 Fixed 180 0 -100 0 0 0 0'
    REAL(wp), ALLOCATABLE :: val(:, :)
    INTEGER :: k0
    ! 54.2 kN at End A, 22.7 kN at End B: the front of End A's release arrives at End B as a
    ! compression of up to 55 kN
    CALL write_deck('crel_ten.dat', CABLE, PTS, '1 cable 1 2 220 88 -', failure('1 1 1 0 5.4e4;2 2 1 0 4.0e4'), &
                    0.005_wp, 0.5_wp, 'FairTen1;AnchTen1;Point2Fx')
    CALL run('crel_ten', 3, val, 'tension rows')
    IF (SIZE(val, 2) < 100) RETURN
    k0 = at_time(val, 0.005_wp)
    CALL require(val(2, 1) > 5.4e4_wp .AND. nan_max_abs(val(2, k0:)) <= 0.0_wp, 'R5 the row fires at the first step')
    CALL require(MAXVAL(val(3, k0:)) > 4.5e4_wp, 'R5 End B is pushed by more than the FailTen of its row')
    ! a released End B would report exactly zero
    CALL require(MINVAL(ABS(val(3, k0:))) > 0.0_wp, 'R5 the compression releases nothing')
  END SUBROUTINE check_tension_row

  SUBROUTINE check_refusals()
    CHARACTER(*), PARAMETER :: CABLE = 'cable 0.20 70.0 5.0e8 1.0e6 2.0e4 1.2 0.05 1.0 0.0'
    CHARACTER(*), PARAMETER :: ROPE = 'cable 0.20 70.0 5.0e8 1.0e6 0.0 1.2 0.05 1.0 0.0'
    CHARACTER(*), PARAMETER :: PTS = '1 Coupled 0 0 -15 0 0 0 0;2 Fixed 180 0 -100 0 0 0 0'
    CHARACTER(*), PARAMETER :: FREE = '1 Coupled 0 0 -15 0 0 0 0;2 Free 0 0 -75 200 0.02 0 0'
    CHARACTER(*), PARAMETER :: LN = '1 cable 1 2 220 88 -'
    CALL refuse(CABLE, FREE, '1 cable 1 2 60 40 -', failure('1 2 1 1.0 0'), 'free', 'a row at a free end')
    CALL refuse(ROPE, PTS, LN, limits('1 1.0e6 0'), 'not a finite-EI line', 'limits on an EI = 0 line')
    CALL refuse(CABLE, PTS, LN, limits('1 1.0e6 0;1 0 5.0'), 'more than one LIMITS row', 'two rows on a line')
    CALL refuse(CABLE, PTS, LN, limits('1 0 0'), 'gives no limit', 'a row without a limit')
    CALL refuse(CABLE, PTS, LN, limits('1 -5 0'), 'not negative', 'a negative limit')
    CALL refuse(CABLE, PTS, LN, limits('7 1.0e6 0'), 'undefined LINE id 7', 'an unknown line')
    CALL refuse(CABLE, PTS, LN, limits('1 1.0e6'), 'LIMITS rows must be', 'a short row')
  END SUBROUTINE check_refusals

  SUBROUTINE refuse(cable, points, line, extra, text, label)
    CHARACTER(*), INTENT(IN) :: cable, points, line, extra, text, label
    INTEGER :: es
    LOGICAL :: conv
    CHARACTER(1024) :: em
    CALL write_deck('crel_bad.dat', cable, points, line, extra, 0.01_wp, 0.02_wp, 'FairTen1')
    CALL CD_Run_Deck_Driver('crel_bad.dat', 'crel_bad', conv, es, em)
    CALL require(es /= CD_DECKDRV_OK .AND. INDEX(em, text) > 0, 'R7 '//label//' is refused by name: '//TRIM(em))
  END SUBROUTINE refuse

END PROGRAM test_cable_release
