! File: tests/test_line_break.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_line_break
  !! Gate for a line failure at an arc length (the FAILURE row L<line>@<s>), at three levels.
  !!
  !! Model (CD_Set_Model_Cuts): (1) both pieces keep their mass and lose the tension of the cut
  !! element: the momentum of a piece without a support changes at exactly its weight, at the
  !! instant of the break and over a march; (2) the hydrodynamic loads and added mass of the free
  !! ends have consistent tangents (finite differences); (3) a cut taken back leaves the intact
  !! line bit for bit; (4) cuts that leave no whole element on a side are refused.
  !! Deck driver: (5) the run is bit-identical to the deck without the row until the trigger, the
  !! tension is zero at both new ends, the hanging piece reaches its weight in water and the
  !! anchor piece lies on the seabed; the tension trigger; (6) refusals by name.
  !! Coupled aggregate: (7) two lines that break at the same step beside a detach at a fairlead
  !! and a finite-EI cable, a rewind across the breaks, and a restart overlaid with the state
  !! before and after them.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_Dynamic, ONLY: GenAlphaConfig
  USE CableDyn_Model, ONLY: CD_ModelType, CD_Init_Model, CD_End_Model, CD_Step_Model, CD_Set_Model_Cuts, &
                            CD_Model_Is_Cut, CD_Get_Model_State, CD_Get_Model_Tension, &
                            CD_Recompute_Model_Acceleration, CD_Get_Model_CoupledMotion, &
                            CD_Update_Model_CoupledMotion, CD_Calc_Model_CoupledLoads, &
                            CD_Calc_Model_CoupledKinematicDerivatives, CD_MODEL_OK, CD_MODEL_BADINPUT
  USE CableDyn_DeckDriver, ONLY: CD_Run_Deck_Driver, CD_DECKDRV_OK
  USE CableDyn_OpenFAST_Aggregate, ONLY: CD_AGG_ModuleType, CD_AGG_Init_From_Deck, CD_AGG_End, CD_AGG_OK, &
                                         CD_AGG_GetMovingPointMesh, CD_AGG_Step_Moving, CD_AGG_CalcOutput, &
                                         CD_AGG_Snapshot, CD_AGG_Restore, CD_AGG_EvalChannels, &
                                         CD_AGG_NumChannels, CD_AGG_NFailures, CD_AGG_Get_Failure_Flags, &
                                         CD_AGG_Set_Failure_Flags, CD_AGG_Refresh_PointMesh
  USE CableDyn_OpenFAST_HermiteFMF, ONLY: CD_HFMF_MirrorSize, CD_HFMF_PackMirror, CD_HFMF_UnpackMirror, CD_HFMF_OK
  USE CableDyn_System, ONLY: CD_System_NSystemCoupledDOF, CD_Get_System_CoupledMotion, &
                             CD_Update_System_CoupledMotion, CD_System_NDynamicPoints, &
                             CD_Get_System_DynamicPoint_States, CD_Set_System_DynamicPoint_States, &
                             CD_System_NLines, CD_System_Line_NDOF, CD_Get_System_Line_State, &
                             CD_Update_System_Line_Interior_State, CD_System_Line_Has_Friction, CD_SYSTEM_OK
  IMPLICIT NONE
  REAL(wp), PARAMETER :: GRAV = 9.80665_wp, PI = 3.141592653589793_wp
  INTEGER :: nfail
  nfail = 0

  CALL case_momentum()
  CALL case_tangent_fd()
  CALL case_cut_taken_back()
  CALL case_model_refusals()
  CALL case_deck_run()
  CALL case_deck_refusals()
  CALL case_coupled()

  IF (nfail > 0) THEN
    WRITE (*, '(A,I0,A)') 'FAIL: ', nfail, ' assertion(s) failed'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'PASS: line break at an arc length'

CONTAINS

  INCLUDE 'nan_max_abs.inc'

  SUBROUTINE require(ok, label)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: label
    IF (ok) RETURN
    nfail = nfail + 1
    WRITE (*, '(2A)') 'FAIL: ', label
  END SUBROUTINE require

  SUBROUTINE hanging_line(ne, conn, l0, ea, rho_a, q0, f_ext, fixed)
    !! A line that hangs from its last node in air, stretched, with uneven elements and masses.
    INTEGER, INTENT(IN) :: ne
    INTEGER, INTENT(OUT) :: conn(2, ne), fixed(3)
    REAL(wp), INTENT(OUT) :: l0(ne), ea(ne), rho_a(ne), q0(3*ne + 3), f_ext(3*ne + 3)
    INTEGER :: e
    q0 = 0.0_wp
    f_ext = 0.0_wp
    DO e = 1, ne
      conn(:, e) = [e, e + 1]
      l0(e) = 2.0_wp + 0.25_wp*REAL(MOD(e, 3), wp)
      ea(e) = 4.0e5_wp
      rho_a(e) = 30.0_wp + 5.0_wp*REAL(MOD(e, 2), wp)
      q0(3*e + 1:3*e + 3) = q0(3*e - 2:3*e) + 1.004_wp*l0(e)*[0.6_wp, 0.0_wp, 0.8_wp]
      f_ext(3*e) = f_ext(3*e) - 0.5_wp*rho_a(e)*l0(e)*GRAV
      f_ext(3*e + 3) = f_ext(3*e + 3) - 0.5_wp*rho_a(e)*l0(e)*GRAV
    END DO
    fixed = [3*ne + 1, 3*ne + 2, 3*ne + 3]
  END SUBROUTINE hanging_line

  SUBROUTINE piece_momentum(ne, cut, l0, rho_a, x, p, mass)
    !! The sum of mass times x (velocity or acceleration) over the piece of nodes 1 to cut, which
    !! has the elements before the cut one and half of that.
    INTEGER, INTENT(IN) :: ne, cut
    REAL(wp), INTENT(IN) :: l0(ne), rho_a(ne), x(3*ne + 3)
    REAL(wp), INTENT(OUT) :: p(3), mass
    INTEGER :: e
    REAL(wp) :: m
    p = 0.0_wp
    mass = 0.0_wp
    DO e = 1, cut - 1
      m = rho_a(e)*l0(e)
      p = p + 0.5_wp*m*(x(3*e - 2:3*e) + x(3*e + 1:3*e + 3))
      mass = mass + m
    END DO
    m = 0.5_wp*rho_a(cut)*l0(cut)
    p = p + m*x(3*cut - 2:3*cut)
    mass = mass + m
  END SUBROUTINE piece_momentum

  SUBROUTINE case_momentum()
    INTEGER, PARAMETER :: NE = 12, NN = NE + 1, NDOF = 3*NN, CUT = 7, NSTEP = 200
    REAL(wp), PARAMETER :: DT = 0.002_wp
    TYPE(CD_ModelType) :: model
    TYPE(GenAlphaConfig) :: cfg
    INTEGER :: conn(2, NE), fixed(3), es, s, ni
    REAL(wp) :: l0(NE), ea(NE), rho_a(NE), q0(NDOF), f_ext(NDOF), q(NDOF), v(NDOF), a(NDOF), a0(NDOF)
    REAL(wp) :: ten(NE), p(3), mass, weight(3)
    LOGICAL :: mask(NE), conv, stalled
    CHARACTER(400) :: em

    CALL hanging_line(NE, conn, l0, ea, rho_a, q0, f_ext, fixed)
    v = 0.0_wp
    CALL CD_Init_Model(model, q0, v, conn, l0, ea, rho_a, .FALSE., f_ext, fixed, cfg, es, em)
    CALL require(es == CD_MODEL_OK, 'momentum: init: '//TRIM(em))
    CALL CD_Get_Model_State(model, q, v, a0, es, em)
    mask = .FALSE.
    mask(CUT) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_OK .AND. CD_Model_Is_Cut(model, CUT), 'momentum: cut: '//TRIM(em))
    CALL CD_Get_Model_State(model, q, v, a, es, em)
    CALL require(nan_max_abs(q - q0) <= 0.0_wp .AND. nan_max_abs(a - a0) <= 0.0_wp, 'momentum: the cut keeps the state')
    CALL CD_Recompute_Model_Acceleration(model, es, em)
    CALL require(es == CD_MODEL_OK, 'momentum: acceleration: '//TRIM(em))
    CALL CD_Get_Model_Tension(model, ten, es, em)
    CALL require(ABS(ten(CUT)) <= 0.0_wp .AND. ten(CUT - 1) > 1.0e3_wp .AND. ten(CUT + 1) > 1.0e3_wp, &
                 'momentum: no tension in the cut element, its neighbours keep theirs')

    ! the piece without a support has its weight as the only external load
    CALL CD_Get_Model_State(model, q, v, a, es, em)
    CALL piece_momentum(NE, CUT, l0, rho_a, a, p, mass)
    weight = [0.0_wp, 0.0_wp, -mass*GRAV]
    CALL require(ABS(mass - SUM(rho_a(1:CUT - 1)*l0(1:CUT - 1)) - 0.5_wp*rho_a(CUT)*l0(CUT)) < 1.0e-9_wp, &
                 'momentum: mass of the piece')
    CALL require(nan_max_abs(p - weight) < 1.0e-9_wp*mass*nan_max_abs(a), 'momentum: rate at the break')
    DO s = 1, NSTEP
      CALL CD_Step_Model(model, DT, conv, stalled, ni, es, em)
      CALL require(es == CD_MODEL_OK .AND. conv .AND. .NOT. stalled, 'momentum: step: '//TRIM(em))
      IF (es /= CD_MODEL_OK) RETURN
    END DO
    CALL CD_Get_Model_State(model, q, v, a, es, em)
    CALL piece_momentum(NE, CUT, l0, rho_a, v, p, mass)
    CALL require(nan_max_abs(p - weight*DT*REAL(NSTEP, wp)) < 1.0e-6_wp*mass*GRAV*DT*REAL(NSTEP, wp), &
                 'momentum: after the march')
    WRITE (*, '(A,3ES12.4,A,ES12.4)') '  momentum of the free piece / (m g t) - 1:', &
      p/(-mass*GRAV*DT*REAL(NSTEP, wp)) - [0.0_wp, 0.0_wp, 1.0_wp], ', mass', mass
    CALL CD_End_Model(model, es, em)
  END SUBROUTINE case_momentum

  SUBROUTINE case_tangent_fd()
    !! The free ends and the nodes beside them are coupled, so that the coupled-load derivatives
    !! hold the tangents of the loads there; one free end straddles the waterline.
    INTEGER, PARAMETER :: NE = 7, NN = NE + 1, NDOF = 3*NN, NC = 12, CUT = 4
    TYPE(CD_ModelType) :: model
    TYPE(GenAlphaConfig) :: cfg
    INTEGER :: conn(2, NE), fixed(NC), es, e, i, j, k
    REAL(wp) :: q0(NDOF), v0(NDOF), f_ext(NDOF), l0(NE), ea(NE), rho_a(NE), fluid(3, NN), accel(3, NN), wl(NN)
    REAL(wp) :: qc(NC), vc(NC), ac(NC), x(NC), lp(NC), lm(NC), jq(NC, NC), jv(NC, NC), fq(NC, NC), fv(NC, NC)
    REAL(wp), PARAMETER :: H = 1.0e-6_wp
    LOGICAL :: mask(NE)
    CHARACTER(400) :: em

    DO i = 1, NN
      q0(3*i - 2:3*i) = [8.6_wp*REAL(i - 1, wp), 0.7_wp*SIN(1.3_wp*REAL(i, wp)), -16.0_wp + 3.6_wp*REAL(i - 1, wp)]
      v0(3*i - 2:3*i) = [0.9_wp*SIN(2.0_wp*REAL(i, wp)), 0.4_wp*COS(REAL(i, wp)), 0.8_wp*SIN(3.0_wp*REAL(i, wp))]
      fluid(:, i) = [0.8_wp, 0.1_wp*REAL(i, wp), 0.2_wp]
      accel(:, i) = [0.3_wp, -0.1_wp*REAL(i, wp), 0.4_wp]
    END DO
    DO e = 1, NE
      conn(:, e) = [e, e + 1]
      l0(e) = 9.0_wp + 0.1_wp*REAL(MOD(e, 3), wp)
      ea(e) = 1.0e5_wp
      rho_a(e) = 60.0_wp + 5.0_wp*REAL(MOD(e, 2), wp)
    END DO
    wl = 0.0_wp
    f_ext = 0.0_wp
    fixed = [(3*(CUT - 2) + k, k=1, NC)]
    CALL CD_Init_Model(model, q0, v0, conn, l0, ea, rho_a, .FALSE., f_ext, fixed, cfg, es, em, &
                       fluid_velocity=fluid, drag_waterline_z=wl, drag_rho=1025.0_wp, &
                       drag_diameter=0.12_wp, drag_cdn=1.2_wp, drag_cdt=0.3_wp, &
                       fluid_acceleration=accel, fk_waterline_z=wl, fk_rho=1025.0_wp, &
                       fk_diameter=0.12_wp, fk_can=1.0_wp, fk_cat=0.3_wp, &
                       added_mass_waterline_z=wl, added_mass_rho=1025.0_wp, &
                       added_mass_diameter=0.12_wp, added_mass_can=1.0_wp, added_mass_cat=0.3_wp, &
                       buoyancy_waterline_z=wl, buoyancy_rho=1025.0_wp, &
                       buoyancy_diameter=0.12_wp, buoyancy_gravity=GRAV)
    CALL require(es == CD_MODEL_OK, 'tangent: init: '//TRIM(em))
    mask = .FALSE.
    mask(CUT) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_OK, 'tangent: cut: '//TRIM(em))
    CALL CD_Recompute_Model_Acceleration(model, es, em)
    CALL CD_Get_Model_CoupledMotion(model, qc, vc, ac, es, em)
    ac = [(0.7_wp*COS(1.7_wp*REAL(k, wp)), k=1, NC)]
    CALL CD_Update_Model_CoupledMotion(model, qc, vc, ac, es, em)
    CALL CD_Recompute_Model_Acceleration(model, es, em)
    CALL CD_Calc_Model_CoupledKinematicDerivatives(model, jq, jv, es, em)
    CALL require(es == CD_MODEL_OK, 'tangent: derivatives: '//TRIM(em))
    DO j = 1, NC
      x = qc
      x(j) = qc(j) + H
      CALL loads_at(model, x, vc, ac, lp)
      x(j) = qc(j) - H
      CALL loads_at(model, x, vc, ac, lm)
      fq(:, j) = (lp - lm)/(2.0_wp*H)
      x = vc
      x(j) = vc(j) + H
      CALL loads_at(model, qc, x, ac, lp)
      x(j) = vc(j) - H
      CALL loads_at(model, qc, x, ac, lm)
      fv(:, j) = (lp - lm)/(2.0_wp*H)
    END DO
    CALL require(nan_max_abs(fq - jq) < 1.0e-5_wp*nan_max_abs(fq), 'tangent: positions')
    CALL require(nan_max_abs(fv - jv) < 1.0e-5_wp*nan_max_abs(fv), 'tangent: velocities')
    WRITE (*, '(A,2ES10.2)') '  tangent against finite differences (q, v):', &
      nan_max_abs(fq - jq)/nan_max_abs(fq), nan_max_abs(fv - jv)/nan_max_abs(fv)
    ! nothing but the drag of their own stubs and elements couples the two free ends
    CALL require(nan_max_abs(jq(4:6, 7:9)) <= 0.0_wp .AND. nan_max_abs(jq(7:9, 4:6)) <= 0.0_wp .AND. &
                 nan_max_abs(jv(4:6, 7:9)) <= 0.0_wp, 'tangent: the two free ends do not act on each other')
    CALL CD_End_Model(model, es, em)
  END SUBROUTINE case_tangent_fd

  SUBROUTINE loads_at(model, q, v, a, loads)
    !! The coupled loads with the coupled nodes at q, v, a and the free nodes' acceleration solved.
    TYPE(CD_ModelType), INTENT(INOUT) :: model
    REAL(wp), INTENT(IN) :: q(:), v(:), a(:)
    REAL(wp), INTENT(OUT) :: loads(:)
    INTEGER :: es
    CHARACTER(400) :: em
    CALL CD_Update_Model_CoupledMotion(model, q, v, a, es, em)
    CALL require(es == CD_MODEL_OK, 'tangent: update: '//TRIM(em))
    CALL CD_Recompute_Model_Acceleration(model, es, em)
    CALL require(es == CD_MODEL_OK, 'tangent: acceleration: '//TRIM(em))
    CALL CD_Calc_Model_CoupledLoads(model, loads, es, em)
    CALL require(es == CD_MODEL_OK, 'tangent: loads: '//TRIM(em))
  END SUBROUTINE loads_at

  SUBROUTINE case_cut_taken_back()
    INTEGER, PARAMETER :: NE = 10, NN = NE + 1, NDOF = 3*NN
    TYPE(CD_ModelType) :: twin, model
    TYPE(GenAlphaConfig) :: cfg
    INTEGER :: conn(2, NE), fixed(3), es, s, ni
    REAL(wp) :: l0(NE), ea(NE), rho_a(NE), ba(NE), q0(NDOF), v0(NDOF), f_ext(NDOF)
    REAL(wp) :: q1(NDOF), v1(NDOF), a1(NDOF), q2(NDOF), v2(NDOF), a2(NDOF)
    LOGICAL :: mask(NE), conv, stalled
    CHARACTER(400) :: em

    CALL hanging_line(NE, conn, l0, ea, rho_a, q0, f_ext, fixed)
    v0 = 0.0_wp
    ba = 500.0_wp
    CALL CD_Init_Model(twin, q0, v0, conn, l0, ea, rho_a, .FALSE., f_ext, fixed, cfg, es, em, ba=ba)
    CALL CD_Init_Model(model, q0, v0, conn, l0, ea, rho_a, .FALSE., f_ext, fixed, cfg, es, em, ba=ba)
    CALL require(es == CD_MODEL_OK, 'taken back: init: '//TRIM(em))
    mask = .FALSE.
    mask(3) = .TRUE.
    mask(8) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_OK, 'taken back: cut: '//TRIM(em))
    mask = .FALSE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_OK .AND. .NOT. CD_Model_Is_Cut(model, 3), 'taken back: '//TRIM(em))
    DO s = 1, 20
      CALL CD_Step_Model(twin, 0.005_wp, conv, stalled, ni, es, em)
      CALL CD_Step_Model(model, 0.005_wp, conv, stalled, ni, es, em)
      CALL require(es == CD_MODEL_OK .AND. conv, 'taken back: step: '//TRIM(em))
    END DO
    CALL CD_Get_Model_State(twin, q1, v1, a1, es, em)
    CALL CD_Get_Model_State(model, q2, v2, a2, es, em)
    CALL require(nan_max_abs(q1 - q2) <= 0.0_wp .AND. nan_max_abs(v1 - v2) <= 0.0_wp .AND. &
                 nan_max_abs(a1 - a2) <= 0.0_wp, 'taken back: bit-identical to the line that was never cut')
    CALL CD_End_Model(twin, es, em)
    CALL CD_End_Model(model, es, em)
  END SUBROUTINE case_cut_taken_back

  SUBROUTINE case_model_refusals()
    INTEGER, PARAMETER :: NE = 6
    TYPE(CD_ModelType) :: model
    TYPE(GenAlphaConfig) :: cfg
    INTEGER :: conn(2, NE), fixed(3), es
    REAL(wp) :: l0(NE), ea(NE), rho_a(NE), q0(3*NE + 3), f_ext(3*NE + 3), v0(3*NE + 3)
    LOGICAL :: mask(NE)
    CHARACTER(400) :: em

    mask = .FALSE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es /= CD_MODEL_OK, 'refusal: a model that is not initialized')
    CALL hanging_line(NE, conn, l0, ea, rho_a, q0, f_ext, fixed)
    v0 = 0.0_wp
    CALL CD_Init_Model(model, q0, v0, conn, l0, ea, rho_a, .FALSE., f_ext, fixed, cfg, es, em)
    CALL CD_Set_Model_Cuts(model, mask(1:3), es, em)
    CALL require(es == CD_MODEL_BADINPUT, 'refusal: mask size')
    mask(1) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_BADINPUT .AND. INDEX(em, 'first or last') > 0, 'refusal: first element')
    mask = .FALSE.
    mask(NE) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_BADINPUT, 'refusal: last element')
    mask = .FALSE.
    mask(3:4) = .TRUE.
    CALL CD_Set_Model_Cuts(model, mask, es, em)
    CALL require(es == CD_MODEL_BADINPUT .AND. INDEX(em, 'neighbouring') > 0, 'refusal: neighbours')
    CALL require(.NOT. CD_Model_Is_Cut(model, 3), 'refusal: a refused cut changes nothing')
    CALL CD_End_Model(model, es, em)
  END SUBROUTINE case_model_refusals

  SUBROUTINE write_chain_deck(path, rows, tmax, options, nseg, ei, extra_section)
    !! One chain from a held fairlead to an anchor, line 1, End A at the fairlead; rows are the
    !! FAILURE rows, separated by "|".
    CHARACTER(*), INTENT(IN) :: path, rows
    REAL(wp), INTENT(IN) :: tmax
    CHARACTER(*), INTENT(IN), OPTIONAL :: options, extra_section
    INTEGER, INTENT(IN), OPTIONAL :: nseg
    REAL(wp), INTENT(IN), OPTIONAL :: ei
    INTEGER :: u, n
    REAL(wp) :: bend
    n = 50
    IF (PRESENT(nseg)) n = nseg
    bend = 0.0_wp
    IF (PRESENT(ei)) bend = ei
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    WRITE (u, '(A)') 'A chain that breaks at an arc length', '--- LINE TYPES ---', &
      'Name Diam Mass EA BA EI Cdn Cdt Can Cat', '(-) (m) (kg/m) (N) (-) (Nm2) (-) (-) (-) (-)'
    WRITE (u, '(A,ES12.4,A)') 'main 0.333 685.0 3.27e9 -1.0 ', bend, ' 1.37 0.64 1.0 0.0'
    WRITE (u, '(A)') '--- POINTS ---', 'ID Type X Y Z', '(-) (-) (m) (m) (m)', '1 Coupled 58.0 0.0 -10.66', &
      '2 Fixed 837.6 0.0 -200.0', '--- LINES ---', 'ID NodeA NodeB Outputs', '(-) (-) (-) (-)', '1 1 2 -', &
      '--- SECTIONS ---', 'LineID LineType Length NumSegs', '(-) (-) (m) (-)'
    WRITE (u, '(A,I0)') '1 main 850.0 ', n
    IF (LEN_TRIM(rows) > 0) THEN
      WRITE (u, '(A)') '--- FAILURE ---', 'FailID Point Lines FailTime FailTen', '(-) (-) (-) (s) (N)'
      CALL write_rows(u, rows)
    END IF
    IF (PRESENT(extra_section)) CALL write_rows(u, extra_section)
    WRITE (u, '(A)') '--- OPTIONS ---', '9.80665 g', '1025.0 rhoW', '200.0 WtrDpth', '1.0e5 kBot', '1.0e4 cBot', &
      '0.05 dtM'
    WRITE (u, '(F0.3,A)') tmax, ' TMax'
    IF (PRESENT(options)) CALL write_rows(u, options)
    WRITE (u, '(A)') '--- OUTPUTS ---', 'FairTen1 AnchTen1'
    IF (n >= 30) WRITE (u, '(A)') 'Ten1N10 Ten1N11 Ten1N9 L1N11Pz L1N30Pz'
    WRITE (u, '(A)') '--- need this line ---'
    CLOSE (u)
  END SUBROUTINE write_chain_deck

  SUBROUTINE write_rows(u, rows)
    INTEGER, INTENT(IN) :: u
    CHARACTER(*), INTENT(IN) :: rows
    INTEGER :: i, j
    i = 1
    DO
      j = INDEX(rows(i:), '|')
      IF (j == 0) EXIT
      WRITE (u, '(A)') rows(i:i + j - 2)
      i = i + j
    END DO
    WRITE (u, '(A)') rows(i:)
  END SUBROUTINE write_rows

  SUBROUTINE read_rows(path, a, n)
    CHARACTER(*), INTENT(IN) :: path
    REAL(wp), INTENT(OUT) :: a(:, :)
    INTEGER, INTENT(OUT) :: n
    INTEGER :: u, ios
    CHARACTER(16) :: head
    n = 0
    a = 0.0_wp
    OPEN (NEWUNIT=u, FILE=path, STATUS='OLD', ACTION='READ', IOSTAT=ios)
    IF (ios /= 0) RETURN
    READ (u, '(A)') head
    READ (u, '(A)') head
    DO WHILE (n < SIZE(a, 2))
      READ (u, *, IOSTAT=ios) a(:, n + 1)
      IF (ios /= 0) EXIT
      n = n + 1
    END DO
    CLOSE (u)
  END SUBROUTINE read_rows

  SUBROUTINE case_deck_run()
    !! The break at 160 m of a 17 m mesh cuts the tenth segment, whose middle is at 161.5 m.
    INTEGER, PARAMETER :: NROW = 6100
    REAL(wp), PARAMETER :: TFAIL = 20.0_wp
    REAL(wp), ALLOCATABLE :: a(:, :), b(:, :)
    REAL(wp) :: w, thr
    INTEGER :: es, na, nb, i, k
    LOGICAL :: conv
    CHARACTER(1024) :: em

    ALLOCATE (a(8, NROW), b(8, NROW))
    CALL write_chain_deck('break_none.dat', '', 30.0_wp, options='airy 4.0 9.0 30.0 waves')
    CALL write_chain_deck('break_time.dat', '1 L1@160 1 20.0 0', 30.0_wp, options='airy 4.0 9.0 30.0 waves')
    CALL CD_Run_Deck_Driver('break_none.dat', 'break_none', conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, 'deck: intact run: '//TRIM(em))
    CALL CD_Run_Deck_Driver('break_time.dat', 'break_time', conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, 'deck: broken run: '//TRIM(em))
    CALL read_rows('break_none.out', a, na)
    CALL read_rows('break_time.out', b, nb)
    CALL require(na == nb .AND. na > 600, 'deck: rows')
    k = COUNT(a(1, 1:na) < TFAIL - 1.0e-6_wp)
    CALL require(nan_max_abs(a(:, 1:k) - b(:, 1:k)) <= 0.0_wp, 'deck: bit-identical until the trigger')
    CALL require(ABS(a(2, k + 1) - b(2, k + 1)) <= 0.0_wp .OR. b(4, k + 1) <= 0.0_wp, 'deck: the row fires at its time')
    CALL require(nan_max_abs(b(4:5, k + 1:nb)) <= 0.0_wp .AND. MINVAL(b(4:5, 1:k)) > 1.0e6_wp, &
                 'deck: no tension at both new ends')

    ! at rest: 161.5 m of chain hang from the fairlead, the rest lies on the seabed
    CALL write_chain_deck('break_rest.dat', '1 L1@160 1 1.0 0', 300.0_wp)
    CALL CD_Run_Deck_Driver('break_rest.dat', 'break_rest', conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, 'deck: run to rest: '//TRIM(em))
    CALL read_rows('break_rest.out', b, nb)
    w = (685.0_wp - 1025.0_wp*0.25_wp*PI*0.333_wp**2)*GRAV
    CALL require(ABS(b(2, nb) - 161.5_wp*w) < 1.0e-3_wp*161.5_wp*w, 'deck: hanging weight at the fairlead')
    CALL require(ABS(b(6, nb) - 25.5_wp*w) < 1.0e-3_wp*25.5_wp*w, 'deck: tension two segments above the free end')
    CALL require(ABS(b(7, nb) + 200.0_wp) < 0.5_wp .AND. ABS(b(8, nb) + 200.0_wp) < 0.5_wp, &
                 'deck: the anchor piece lies on the seabed')
    WRITE (*, '(A,2F12.1)') '  fairlead tension at rest and weight of 161.5 m of chain [N]:', b(2, nb), 161.5_wp*w

    ! the tension trigger reads the segment that breaks: fired at the first step it is in reach
    thr = 0.9_wp*0.5_wp*(a(4, 1) + a(5, 1))
    WRITE (em, '(A,ES14.6)') '1 L1@160 1 0 ', thr
    CALL write_chain_deck('break_ten.dat', TRIM(em), 2.0_wp)
    CALL CD_Run_Deck_Driver('break_ten.dat', 'break_ten', conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, 'deck: tension trigger: '//TRIM(em))
    CALL read_rows('break_ten.out', b, nb)
    CALL require(b(4, 1) > thr .AND. nan_max_abs(b(4:5, 3:nb)) <= 0.0_wp, 'deck: the tension trigger fires')
    WRITE (em, '(A,ES14.6)') '1 L1@160 1 0 ', 10.0_wp*thr
    CALL write_chain_deck('break_high.dat', TRIM(em), 2.0_wp)
    CALL CD_Run_Deck_Driver('break_high.dat', 'break_high', conv, es, em)
    CALL read_rows('break_high.out', b, nb)
    CALL require(es == CD_DECKDRV_OK .AND. MINVAL(b(4:5, 1:nb)) > thr, 'deck: a tension out of reach never fires')

    ! two breaks and both ends off: four pieces, all on the seabed or falling
    CALL write_chain_deck('break_many.dat', '1 L1@160 1 1.0 0|2 L1@400 1 1.0 0|3 P1 1 1.5 0|4 P2 1 1.0 0', 60.0_wp)
    CALL CD_Run_Deck_Driver('break_many.dat', 'break_many', conv, es, em)
    CALL require(es == CD_DECKDRV_OK .AND. conv, 'deck: breaks beside detached ends: '//TRIM(em))
    CALL read_rows('break_many.out', b, nb)
    CALL require(nb > 1190 .AND. nan_max_abs(b(4:5, nb)) <= 0.0_wp .AND. b(2, nb) < 1.0e6_wp, 'deck: four pieces')
    DO i = 1, nb
      IF (ANY(ABS(b(:, i)) > 1.0e8_wp)) EXIT
    END DO
    CALL require(i > nb, 'deck: four pieces stay plausible')
  END SUBROUTINE case_deck_run

  SUBROUTINE case_deck_refusals()
    CALL refused('1 L1@0 1 1 0', 'must lie inside the line')
    CALL refused('1 L1@850 1 1 0', 'must lie inside the line')
    CALL refused('1 L1@-5 1 1 0', 'must lie inside the line')
    CALL refused('1 L1@10 1 1 0', 'first segment')
    CALL refused('1 L1@845 1 1 0', 'last segment')
    CALL refused('1 L9@100 9 1 0', 'undefined line 9')
    CALL refused('1 L1@100 2 1 0', 'must be 1')
    CALL refused('1 L1 1 1 0', 'L<line>@<arc length>')
    CALL refused('1 L1@abc 1 1 0', 'L<line>@<arc length>')
    CALL refused('1 L1@100 1 0 0', 'can never fire')
    CALL refused('1 L1@100 1 1 0|2 L1@110 1 2 0', 'neighbouring segment')
    CALL refused('1 L1@400 1 1 0', 'at least 3 segments', nseg=2)
    CALL refused('1 L1@400 1 1 0', 'finite-EI', ei=1.0e4_wp)
  END SUBROUTINE case_deck_refusals

  SUBROUTINE refused(rows, words, nseg, ei)
    CHARACTER(*), INTENT(IN) :: rows, words
    INTEGER, INTENT(IN), OPTIONAL :: nseg
    REAL(wp), INTENT(IN), OPTIONAL :: ei
    INTEGER :: es
    LOGICAL :: conv
    CHARACTER(1024) :: em
    CALL write_chain_deck('break_bad.dat', rows, 2.0_wp, nseg=nseg, ei=ei)
    CALL CD_Run_Deck_Driver('break_bad.dat', 'break_bad', conv, es, em)
    CALL require(es /= CD_DECKDRV_OK .AND. INDEX(em, words) > 0, 'refusal of "'//rows//'": '//TRIM(em))
  END SUBROUTINE refused

  SUBROUTINE write_spread_deck(path, rows, cable, friction)
    !! Three chains to a vessel, the first two on one fairlead, and a finite-EI cable (line 9)
    !! between their rows.
    CHARACTER(*), INTENT(IN) :: path, rows
    LOGICAL, INTENT(IN) :: cable
    CHARACTER(*), INTENT(IN), OPTIONAL :: friction
    INTEGER :: u
    OPEN (NEWUNIT=u, FILE=path, STATUS='REPLACE', ACTION='WRITE')
    WRITE (u, '(A)') 'Chains that break inside, beside a finite-EI cable', '--- LINE TYPES ---', &
      'Name Diam Mass EA BA EI Cdn Cdt Can Cat', '(-) (m) (kg/m) (N) (-) (Nm2) (-) (-) (-) (-)', &
      'main 0.333 685.00 3.27e9 -1.0 0.0 2.0 0.4 0.82 0.27'
    IF (cable) WRITE (u, '(A)') 'bare 0.16 36.70 4.69e8 0.0 1.99e4 1.2 0.1 1.0 0.0', &
      'buoy 0.29 59.53 4.69e8 0.0 1.99e4 1.2 0.1 1.0 0.0'
    WRITE (u, '(A)') '--- POINTS ---', 'ID Type X Y Z', '(-) (-) (m) (m) (m)', '1 Coupled -58.0 0.0 -14.0', &
      '2 Fixed -832.0 95.0 -200.0', '3 Fixed -832.0 -95.0 -200.0', '4 Coupled 58.0 0.0 -14.0', &
      '5 Fixed 837.6 0.0 -200.0'
    IF (cable) WRITE (u, '(A)') '30 Coupled 30.0 0.0 -20.0', '41 Fixed 500.0 0.0 -200.0'
    WRITE (u, '(A)') '--- LINES ---', 'ID NodeA NodeB Outputs', '(-) (-) (-) (-)', '7 1 2 -'
    IF (cable) WRITE (u, '(A)') '9 30 41 -'
    WRITE (u, '(A)') '12 1 3 -', '20 4 5 -', '--- SECTIONS ---', 'LineID LineType Length NumSegs', &
      '(-) (-) (m) (-)', '7 main 850.0 25', '12 main 850.0 25', '20 main 850.0 25'
    IF (cable) WRITE (u, '(A)') '9 bare 80.0 20', '9 buoy 100.0 25', '9 bare 420.0 42'
    IF (LEN_TRIM(rows) > 0) THEN
      WRITE (u, '(A)') '--- FAILURE ---', 'FailID Point Lines FailTime FailTen', '(-) (-) (-) (s) (N)'
      CALL write_rows(u, rows)
    END IF
    WRITE (u, '(A)') '--- OPTIONS ---', '9.80665 g', '1025.0 rhoW', '200.0 WtrDpth', '3.0e6 kBot', '3.0e5 cBot'
    IF (PRESENT(friction)) WRITE (u, '(2A)') friction, ' frictionMu'
    WRITE (u, '(A)') '--- OUTPUTS ---', 'FairTen7 AnchTen7 Ten7N10 Ten7N11 L7N11Px L7N10Pz', &
      'FairTen12 AnchTen12 Ten12N5 L12N5Pz', 'FairTen20 AnchTen20'
    IF (cable) WRITE (u, '(A)') 'FairTen9'
    WRITE (u, '(A)') '--- end ---'
    CLOSE (u)
  END SUBROUTINE write_spread_deck

  SUBROUTINE case_coupled()
    TYPE(CD_AGG_ModuleType) :: ref, agg, rst
    REAL(wp), PARAMETER :: DT = 0.05_wp
    INTEGER, PARAMETER :: NFIRE = 6, NEND = 60, NCH = 13
    ! rows 1 and 2 fire at the same step, row 3 (a fairlead detach) two steps later
    CHARACTER(*), PARAMETER :: ROWS = '1 L7@330 7 0.27 0.0|2 L12@160 12 0.27 0.0|3 P4 20 0.37 0.0'
    REAL(wp) :: r0(3, 3), vel(3, 3), acc(3, 3), tgt(3, 3), p3(3, 3), v3(3, 3), a3(3, 3), ld(3, 3), ldr(3, 3)
    REAL(wp) :: v(NCH), vref(NCH), vk(NCH), ld_keep(3, 3), ar, w
    INTEGER :: es, ni, s, nd, k
    LOGICAL :: cv, st, flg(3)
    CHARACTER(1024) :: em

    ! friction: a deck whose rows are all inside lines has no point to release and keeps it
    CALL write_spread_deck('break_fric.dat', '1 L7@330 7 0.27 0.0', .FALSE., friction='0.35')
    CALL CD_AGG_Init_From_Deck(rst, 'break_fric.dat', DT, es, em)
    CALL require(es == CD_AGG_OK, 'coupled: friction beside a break: '//TRIM(em))
    IF (es == CD_AGG_OK) THEN
      DO k = 1, 3
        CALL require(CD_System_Line_Has_Friction(rst%sys%fast%system, k), 'coupled: the chains keep the friction')
      END DO
    END IF
    CALL CD_AGG_End(rst, es, em)
    CALL write_spread_deck('break_cable.dat', '1 L9@330 9 0.27 0.0', .TRUE.)
    CALL CD_AGG_Init_From_Deck(rst, 'break_cable.dat', DT, es, em)
    CALL require(es /= CD_AGG_OK .AND. INDEX(em, 'finite-EI') > 0, 'coupled: a cable is refused: '//TRIM(em))

    CALL write_spread_deck('break_ref.dat', '', .TRUE.)
    CALL write_spread_deck('break_agg.dat', ROWS, .TRUE.)
    CALL CD_AGG_Init_From_Deck(ref, 'break_ref.dat', DT, es, em)
    CALL require(es == CD_AGG_OK, 'coupled: intact init: '//TRIM(em))
    CALL CD_AGG_Init_From_Deck(agg, 'break_agg.dat', DT, es, em)
    CALL require(es == CD_AGG_OK, 'coupled: init: '//TRIM(em))
    IF (es /= CD_AGG_OK) RETURN
    CALL require(CD_AGG_NFailures(agg) == 3 .AND. CD_AGG_NumChannels(agg) == NCH, 'coupled: rows and channels')
    CALL CD_AGG_GetMovingPointMesh(ref, r0, vel, acc, ldr, es, em)
    w = 2.0_wp*PI/8.0_wp
    DO s = 1, NEND
      ar = w*REAL(s, wp)*DT
      tgt = r0
      vel = 0.0_wp
      acc = 0.0_wp
      tgt(1, :) = r0(1, :) + 0.5_wp*(1.0_wp - COS(ar))
      vel(1, :) = 0.5_wp*w*SIN(ar)
      acc(1, :) = 0.5_wp*w*w*COS(ar)
      CALL CD_AGG_Step_Moving(ref, DT, tgt, vel, acc, cv, st, ni, es, em)
      CALL require(es == CD_AGG_OK .AND. cv, 'coupled: intact step: '//TRIM(em))
      IF (s == NFIRE .OR. s == NFIRE + 2) THEN
        ! as a correction iteration does: past the break, back, and again, with another motion first
        CALL CD_AGG_Snapshot(agg, es, em)
        CALL CD_AGG_Step_Moving(agg, DT, tgt + 0.02_wp, vel, acc, cv, st, ni, es, em, t_committed=REAL(s, wp)*DT)
        CALL CD_AGG_Restore(agg, es, em)
        CALL CD_AGG_Get_Failure_Flags(agg, flg, es, em)
        CALL require(flg(3) .EQV. .FALSE., 'coupled: the rewind takes the detach back')
        CALL require(flg(1) .EQV. s > NFIRE, 'coupled: the rewind takes the breaks back')
        CALL CD_AGG_Snapshot(agg, es, em)
        CALL CD_AGG_Step_Moving(agg, DT, tgt, vel, acc, cv, st, ni, es, em, t_committed=REAL(s, wp)*DT)
        CALL CD_AGG_EvalChannels(agg, vk, nd, es, em)
        CALL CD_AGG_CalcOutput(agg, es, em)
        CALL CD_AGG_GetMovingPointMesh(agg, p3, v3, a3, ld_keep, es, em)
        CALL CD_AGG_Restore(agg, es, em)
        CALL require(es == CD_AGG_OK, 'coupled: rewind: '//TRIM(em))
      END IF
      CALL CD_AGG_Step_Moving(agg, DT, tgt, vel, acc, cv, st, ni, es, em, t_committed=REAL(s, wp)*DT)
      CALL require(es == CD_AGG_OK .AND. cv, 'coupled: step: '//TRIM(em))
      IF (es /= CD_AGG_OK) RETURN
      CALL CD_AGG_Get_Failure_Flags(agg, flg, es, em)
      CALL require((flg(1) .EQV. s >= NFIRE) .AND. (flg(2) .EQV. s >= NFIRE) .AND. (flg(3) .EQV. s >= NFIRE + 2), &
                   'coupled: the rows fire at their times')
      CALL CD_AGG_EvalChannels(ref, vref, nd, es, em)
      CALL CD_AGG_EvalChannels(agg, v, nd, es, em)
      CALL require(es == CD_AGG_OK .AND. nd == NCH, 'coupled: channels: '//TRIM(em))
      CALL CD_AGG_CalcOutput(ref, es, em)
      CALL CD_AGG_GetMovingPointMesh(ref, p3, v3, a3, ldr, es, em)
      CALL CD_AGG_CalcOutput(agg, es, em)
      CALL CD_AGG_GetMovingPointMesh(agg, p3, v3, a3, ld, es, em)
      IF (s == NFIRE .OR. s == NFIRE + 2) &
        CALL require(nan_max_abs(v - vk) <= 0.0_wp .AND. nan_max_abs(ld - ld_keep) <= 0.0_wp, &
                     'coupled: the re-advance repeats the break bit for bit')
      IF (s < NFIRE) CALL require(nan_max_abs(v - vref) <= 0.0_wp .AND. nan_max_abs(ld - ldr) <= 0.0_wp, &
                                  'coupled: bit-identical before the break')
      IF (s >= NFIRE) CALL require(nan_max_abs(v([3, 4, 9])) <= 0.0_wp, 'coupled: no tension at the new ends')
      CALL require(ABS(v(NCH) - vref(NCH)) <= 0.0_wp, 'coupled: the cable does not feel the breaks')

      ! a fresh instance overlaid with the state, as a checkpoint reload does
      IF (s == NFIRE - 1 .OR. s == NFIRE + 1 .OR. s == NEND - 10) THEN
        CALL CD_AGG_End(rst, es, em)
        CALL CD_AGG_Init_From_Deck(rst, 'break_agg.dat', DT, es, em)
        CALL require(es == CD_AGG_OK, 'coupled: restart init: '//TRIM(em))
        CALL overlay_state(agg, rst)
      ELSE IF (s >= NFIRE .AND. s < NFIRE + 8 .OR. s > NEND - 10) THEN
        CALL CD_AGG_Step_Moving(rst, DT, tgt, vel, acc, cv, st, ni, es, em, t_committed=REAL(s, wp)*DT)
        CALL require(es == CD_AGG_OK .AND. cv, 'coupled: restarted step: '//TRIM(em))
        CALL CD_AGG_EvalChannels(rst, vk, nd, es, em)
        CALL require(nan_max_abs(v - vk) <= 1.0e-9_wp*MAX(1.0_wp, nan_max_abs(v)), &
                     'coupled: the restarted run continues the saved one')
      END IF
    END DO
    ! both pieces still load what holds them: the vessel and the anchors
    CALL require(v(1) > 1.0e5_wp .AND. v(1) < vref(1), 'coupled: the broken chain still hangs on the vessel')
    CALL require(v(2) > 1.0e4_wp .AND. v(8) > 1.0e4_wp, 'coupled: the anchor pieces still hold on')
    CALL require(ld(3, 1) < 0.0_wp, 'coupled: the fairlead of the broken chains is loaded downward')
    WRITE (*, '(A,3ES12.4,A,3ES12.4)') '  coupled: FairTen7/12/20 intact', vref([1, 7, 11]), ' broken', v([1, 7, 11])
    CALL CD_AGG_End(ref, es, em)
    CALL CD_AGG_End(agg, es, em)
    CALL CD_AGG_End(rst, es, em)
  END SUBROUTINE case_coupled

  SUBROUTINE overlay_state(src, dst)
    !! Overlay dst, fresh from the same deck, with the state of src in the order the OpenFAST shell
    !! reloads a checkpoint: failure flags, point store, coupled motion, line interiors, cables.
    TYPE(CD_AGG_ModuleType), INTENT(INOUT) :: src, dst
    REAL(wp), ALLOCATABLE :: q(:), qd(:), qdd(:), pst(:), buf(:)
    LOGICAL, ALLOCATABLE :: flags(:)
    INTEGER :: es, n, il
    CHARACTER(1024) :: em

    ALLOCATE (flags(CD_AGG_NFailures(src)))
    CALL CD_AGG_Get_Failure_Flags(src, flags, es, em)
    CALL CD_AGG_Set_Failure_Flags(dst, flags, es, em)
    CALL require(es == CD_AGG_OK, 'overlay: flags: '//TRIM(em))
    ALLOCATE (pst(9*CD_System_NDynamicPoints(src%sys%fast%system)))
    CALL CD_Get_System_DynamicPoint_States(src%sys%fast%system, pst, es, em)
    CALL CD_Set_System_DynamicPoint_States(dst%sys%fast%system, pst, es, em)
    CALL require(es == CD_SYSTEM_OK, 'overlay: points: '//TRIM(em))
    n = CD_System_NSystemCoupledDOF(src%sys%fast%system)
    ALLOCATE (q(n), qd(n), qdd(n))
    CALL CD_Get_System_CoupledMotion(src%sys%fast%system, q, qd, qdd, es, em)
    CALL CD_Update_System_CoupledMotion(dst%sys%fast%system, q, qd, qdd, es, em)
    CALL require(es == CD_SYSTEM_OK, 'overlay: motion: '//TRIM(em))
    DO il = 1, CD_System_NLines(src%sys%fast%system, es, em)
      n = CD_System_Line_NDOF(src%sys%fast%system, il, es, em)
      DEALLOCATE (q, qd, qdd)
      ALLOCATE (q(n), qd(n), qdd(n))
      CALL CD_Get_System_Line_State(src%sys%fast%system, il, q, qd, qdd, es, em)
      CALL CD_Update_System_Line_Interior_State(dst%sys%fast%system, il, q(4:n - 3), qd(4:n - 3), es, em, &
                                                a_interior=qdd(4:n - 3))
      CALL require(es == CD_SYSTEM_OK, 'overlay: interiors: '//TRIM(em))
    END DO
    DO il = 1, SIZE(src%cables)
      ALLOCATE (buf(CD_HFMF_MirrorSize(src%cables(il))))
      CALL CD_HFMF_PackMirror(src%cables(il), buf, es, em)
      CALL CD_HFMF_UnpackMirror(dst%cables(il), buf, src%cables(il)%line%t, es, em)
      CALL require(es == CD_HFMF_OK, 'overlay: cable: '//TRIM(em))
      DEALLOCATE (buf)
    END DO
    CALL CD_AGG_Refresh_PointMesh(dst, es, em)
    CALL require(es == CD_AGG_OK, 'overlay: mesh: '//TRIM(em))
  END SUBROUTINE overlay_state

END PROGRAM test_line_break
