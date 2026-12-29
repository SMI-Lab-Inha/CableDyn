! File: tests/test_seabed_friction_points.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_seabed_friction_points
  !! Seabed friction of EI = 0 lines in systems with dynamic points: the lines of a FAILURE deck,
  !! the end a line failure sets free, and a clump weight on its own footprint. All against closed
  !! forms, with mu the friction coefficient, w the submerged weight per length and f = mu w:
  !!   * a chain laid straight on the seabed at the tension H and set free at one end recoils.
  !!     Without material damping the stress wave leaves T(s) = f s/2 at the distance s from the
  !!     free end up to s = 2H/f, where it dies out, and draws the end back by H^2/(f EA) (the
  !!     wave equation with a constant friction against the motion). The error falls with the mesh
  !!     and the time step;
  !!   * with a high material damping the recoil is quasi-static: the chain keeps the largest
  !!     tension friction can hold, T(s) = min(H, f s), and the end draws back by H^2/(2 f EA). The
  !!     stick springs (stiffness k per length) round the corner over l = sqrt(EA/k): the chain
  !!     slips up to s0 = H/f - l, and beyond it T = H - f l exp(-(s - s0)/l);
  !!   * dragged slowly by its other end, the loose chain is pulled with mu w L, L its full length;
  !!     a snapshot restored during the drag repeats the steps bit for bit;
  !!   * a FAILURE row that never fires leaves the output of a deck with friction unchanged, bit
  !!     for bit, in waves and a current;
  !!   * a clump that slides on its footprint decelerates by mu N/m (N its normal reaction) and
  !!     stops after v^2 m/(2 mu N), and the stick spring's share mu N/(2 k). Restored from a
  !!     snapshot, or with its anchor put back as a checkpoint does, it repeats bit for bit;
  !!   * in a deck current the clump and its chains start at rest, held by friction: both marches
  !!     keep the static start, where a balance without friction starts with a transient;
  !!   * a clump that waves drive over the seabed slides alike in the monolithic and the staggered
  !!     march, and less than without friction.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_DeckDriver, ONLY: CD_Run_Deck_Driver, CD_DECKDRV_OK, CD_Init_Deck_System
  USE CableDyn_System, ONLY: CD_SystemType, CD_End_System, CD_SYSTEM_OK, CD_Step_System_DynamicPoints, &
                             CD_System_Point_Base, CD_System_NFrictionPoints, &
                             CD_System_Snapshot, CD_System_Restore, CD_Get_System_Point_Friction_Anchors, &
                             CD_Set_System_Point_Friction_Anchors, &
                             CD_System_NSystemCoupledDOF, CD_Get_System_CoupledMotion, &
                             CD_Update_System_CoupledMotion, CD_System_Point_Friction
  USE CableDyn_Model, ONLY: CD_FrictionSpringType
  USE CableDyn_OpenFAST_Aggregate, ONLY: CD_AGG_ModuleType, CD_AGG_Init_From_Deck, CD_AGG_Step_Moving, &
                                         CD_AGG_GetMovingPointMesh, CD_AGG_CalcOutput, CD_AGG_Snapshot, &
                                         CD_AGG_Restore, CD_AGG_End, CD_AGG_OK
  IMPLICIT NONE

  REAL(wp), PARAMETER :: G = 9.80665_wp, RHO = 1025.0_wp, PI = ACOS(-1.0_wp)
  REAL(wp), PARAMETER :: DIAM = 0.333_wp, MASS = 685.0_wp, MU = 0.35_wp, KBOT = 3.0e6_wp
  REAL(wp), PARAMETER :: W = (MASS - RHO*0.25_wp*PI*DIAM**2)*G, F = MU*W
  INTEGER :: failures

  failures = 0
  CALL case_recoil()
  CALL case_drag()
  CALL case_idle_row()
  CALL case_clump_slide()
  CALL case_static_start()
  CALL case_clump_waves()
  IF (failures /= 0) THEN
    WRITE (*, '(A,I0,A)') 'test_seabed_friction_points: ', failures, ' failure(s)'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'test_seabed_friction_points: all checks passed'

CONTAINS

  SUBROUTINE case_recoil()
    !! The released chain: 500 m, EA = 3.27e8 N, H = 400 kN. The wave dies out at 2H/f = 391 m
    !! after 0.57 s; the run lasts 2 s.
    REAL(wp), PARAMETER :: LEN = 500.0_wp, EA = 3.27e8_wp, H = 4.0e5_wp
    REAL(wp), PARAMETER :: LS = SQRT(EA/(KBOT*DIAM)), S0 = H/F - LS
    INTEGER, PARAMETER :: NE(3) = [50, 100, 200]
    REAL(wp), PARAMETER :: DT(3) = [0.01_wp, 0.005_wp, 0.0025_wp]
    REAL(wp), ALLOCATABLE :: r(:, :)
    REAL(wp) :: err(3), shift(3), s, ten, ratio, e
    INTEGER :: c, j, n
    LOGICAL :: ok
    CHARACTER(32) :: root

    DO c = 1, 3
      WRITE (root, '(A,I0)') 'frpt_recoil_', NE(c)
      CALL write_laid_chain(TRIM(root)//'.dat', LEN, NE(c), EA, H, '0.0', DT(c), 2.0_wp, '0.05')
      CALL run_deck(TRIM(root), 21, r, ok)
      IF (.NOT. ok) RETURN
      n = SIZE(r, 2)
      e = 0.0_wp
      ratio = 0.0_wp
      DO j = 1, 19
        s = LEN*(1.0_wp - REAL(j, wp)/20.0_wp)
        ten = r(1 + j, n)
        e = e + (ten - MIN(H, 0.5_wp*F*s))**2
        ratio = MAX(ratio, ten/(F*s))
      END DO
      err(c) = SQRT(e/19.0_wp)/H
      shift(c) = r(21, n) - r(21, 1)
      WRITE (*, '(A,I4,A,F7.4,A,F9.5,A,F9.5,A,F6.3)') '  recoil, ', NE(c), ' segments: rms tension error/H', err(c), &
        ', end drawn back ', shift(c), ' m (exact ', -H**2/(F*EA), '), largest T/(mu w s) ', ratio
      CALL require(ratio < 1.0_wp, 'recoil: the kept tension stays below mu w s')
    END DO
    CALL require(err(3) < 0.01_wp .AND. err(3) < 0.5_wp*err(1), 'recoil: T = mu w s/2, closer on a finer mesh')
    CALL require(ABS(shift(3) + H**2/(F*EA)) < 0.015_wp*H**2/(F*EA), 'recoil: the end draws back by H^2/(mu w EA)')

    CALL write_laid_chain('frpt_quasi.dat', LEN, 100, EA, H, '1.0e9', 0.01_wp, 60.0_wp, '0.05')
    CALL run_deck('frpt_quasi', 21, r, ok)
    IF (.NOT. ok) RETURN
    n = SIZE(r, 2)
    e = 0.0_wp
    ratio = 0.0_wp
    DO j = 1, 19
      s = LEN*(1.0_wp - REAL(j, wp)/20.0_wp)
      ten = MERGE(F*s, H - F*LS*EXP(-(s - S0)/LS), s < S0)
      e = MAX(e, ABS(r(1 + j, n) - ten)/H)
      ratio = MAX(ratio, r(1 + j, n)/(F*s))
    END DO
    s = -(H*S0 - 0.5_wp*F*S0**2 + F*LS**2)/EA
    WRITE (*, '(A,F7.4,A,F9.5,A,F9.5,A)') '  damped recoil: largest tension error/H', e, ', end drawn back ', &
      r(21, n) - r(21, 1), ' m (exact ', s, ')'
    CALL require(e < 0.01_wp, 'damped recoil: T = mu w s, rounded to H by the stick springs')
    CALL require(ratio < 1.0_wp + 1.0e-6_wp, 'damped recoil: the kept tension is at most mu w s')
    CALL require(ABS(r(21, n) - r(21, 1) - s) < 0.01_wp*ABS(s), 'damped recoil: the end draws back by H^2/(2 mu w EA)')
    CALL require(MAXVAL(ABS(r(2:20, n) - r(2:20, n - 100))) < 1.0e-4_wp*H, 'damped recoil: the chain is at rest')
  END SUBROUTINE case_recoil

  SUBROUTINE case_drag()
    !! The same chain through the OpenFAST aggregate, 100 m at 20 kN: End B is set free and End A
    !! dragged away from it at 0.05 m/s, lowered meanwhile to the depth where the seabed carries
    !! it, so the whole length L is supported and all of it slides.
    REAL(wp), PARAMETER :: LEN = 100.0_wp, EA = 3.27e8_wp, DT = 0.01_wp, V = 0.05_wp
    TYPE(CD_AGG_ModuleType) :: agg
    REAL(wp) :: r0(3, 1), r1(3, 1), vel(3, 1), acc(3, 1), ld(3, 1), ld2(3, 1), t
    INTEGER :: es, s, k, ni
    LOGICAL :: cv, st
    CHARACTER(512) :: em

    CALL write_laid_chain('frpt_drag.dat', LEN, 40, EA, 2.0e4_wp, '1.0e8', DT, 0.0_wp, '0.02')
    CALL CD_AGG_Init_From_Deck(agg, 'frpt_drag.dat', DT, es, em)
    CALL require(es == CD_AGG_OK, 'drag: init: '//TRIM(em))
    IF (es /= CD_AGG_OK) RETURN
    CALL CD_AGG_GetMovingPointMesh(agg, r0, vel, acc, ld, es, em)
    s = 0
    DO WHILE (s < 4000)
      s = s + 1
      t = REAL(s, wp)*DT
      ! the speed ramps up over 2 s
      CALL drag_motion(t, r0, V, r1, vel, acc)
      IF (s == 2000) THEN
        CALL CD_AGG_Snapshot(agg, es, em)
        DO k = s, s + 4
          CALL drag_motion(REAL(k, wp)*DT, r0, V, r1, vel, acc)
          CALL CD_AGG_Step_Moving(agg, DT, r1, vel, acc, cv, st, ni, es, em, t_committed=REAL(k, wp)*DT)
        END DO
        CALL CD_AGG_CalcOutput(agg, es, em)
        CALL CD_AGG_GetMovingPointMesh(agg, r1, vel, acc, ld2, es, em)
        CALL CD_AGG_Restore(agg, es, em)
        CALL require(es == CD_AGG_OK, 'drag: restore: '//TRIM(em))
        CALL drag_motion(t, r0, V, r1, vel, acc)
      END IF
      CALL CD_AGG_Step_Moving(agg, DT, r1, vel, acc, cv, st, ni, es, em, t_committed=t)
      IF (es /= CD_AGG_OK .OR. .NOT. cv) THEN
        CALL require(.FALSE., 'drag: step: '//TRIM(em))
        RETURN
      END IF
      IF (s == 2004) THEN
        CALL CD_AGG_CalcOutput(agg, es, em)
        CALL CD_AGG_GetMovingPointMesh(agg, r1, vel, acc, ld, es, em)
        CALL require(ALL(ABS(ld - ld2) <= 0.0_wp), 'drag: the steps after a rewind repeat bit for bit')
      END IF
    END DO
    CALL CD_AGG_CalcOutput(agg, es, em)
    CALL CD_AGG_GetMovingPointMesh(agg, r1, vel, acc, ld, es, em)
    WRITE (*, '(A,F12.3,A,F12.3,A)') '  drag: pull ', ld(1, 1), ' N (mu w L = ', F*LEN, ' N)'
    CALL require(ABS(ld(1, 1) - F*LEN) < 1.0e-3_wp*F*LEN, 'drag: the chain is pulled with mu w L')
    CALL CD_AGG_End(agg, es, em)
  END SUBROUTINE case_drag

  PURE SUBROUTINE drag_motion(t, r0, v, r, vel, acc)
    !! End A drawn in -x, away from End B, at v after a smooth 2 s ramp in which it also sinks to
    !! the depth of the resting chain.
    REAL(wp), INTENT(IN) :: t, r0(3, 1), v
    REAL(wp), INTENT(OUT) :: r(3, 1), vel(3, 1), acc(3, 1)
    REAL(wp), PARAMETER :: TR = 2.0_wp, SINK = W/(KBOT*DIAM)
    REAL(wp) :: tau
    tau = MIN(t, TR)
    r = r0
    vel = 0.0_wp
    acc = 0.0_wp
    r(1, 1) = r0(1, 1) - v*(0.5_wp*(tau - TR/PI*SIN(PI*tau/TR)) + MAX(t - TR, 0.0_wp))
    vel(1, 1) = -0.5_wp*v*(1.0_wp - COS(PI*tau/TR))
    r(3, 1) = r0(3, 1) - 0.5_wp*SINK*(1.0_wp - COS(PI*tau/TR))
    IF (t < TR) THEN
      acc(1, 1) = -0.5_wp*v*PI/TR*SIN(PI*tau/TR)
      vel(3, 1) = -0.5_wp*SINK*PI/TR*SIN(PI*tau/TR)
      acc(3, 1) = -0.5_wp*SINK*(PI/TR)**2*COS(PI*tau/TR)
    END IF
  END SUBROUTINE drag_motion

  SUBROUTINE case_idle_row()
    !! A catenary with 420 m on the seabed in waves and an oblique current: the same rows with and
    !! without a FAILURE row that never fires, for isotropic and for axial/lateral friction.
    REAL(wp), ALLOCATABLE :: a(:, :), b(:, :)
    INTEGER :: k
    LOGICAL :: ok
    CHARACTER(24) :: axial
    DO k = 1, 2
      axial = MERGE('0.6 frictionMuAxial', '                   ', k == 2)
      CALL write_catenary('frpt_idle_0.dat', axial, '')
      CALL write_catenary('frpt_idle_f.dat', axial, '1 P1 1 1000.0 0')
      CALL run_deck('frpt_idle_0', 6, a, ok)
      IF (.NOT. ok) RETURN
      CALL run_deck('frpt_idle_f', 6, b, ok)
      IF (.NOT. ok) RETURN
      CALL require(SIZE(a, 2) == SIZE(b, 2) .AND. SIZE(a, 2) > 100, 'idle row: the same steps')
      IF (SIZE(a, 2) /= SIZE(b, 2)) RETURN
      CALL require(MAXVAL(ABS(a - b)) <= 0.0_wp, 'idle row: a row that never fires changes no output')
      CALL require(MAXVAL(a(2, :)) - MINVAL(a(2, :)) > 1.0e3_wp, 'idle row: the waves load the line')
    END DO
  END SUBROUTINE case_idle_row

  SUBROUTINE case_clump_slide()
    !! A 5 t clump (Mass only) at the end of a thin slack line on the seabed. It is given the speed
    !! 0.5 m/s across the line and slides to rest; the line's friction (0.4 kg/m) is negligible.
    REAL(wp), PARAMETER :: M = 5000.0_wp, V0 = 0.5_wp, DT = 0.0005_wp
    TYPE(CD_SystemType) :: system
    TYPE(CD_FrictionSpringType) :: spring
    REAL(wp), ALLOCATABLE :: q(:), v(:), a(:)
    REAL(wp) :: dtm, grav, rhow, q0(3), run, stop_exact, k_all, frc(2), y_max
    INTEGER :: es, s, p, base, n, ni
    LOGICAL :: cv, st
    CHARACTER(512) :: em

    CALL write_clump('frpt_slide.dat', '3 Connect -40 0 -50.0 5000 0 0 0', '1 thin 60.5 12', '2 thin 60.5 12', &
                     '', '', DT, 0.0_wp)
    CALL CD_Init_Deck_System('frpt_slide.dat', system, dtm, grav, rhow, es, em, caller_driven=.TRUE.)
    CALL require(es == CD_DECKDRV_OK, 'clump slide: init: '//TRIM(em))
    IF (es /= CD_DECKDRV_OK) RETURN
    CALL require(CD_System_NFrictionPoints(system) == 1, 'clump slide: the clump alone has a footprint')
    p = 0
    DO s = 1, SIZE(system%points)
      IF (system%points(s)%seabed_mu > 0.0_wp) p = s
    END DO
    IF (p == 0) RETURN
    q0 = system%points(p)%q
    n = CD_System_NSystemCoupledDOF(system)
    ALLOCATE (q(n), v(n), a(n))
    base = CD_System_Point_Base(system, p)
    CALL CD_Get_System_CoupledMotion(system, q, v, a, es, em)
    v(base + 2) = V0
    CALL CD_Update_System_CoupledMotion(system, q, v, a, es, em)
    system%points(p)%v = [0.0_wp, V0, 0.0_wp]
    y_max = 0.0_wp
    DO s = 1, 2000
      IF (s == 100) CALL check_rewind(system, p, DT)
      CALL CD_Step_System_DynamicPoints(system, DT, cv, st, ni, es, em)
      IF (es /= CD_SYSTEM_OK .OR. .NOT. cv) THEN
        CALL require(.FALSE., 'clump slide: step: '//TRIM(em))
        RETURN
      END IF
      y_max = MAX(y_max, system%points(p)%q(2) - q0(2))
    END DO
    run = system%points(p)%q(2) - q0(2)
    CALL CD_System_Point_Friction(system, p, system%points(p)%q, system%points(p)%v, spring, frc, es, em)
    ! The end nodes of the two lines sink with the clump and carry their part of its weight, with
    ! the friction of that part: k_all is the stiffness of the footprint and of these nodes.
    k_all = spring%k + KBOT*0.008_wp*60.5_wp/12.0_wp
    ! 1/2 M V0^2 = the work of the stick springs up to their capacity and of mu M g beyond
    stop_exact = V0**2/(2.0_wp*MU*G) + 0.5_wp*MU*M*G/k_all
    WRITE (*, '(A,F8.5,A,F8.5,A,F8.5,A)') '  clump slide: farthest ', y_max, ' m (exact ', stop_exact, &
      ' m), end ', run, ' m'
    WRITE (*, '(A,F10.2,A,F10.2,A,F7.4)') '    N ', spring%normal*k_all/spring%k, ' N (M g ', M*G, &
      ' N), friction/(mu N) ', NORM2(frc)/(spring%mu*spring%normal)
    CALL require(ABS(y_max - stop_exact) < 0.01_wp*stop_exact, 'clump slide: it stops after v^2/(2 mu g)')
    ! it swings back by its stick spring, and never out of the reach of that
    CALL require(stop_exact - run <= 2.0_wp*MU*M*G/k_all, 'clump slide: it stays where it stopped')
    CALL require(NORM2(frc) <= spring%mu*spring%normal*(1.0_wp + 1.0e-12_wp), 'clump slide: friction within mu N')
    CALL require(ABS(spring%normal*k_all/spring%k - M*G) < 0.001_wp*M*G, &
                 'clump slide: the footprint and the line ends carry the clump')
    CALL CD_End_System(system, es, em)
  END SUBROUTINE case_clump_slide

  SUBROUTINE check_rewind(system, p, dt)
    !! 20 steps of the slide, repeated from a snapshot, and once more from a snapshot whose
    !! anchor has been lost and set again.
    TYPE(CD_SystemType), INTENT(INOUT) :: system
    INTEGER, INTENT(IN) :: p
    REAL(wp), INTENT(IN) :: dt
    REAL(wp) :: anchor(2, 1), q_ref(3), anchor_ref(2, 1), anchor_end(2, 1)
    INTEGER :: pass, i, es, ni
    LOGICAL :: cv, st
    CHARACTER(512) :: em
    CALL CD_System_Snapshot(system, es, em)
    CALL require(es == CD_SYSTEM_OK, 'clump rewind: snapshot: '//TRIM(em))
    CALL CD_Get_System_Point_Friction_Anchors(system, anchor, es, em)
    CALL require(ABS(anchor(2, 1) - system%points(p)%q(2)) > 1.0e-3_wp, 'clump rewind: the spring is stretched')
    DO pass = 1, 3
      IF (pass == 3) THEN
        system%points(p)%fr_anchor = 0.0_wp
        CALL CD_Set_System_Point_Friction_Anchors(system, anchor, es, em)
        CALL require(es == CD_SYSTEM_OK, 'clump rewind: anchors: '//TRIM(em))
      END IF
      DO i = 1, 20
        CALL CD_Step_System_DynamicPoints(system, dt, cv, st, ni, es, em)
        CALL require(es == CD_SYSTEM_OK .AND. cv, 'clump rewind: step: '//TRIM(em))
      END DO
      CALL CD_Get_System_Point_Friction_Anchors(system, anchor_end, es, em)
      IF (pass == 1) THEN
        q_ref = system%points(p)%q
        anchor_ref = anchor_end
        CALL require(ABS(anchor_ref(2, 1) - anchor(2, 1)) > 1.0e-3_wp, 'clump rewind: the anchor is dragged along')
      ELSE
        CALL require(ALL(ABS(system%points(p)%q - q_ref) <= 0.0_wp) .AND. &
                     ALL(ABS(anchor_end - anchor_ref) <= 0.0_wp), 'clump rewind: the steps repeat bit for bit')
      END IF
      CALL CD_System_Restore(system, es, em)
      CALL require(es == CD_SYSTEM_OK, 'clump rewind: restore: '//TRIM(em))
    END DO
  END SUBROUTINE check_rewind

  SUBROUTINE case_static_start()
    !! The clump of case_clump_waves, lighter, in a current oblique to its two chains. The static
    !! balance puts it and the chains where friction holds them against the current, and the march
    !! continues their spring forces: nothing moves in 20 s. The friction carries a real load: the
    !! clump stands elsewhere without it.
    REAL(wp), ALLOCATABLE :: r(:, :), n0(:, :)
    CHARACTER(*), PARAMETER :: CL = '3 Free -200 0 -50.0 2500 1.5 60 1', S1C = '1 chain 212 20', S2C = '2 chain 146 14'
    CHARACTER(*), PARAMETER :: CUR = 'uniform 0.5 0.4 0.0 current'
    CHARACTER(10), PARAMETER :: SCHEME(2) = ['monolithic', 'staggered ']
    REAL(wp) :: moved, dten
    INTEGER :: k
    LOGICAL :: ok
    CALL write_clump('frpt_start_n.dat', CL, S1C, S2C, CUR, '', 0.02_wp, 0.1_wp, friction=.FALSE.)
    CALL run_deck('frpt_start_n', 4, n0, ok)
    IF (.NOT. ok) RETURN
    DO k = 1, 2
      CALL write_clump('frpt_start_'//SCHEME(k) (1:1)//'.dat', CL, S1C, S2C, CUR, TRIM(SCHEME(k)), 0.02_wp, 20.0_wp)
      CALL run_deck('frpt_start_'//SCHEME(k) (1:1), 4, r, ok)
      IF (.NOT. ok) RETURN
      moved = MAX(MAXVAL(ABS(r(3, :) - r(3, 1))), MAXVAL(ABS(r(4, :) - r(4, 1))))
      dten = MAXVAL(ABS(r(2, :) - r(2, 1)))/r(2, 1)
      WRITE (*, '(3A,ES9.2,A,ES9.2,A,F8.4,A,F8.4,A)') '  static start, ', TRIM(SCHEME(k)), &
        ': the clump moves ', moved, ' m, the tension by ', dten, &
        '; y of the clump ', r(4, 1), ' m (frictionless ', n0(4, 1), ' m)'
      CALL require(moved < 1.0e-6_wp, 'static start: the clump rests in the current')
      CALL require(dten < 1.0e-6_wp, 'static start: the chain rests in the current')
      CALL require(ABS(r(4, 1) - n0(4, 1)) > 0.05_wp, 'static start: friction carries part of the current load')
    END DO
  END SUBROUTINE case_static_start

  SUBROUTINE case_clump_waves()
    !! A clump with a large drag area between two slack chains in transverse 8 m, 12 s waves in
    !! 50 m of water: the bottom current moves it against friction, both marches agree within the
    !! first-order error of the staggered one, and without friction it swings much further.
    REAL(wp), ALLOCATABLE :: m1(:, :), s1(:, :), s2(:, :), n1(:, :)
    CHARACTER(*), PARAMETER :: CL = '3 Free -200 0 -50.0 2500 1.5 60 1', S1C = '1 chain 212 20', S2C = '2 chain 146 14'
    REAL(wp) :: d1, d2, span
    LOGICAL :: ok
    CALL write_clump('frpt_waves_m.dat', CL, S1C, S2C, 'airy 8.0 12.0 90.0 waves', 'monolithic', 0.01_wp, 24.0_wp)
    CALL write_clump('frpt_waves_s1.dat', CL, S1C, S2C, 'airy 8.0 12.0 90.0 waves', 'staggered', 0.02_wp, 24.0_wp)
    CALL write_clump('frpt_waves_s2.dat', CL, S1C, S2C, 'airy 8.0 12.0 90.0 waves', 'staggered', 0.01_wp, 24.0_wp)
    CALL write_clump('frpt_waves_n.dat', CL, S1C, S2C, 'airy 8.0 12.0 90.0 waves', 'monolithic', 0.02_wp, 24.0_wp, &
                     friction=.FALSE.)
    CALL run_deck('frpt_waves_m', 4, m1, ok)
    IF (.NOT. ok) RETURN
    CALL run_deck('frpt_waves_s1', 4, s1, ok)
    IF (.NOT. ok) RETURN
    CALL run_deck('frpt_waves_s2', 4, s2, ok)
    IF (.NOT. ok) RETURN
    CALL run_deck('frpt_waves_n', 4, n1, ok)
    IF (.NOT. ok) RETURN
    ! column 4: y of the clump
    d1 = SQRT(SUM((s1(4, :) - m1(4, 1:SIZE(m1, 2):2))**2)/SIZE(s1, 2))
    d2 = SQRT(SUM((s2(4, :) - m1(4, :))**2)/SIZE(s2, 2))
    span = MAXVAL(m1(4, :)) - MINVAL(m1(4, :))
    WRITE (*, '(A,F7.4,A,F7.4,A,2ES10.2,A)') '  clump in waves: range ', span, ' m (frictionless ', &
      MAXVAL(n1(4, :)) - MINVAL(n1(4, :)), ' m); staggered - monolithic, rms ', d1, d2, ' m at 20 and 10 ms'
    CALL require(span > 0.05_wp, 'clump in waves: it slides')
    CALL require(span < 0.2_wp*(MAXVAL(n1(4, :)) - MINVAL(n1(4, :))), 'clump in waves: friction holds it back')
    CALL require(d2 < 0.02_wp*span .AND. d2 < 0.7_wp*d1, 'clump in waves: the staggered march converges to the '// &
                 'monolithic one')
  END SUBROUTINE case_clump_waves

  SUBROUTINE write_head(u, title, ea, ba)
    INTEGER, INTENT(IN) :: u
    CHARACTER(*), INTENT(IN) :: title, ba
    REAL(wp), INTENT(IN) :: ea
    WRITE (u, '(A)') '--------------------- CableDyn Input File ---'
    WRITE (u, '(A)') title
    WRITE (u, '(A)') '--------------------- LINE TYPES ---'
    WRITE (u, '(A)') 'Name Diam Mass EA BA EI Cdn Cdt Can Cat'
    WRITE (u, '(A)') '(-) (-) (-) (-) (-) (-) (-) (-) (-) (-)'
    WRITE (u, '(A,ES14.6,3A)') 'chain 0.333 685.0 ', ea, ' ', ba, ' 0.0 2.0 0.0 0.0 0.0'
    WRITE (u, '(A)') 'thin 0.008 0.45 1.0e6 0.0 0.0 0.0 0.0 0.0 0.0'
  END SUBROUTINE write_head

  SUBROUTINE write_options(u, depth, dt, tmax, extra1, extra2, friction)
    INTEGER, INTENT(IN) :: u
    REAL(wp), INTENT(IN) :: depth, dt, tmax
    CHARACTER(*), INTENT(IN) :: extra1, extra2
    LOGICAL, INTENT(IN) :: friction
    WRITE (u, '(A)') '--------------------- OPTIONS ---'
    WRITE (u, '(A)') '9.80665 g'
    WRITE (u, '(A)') '1025.0 rhoW'
    WRITE (u, '(F8.2,A)') depth, ' WtrDpth'
    WRITE (u, '(A)') '3.0e6 kBot'
    WRITE (u, '(A)') '3.0e4 cBot'
    WRITE (u, '(F10.6,A)') dt, ' dtM'
    WRITE (u, '(F10.4,A)') tmax, ' TMax'
    IF (friction) WRITE (u, '(A)') '0.35 frictionMu'
    IF (LEN_TRIM(extra1) > 0) WRITE (u, '(A)') TRIM(extra1)
    IF (LEN_TRIM(extra2) > 0) WRITE (u, '(A)') TRIM(extra2)
  END SUBROUTINE write_options

  SUBROUTINE write_laid_chain(path, length, ne, ea, h, ba, dt, tmax, t_fail)
    !! A chain laid along x on the flat seabed at the tension h; its End B is set free at t_fail.
    !! Columns: Time, the tensions at 1/20, 2/20 ... 19/20 of the length from End A, x of End B.
    CHARACTER(*), INTENT(IN) :: path, ba, t_fail
    REAL(wp), INTENT(IN) :: length, ea, h, dt, tmax
    INTEGER, INTENT(IN) :: ne
    INTEGER :: u, j
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    CALL write_head(u, 'Chain laid on the seabed, released at End B', ea, ba)
    WRITE (u, '(A)') '--------------------- POINTS ---'
    WRITE (u, '(A)') 'ID Type X Y Z'
    WRITE (u, '(A)') '(-) (-) (-) (-) (-)'
    WRITE (u, '(A)') '1 Coupled 0.0 0.0 -200.0'
    WRITE (u, '(A,F16.9,A)') '2 Fixed ', length*(1.0_wp + h/ea), ' 0.0 -200.0'
    WRITE (u, '(A)') '--------------------- LINES ---'
    WRITE (u, '(A)') 'ID NodeA NodeB Outputs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A)') '1 1 2 -'
    WRITE (u, '(A)') '--------------------- SECTIONS ---'
    WRITE (u, '(A)') 'LineID LineType Length NumSegs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A,F10.3,I6)') '1 chain ', length, ne
    CALL write_failure(u, '1 P2 1 '//t_fail//' 0')
    CALL write_options(u, 200.0_wp, dt, tmax, '', '', .TRUE.)
    WRITE (u, '(A)') '--------------------- OUTPUTS ---'
    IF (tmax > 0.0_wp) THEN
      DO j = 1, 19
        WRITE (u, '(A,I0)') 'Ten1N', 1 + j*ne/20
      END DO
      WRITE (u, '(A,I0,A)') 'L1N', ne + 1, 'Px'
    ELSE
      WRITE (u, '(A)') 'FairTen1'
    END IF
    WRITE (u, '(A)') '--------------------- need this line ---'
    CLOSE (u)
  END SUBROUTINE write_laid_chain

  SUBROUTINE write_failure(u, row)
    INTEGER, INTENT(IN) :: u
    CHARACTER(*), INTENT(IN) :: row
    IF (LEN_TRIM(row) == 0) RETURN
    WRITE (u, '(A)') '--------------------- FAILURE ---'
    WRITE (u, '(A)') 'FailID Point Lines FailTime FailTen'
    WRITE (u, '(A)') '(-) (-) (-) (s) (N)'
    WRITE (u, '(A)') row
  END SUBROUTINE write_failure

  SUBROUTINE write_catenary(path, extra, failure_row)
    CHARACTER(*), INTENT(IN) :: path, extra, failure_row
    INTEGER :: u
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    CALL write_head(u, 'Catenary chain in waves and current', 3.27e9_wp, '-1.0')
    WRITE (u, '(A)') '--------------------- POINTS ---'
    WRITE (u, '(A)') 'ID Type X Y Z'
    WRITE (u, '(A)') '(-) (-) (-) (-) (-)'
    WRITE (u, '(A)') '1 Coupled 0.0 0.0 -14.0'
    WRITE (u, '(A)') '2 Fixed -780.0 0.0 -200.0'
    WRITE (u, '(A)') '--------------------- LINES ---'
    WRITE (u, '(A)') 'ID NodeA NodeB Outputs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A)') '1 1 2 -'
    WRITE (u, '(A)') '--------------------- SECTIONS ---'
    WRITE (u, '(A)') 'LineID LineType Length NumSegs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A)') '1 chain 850.0 50'
    CALL write_failure(u, failure_row)
    CALL write_options(u, 200.0_wp, 0.05_wp, 10.0_wp, extra, 'airy 6.0 10.0 30.0 waves', .TRUE.)
    WRITE (u, '(A)') 'uniform 0.6 0.4 0.0 current'
    WRITE (u, '(A)') '--------------------- OUTPUTS ---'
    WRITE (u, '(A)') 'FairTen1'
    WRITE (u, '(A)') 'AnchTen1'
    WRITE (u, '(A)') 'L1N20Py'
    WRITE (u, '(A)') 'L1N25Py'
    WRITE (u, '(A)') 'L1N40Px'
    WRITE (u, '(A)') '--------------------- need this line ---'
    CLOSE (u)
  END SUBROUTINE write_catenary

  SUBROUTINE write_clump(path, clump_row, sec1, sec2, waves, scheme, dt, tmax, friction)
    !! Point 3, a clump on a 50 m seabed, between a Coupled end on the seabed or at the surface
    !! and an anchor. Columns: Time, FairTen1, x and y of the clump.
    CHARACTER(*), INTENT(IN) :: path, clump_row, sec1, sec2, waves, scheme
    REAL(wp), INTENT(IN) :: dt, tmax
    LOGICAL, INTENT(IN), OPTIONAL :: friction
    INTEGER :: u
    LOGICAL :: fr
    fr = .TRUE.
    IF (PRESENT(friction)) fr = friction
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    CALL write_head(u, 'Clump weight on its footprint', 3.27e9_wp, '-1.0')
    WRITE (u, '(A)') '--------------------- POINTS ---'
    WRITE (u, '(A)') 'ID Type X Y Z Mass Vol CdA Ca'
    WRITE (u, '(A)') '(-) (-) (-) (-) (-) (-) (-) (-) (-)'
    IF (tmax > 0.0_wp) THEN
      WRITE (u, '(A)') '1 Coupled 0 0 -14 0 0 0 0'
      WRITE (u, '(A)') '2 Fixed -340 0 -50 0 0 0 0'
    ELSE
      WRITE (u, '(A)') '1 Coupled 20 0 -50 0 0 0 0'
      WRITE (u, '(A)') '2 Fixed -100 0 -50 0 0 0 0'
    END IF
    WRITE (u, '(A)') clump_row
    WRITE (u, '(A)') '--------------------- LINES ---'
    WRITE (u, '(A)') 'ID NodeA NodeB Outputs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A)') '1 1 3 -'
    WRITE (u, '(A)') '2 3 2 -'
    WRITE (u, '(A)') '--------------------- SECTIONS ---'
    WRITE (u, '(A)') 'LineID LineType Length NumSegs'
    WRITE (u, '(A)') '(-) (-) (-) (-)'
    WRITE (u, '(A)') sec1
    WRITE (u, '(A)') sec2
    IF (LEN_TRIM(scheme) > 0) THEN
      CALL write_options(u, 50.0_wp, dt, tmax, waves, scheme//' bodyScheme', fr)
    ELSE
      CALL write_options(u, 50.0_wp, dt, tmax, waves, '', fr)
    END IF
    WRITE (u, '(A)') '--------------------- OUTPUTS ---'
    WRITE (u, '(A)') 'FairTen1'
    WRITE (u, '(A)') 'Point3px'
    WRITE (u, '(A)') 'Point3py'
    WRITE (u, '(A)') '--------------------- need this line ---'
    CLOSE (u)
  END SUBROUTINE write_clump

  SUBROUTINE run_deck(root, ncol, rows, ok)
    !! Run root.dat and read the numeric rows of root.out, one column per output row.
    CHARACTER(*), INTENT(IN) :: root
    INTEGER, INTENT(IN) :: ncol
    REAL(wp), ALLOCATABLE, INTENT(OUT) :: rows(:, :)
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), ALLOCATABLE :: buf(:, :)
    REAL(wp) :: row(ncol)
    INTEGER :: u, ios, n, es
    LOGICAL :: conv
    CHARACTER(512) :: em
    CHARACTER(4096) :: line

    ALLOCATE (rows(ncol, 0))
    CALL CD_Run_Deck_Driver(root//'.dat', root, conv, es, em)
    ok = es == CD_DECKDRV_OK .AND. conv
    CALL require(ok, root//': run: '//TRIM(em))
    IF (.NOT. ok) RETURN
    ALLOCATE (buf(ncol, 20000))
    n = 0
    OPEN (NEWUNIT=u, FILE=root//'.out', STATUS='OLD', ACTION='READ')
    DO
      READ (u, '(A)', IOSTAT=ios) line
      IF (ios /= 0) EXIT
      READ (line, *, IOSTAT=ios) row
      IF (ios /= 0) CYCLE
      n = n + 1
      buf(:, n) = row
    END DO
    CLOSE (u)
    rows = buf(:, 1:n)
    ok = n > 1
    CALL require(ok, root//': output rows')
  END SUBROUTINE run_deck

  SUBROUTINE require(ok, label)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: label
    IF (ok) RETURN
    failures = failures + 1
    WRITE (*, '(A)') 'FAIL: '//TRIM(label)
  END SUBROUTINE require

END PROGRAM test_seabed_friction_points
