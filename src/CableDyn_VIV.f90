! File: src/CableDyn_VIV.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
MODULE CableDyn_VIV
  !! Cross-flow vortex-induced vibration (VIV) of EI = 0 line nodes: the synchronisation
  !! model of Thorsen, Saevik and Larsen (J. Fluids Struct. 49, 2014, 135-148; 61, 2016,
  !! 1-19) in the form MoorDyn v2 implements it (LINE TYPES columns Cl dF cF; Davies et al.,
  !! J. Fluids Struct. 146, 2026, 104651). Pure node kernels; the model layer
  !! (CableDyn_Model) owns the phase state and the time integration.
  !!
  !! At an interior node with unit tangent q (the chord of its two neighbours), velocity r',
  !! acceleration r'' and ambient fluid velocity u:
  !!
  !!   v_r = u - r'              relative fluid velocity
  !!   v_n = v_r - (q.v_r) q     its component normal to the line, U = |v_n|
  !!   e   = q x v_n / U         cross-flow unit vector
  !!   y'  = r'.e ,  y'' = r''.e cross-flow velocity and acceleration of the node
  !!
  !! The cross-flow velocity phase is phi_y = atan2(-y''/rms(y''), y'/rms(y')) in [0, 2 pi),
  !! with running RMS values. The vortex-shedding (lift) phase phi obeys
  !!
  !!   d phi/dt = 2 pi f_hat U / D ,   f_hat = cF + dF sin(phi_y - phi)
  !!
  !! so the shedding frequency locks onto the cross-flow motion inside the non-dimensional
  !! synchronisation band cF +- dF, and the lift force on the node is
  !!
  !!   F = C cos(phi) U (q x v_n) ,   C = sum over the node's two elements of
  !!                                      (1/2 l0_e w_e) (1/2 rho D_e Cl_e)
  !!
  !! (w_e the submerged fraction of element e): per unit length 1/2 rho D Cl U^2 cos(phi)
  !! along e, exactly MoorDyn's Lf = 1/2 rho_w d |Vp| Cl cos(phi) (q x Vp) l_node.
  !!
  !! In-line VIV (Ulveseter, Thorsen, Saevik and Larsen, Mar. Struct. 60, 2018, 241-260,
  !! Eq. 1, 2, 6 and 7): a second shedding force along the relative normal flow,
  !!
  !!   F_x = C_x cos(phi_x) U v_n ,   per unit length 1/2 rho D C_vx U v_n cos(phi_x)
  !!
  !! whose phase is slaved to twice the cross-flow shedding rate with a free band alpha,
  !!
  !!   d phi_x/dt = 2 (d phi/dt) [1 + alpha sin(phi_xd - phi_x)]
  !!
  !! phi_xd the phase of the in-line velocity x' = r'.v_n/U from x', x'' normalised by their
  !! running RMS values, as phi_y.
  !!
  !! Stochastic synchronisation (Ulveseter, Thorsen, Saevik and Larsen, Mar. Struct. 56, 2017,
  !! 260-280, Eq. 6 and Fig. 4): the band centre cF of a node becomes the slowly varying process
  !!
  !!   F0(t) = cF + sum_i a sin(p_i + 2 pi f_i theta(t)),   d theta/dt = U/D
  !!
  !! of N_f components with a flat spectrum up to c cF (f_i = (i - 1/2) c cF/N_f, a = sigma
  !! sqrt(2/N_f), so F0 has the standard deviation sigma), each advancing at its non-dimensional
  !! frequency times U/D as the shedding phase does, with random start phases p_i of the node
  !! (CD_VIV_Sto_Node); the nodes are independent.
  !!
  !! Load convention (CableDyn_Hydro, CD_Cable_Dynamic_Load_Proc): `force` is the external
  !! load; the Jacobians are residual contributions, -dF/d(node velocity) and
  !! -dF/d(neighbour positions) through the node tangent. The wetted-fraction factor in C is
  !! held at its current value in the Jacobians (it moves only for an element that crosses
  !! the waterline); the residual itself is exact.
  USE, INTRINSIC :: ISO_FORTRAN_ENV, ONLY: INT64
  USE CableDyn_Precision, ONLY: wp, CD_ZERO, CD_ONE
  IMPLICIT NONE
  PRIVATE

  PUBLIC :: CD_VIV_Node_Lift
  PUBLIC :: CD_VIV_Lift_Per_Length
  PUBLIC :: CD_VIV_Crossflow_Motion
  PUBLIC :: CD_VIV_Crossflow_Along
  PUBLIC :: CD_VIV_Phase_Rate
  PUBLIC :: CD_VIV_Mean_Square
  PUBLIC :: CD_VIV_Mean_Square_Weight
  PUBLIC :: CD_VIV_Filter_Linear
  PUBLIC :: CD_VIV_Wrap_Phase
  PUBLIC :: CD_VIV_Node_Inline
  PUBLIC :: CD_VIV_Inline_Per_Length
  PUBLIC :: CD_VIV_Inline_Phase_Rate
  PUBLIC :: CD_VIV_Wake_Advance
  PUBLIC :: CD_VIV_Wake_Stream_Factor
  PUBLIC :: CD_VIV_Amplitude_Update
  PUBLIC :: CD_VIV_Table
  PUBLIC :: CD_VIV_Check_Amp_Table
  PUBLIC :: CD_VIV_Ambient_Crossflow_Rate
  PUBLIC :: CD_VIV_Sto_Node
  PUBLIC :: CD_VIV_Sto_Centre
  PUBLIC :: CD_VIV_Cycle_Init
  PUBLIC :: CD_VIV_Cycle_Update
  PUBLIC :: CD_VIV_Cycle_Valid

  !> MoorDyn's running-RMS window in time steps (Line%n_m): each step updates the stored
  !> mean square as ((n_m - 1) old + new) / n_m.
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_NM = 500
  !> MoorDyn's defaults of the synchronisation range dF and centre cF when a LINE TYPES row
  !> gives Cl only.
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_DEFAULT_DF = 0.08_wp
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_DEFAULT_CF = 0.18_wp
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_TWO_PI = 6.283185307179586476925286766559005768394_wp
  !> The in-line frequency band alpha of Ulveseter et al. (2018, Table 3) and Thorsen et al.
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_DEFAULT_IL_ALPHA = 0.15_wp
  !> The wake oscillator of Facchinetti, de Langre and Biolley (J. Fluids Struct. 19, 2004,
  !> 123-140, Sec. 3): Strouhal number, reference lift coefficient C_L0, van der Pol parameter
  !> epsilon and acceleration coupling A, fixed there from forced-wake data.
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_WAKE_DEFAULT_ST = 0.2_wp
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_WAKE_DEFAULT_CL0 = 0.3_wp
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_WAKE_DEFAULT_EPS = 0.3_wp
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_WAKE_DEFAULT_A = 12.0_wp
  !> The wake lift goes with the free-stream speed U_a, as the paper's does, where U_a is below
  !> this share of the relative normal speed U (CD_VIV_Wake_Stream_Factor). A cross-flow
  !> vibration at the wake frequency stays above it up to A/D = sqrt(3)/(2 pi St), 1.38 at St 0.2.
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_WAKE_STREAM_SHARE = 0.5_wp
  !> Rows of the per-node VIV motion statistics: the running mean squares of the cross-flow
  !> velocity and acceleration (CD_VIV_NMS), and with an amplitude table (VIV AMPLITUDE section)
  !> the four values of the amplitude estimate after them (CD_VIV_NMS_AMP; CD_VIV_Amplitude_Update).
  !> With a flow frame as well (VIV FRAME section, filter time Tf > 0) the node's velocity low-pass
  !> filtered over Tf follows them in rows 7:9 (CD_VIV_NMS_FRAME). The model layers append the step
  !> predictor of the synchronisation model after these rows: the cross-flow phase rate at the
  !> mid-point of the last step (and the in-line one after it with in-line VIV), from which the next
  !> step predicts the phase its lift takes. On a wake-oscillator line row 2 holds the predictor
  !> instead, the cross-flow acceleration at the mid-point of the last step.
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_NMS = 2
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_NMS_AMP = 6
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_NMS_FRAME = 9
  !> The smoothing of the amplitude estimate per time step, k_a dt of Thorsen et al. (2016, Eq. 9).
  REAL(wp), PARAMETER, PUBLIC :: CD_VIV_AMP_KDT = 0.1_wp
  !> The most rows of one line type's amplitude table.
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_AMP_MAXP = 32
  !> The most frequency components of the stochastic band centre of a node (CD_VIV_Sto_Node), and
  !> the number Ulveseter et al. (2017, Sec. 3) take.
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_STO_MAXF = 1000
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_STO_DEFAULT_NF = 100
  !> The cycle-mean flow frame (VIV FRAME method `cycle`; CD_VIV_Cycle_Update): samples per window
  !> T, and the rows of its state per node, the time since the last sample, the ring position of
  !> that sample and the ring of CD_VIV_CYC_NB + 2 samples of the integral of the velocity (three
  !> components each), held relative to the integral at the committed time.
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_CYC_NB = 64
  INTEGER, PARAMETER, PUBLIC :: CD_VIV_NMS_CYC = 2 + 3*(CD_VIV_CYC_NB + 2)

  !> Chord below which a node tangent is undefined (a collapsed pair of neighbours).
  REAL(wp), PARAMETER :: TINY_CHORD = 1.0e-12_wp

CONTAINS

  PURE SUBROUTINE node_frame(r_prev, r_next, rd, u, q, chord, vr, vn, un, ok)
    !! Unit tangent from the neighbour chord and the normal relative velocity of a node.
    REAL(wp), INTENT(IN) :: r_prev(3), r_next(3), rd(3), u(3)
    REAL(wp), INTENT(OUT) :: q(3), chord, vr(3), vn(3), un
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp) :: c(3)

    c = r_next - r_prev
    chord = SQRT(c(1)*c(1) + c(2)*c(2) + c(3)*c(3))
    ok = chord > TINY_CHORD
    IF (.NOT. ok) THEN
      q = CD_ZERO
      vr = CD_ZERO
      vn = CD_ZERO
      un = CD_ZERO
      RETURN
    END IF
    q = c/chord
    vr = u - rd
    vn = vr - (q(1)*vr(1) + q(2)*vr(2) + q(3)*vr(3))*q
    un = SQRT(vn(1)*vn(1) + vn(2)*vn(2) + vn(3)*vn(3))
  END SUBROUTINE node_frame

  PURE FUNCTION cross3(a, b) RESULT(c)
    REAL(wp), INTENT(IN) :: a(3), b(3)
    REAL(wp) :: c(3)
    c(1) = a(2)*b(3) - a(3)*b(2)
    c(2) = a(3)*b(1) - a(1)*b(3)
    c(3) = a(1)*b(2) - a(2)*b(1)
  END FUNCTION cross3

  PURE SUBROUTINE CD_VIV_Node_Lift(r_prev, r_next, rd, u, coef, phi, force, ok, jac_v, jac_prev, jac_next, ufree)
    !! Lift force on one node, F = coef cos(phi) U (q x v_n), and optionally its residual
    !! Jacobians (all three present or none): jac_v = -dF/dr', jac_prev = -dF/dr_prev,
    !! jac_next = -dF/dr_next. ok = .FALSE. (and F = 0) when the two neighbours coincide. ufree
    !! (optional; the wake oscillator) is the free stream: F takes CD_VIV_Wake_Stream_Factor.
    REAL(wp), INTENT(IN) :: r_prev(3), r_next(3), rd(3), u(3), coef, phi
    REAL(wp), INTENT(OUT) :: force(3)
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: jac_v(3, 3), jac_prev(3, 3), jac_next(3, 3)
    REAL(wp), INTENT(IN), OPTIONAL :: ufree(3)
    REAL(wp) :: q(3), chord, vr(3), vn(3), un, w(3), s, alpha, f0(3), g, dgv(3), dgt(3)
    REAL(wp) :: dfdq(3, 3), dfdv(3, 3), proj(3, 3)
    INTEGER :: i, j

    force = CD_ZERO
    IF (PRESENT(jac_v)) THEN
      jac_v = CD_ZERO
      jac_prev = CD_ZERO
      jac_next = CD_ZERO
    END IF
    CALL node_frame(r_prev, r_next, rd, u, q, chord, vr, vn, un, ok)
    IF (.NOT. ok) RETURN
    s = coef*COS(phi)
    w = cross3(q, vn)
    IF (PRESENT(ufree)) THEN
      f0 = (s*un)*w
      CALL stream_factor(q, ufree, vr, g, dgv, dgt)
      s = s*g
    END IF
    force = (s*un)*w
    IF (.NOT. PRESENT(jac_v)) RETURN
    IF (.NOT. (un > CD_ZERO)) RETURN   ! F and its derivatives vanish with the normal flow
    ! w = q x v_n = q x v_r. dF/dv_r = s [w (x) v_n/U + U [q]x]; dr' enters v_r with a minus
    ! sign, so jac_v = -dF/dr' = +dF/dv_r.
    DO j = 1, 3
      DO i = 1, 3
        dfdv(i, j) = s*w(i)*vn(j)/un
      END DO
    END DO
    dfdv(1, 2) = dfdv(1, 2) - s*un*q(3)
    dfdv(1, 3) = dfdv(1, 3) + s*un*q(2)
    dfdv(2, 1) = dfdv(2, 1) + s*un*q(3)
    dfdv(2, 3) = dfdv(2, 3) - s*un*q(1)
    dfdv(3, 1) = dfdv(3, 1) - s*un*q(2)
    dfdv(3, 2) = dfdv(3, 2) + s*un*q(1)
    IF (PRESENT(ufree)) dfdv = dfdv + outer3(f0, dgv)
    jac_v = dfdv
    ! dF/dq = s [-(alpha/U) w (x) v_r - U [v_r]x], alpha = q.v_r (U^2 = |v_r|^2 - alpha^2 and
    ! d(q x v_r)/dq = -[v_r]x), chained through dq/dr_next = (I - q q^T)/chord = -dq/dr_prev.
    alpha = q(1)*vr(1) + q(2)*vr(2) + q(3)*vr(3)
    DO j = 1, 3
      DO i = 1, 3
        dfdq(i, j) = -s*(alpha/un)*w(i)*vr(j)
      END DO
    END DO
    dfdq(1, 2) = dfdq(1, 2) + s*un*vr(3)
    dfdq(1, 3) = dfdq(1, 3) - s*un*vr(2)
    dfdq(2, 1) = dfdq(2, 1) - s*un*vr(3)
    dfdq(2, 3) = dfdq(2, 3) + s*un*vr(1)
    dfdq(3, 1) = dfdq(3, 1) + s*un*vr(2)
    dfdq(3, 2) = dfdq(3, 2) - s*un*vr(1)
    IF (PRESENT(ufree)) dfdq = dfdq + outer3(f0, dgt)
    DO j = 1, 3
      DO i = 1, 3
        proj(i, j) = -q(i)*q(j)/chord
      END DO
      proj(j, j) = proj(j, j) + CD_ONE/chord
    END DO
    jac_next = -MATMUL(dfdq, proj)
    jac_prev = -jac_next
  END SUBROUTINE CD_VIV_Node_Lift

  PURE SUBROUTINE CD_VIV_Crossflow_Motion(r_prev, r_next, rd, rdd, u, yd, ydd, un, ok, xd, xdd)
    !! Cross-flow velocity y' and acceleration y'' of a node along e = q x v_n / U, and the
    !! normal relative flow speed U. Both are zero when there is no normal flow (MoorDyn's
    !! normalisation of a zero vector). Optionally (both or neither) the in-line velocity x' and
    !! acceleration x'' along v_n/U, zero in the same cases.
    REAL(wp), INTENT(IN) :: r_prev(3), r_next(3), rd(3), rdd(3), u(3)
    REAL(wp), INTENT(OUT) :: yd, ydd, un
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: xd, xdd
    REAL(wp) :: q(3), chord, vr(3), vn(3), e(3)

    yd = CD_ZERO
    ydd = CD_ZERO
    IF (PRESENT(xd)) THEN
      xd = CD_ZERO
      xdd = CD_ZERO
    END IF
    CALL node_frame(r_prev, r_next, rd, u, q, chord, vr, vn, un, ok)
    IF (.NOT. ok) RETURN
    IF (.NOT. (un > CD_ZERO)) RETURN
    e = cross3(q, vn)/un
    yd = rd(1)*e(1) + rd(2)*e(2) + rd(3)*e(3)
    ydd = rdd(1)*e(1) + rdd(2)*e(2) + rdd(3)*e(3)
    IF (PRESENT(xd)) THEN
      xd = (rd(1)*vn(1) + rd(2)*vn(2) + rd(3)*vn(3))/un
      xdd = (rdd(1)*vn(1) + rdd(2)*vn(2) + rdd(3)*vn(3))/un
    END IF
  END SUBROUTINE CD_VIV_Crossflow_Motion

  PURE SUBROUTINE CD_VIV_Lift_Per_Length(urel, rp, k, f, ok, jrel, jtan, ufree)
    !! Lift per unit length of a cable centreline point (the finite-EI cable's Gauss points),
    !! f = k U (t x v_r), with k = 1/2 rho D Cl cos(phi), the unit tangent t = rp/|rp| of the raw
    !! centreline derivative rp = dr/dxi, the relative flow v_r = urel and its normal speed U.
    !! Optionally (both or neither) its Jacobians jrel = df/dv_r and jtan = df/drp, for chaining
    !! through the shape functions as the drag primitive is. ok = .FALSE. (and f = 0) for a
    !! degenerate centreline; f and its derivatives vanish with the normal flow. ufree (optional;
    !! the wake oscillator) is the free stream: f takes CD_VIV_Wake_Stream_Factor.
    REAL(wp), INTENT(IN) :: urel(3), rp(3), k
    REAL(wp), INTENT(OUT) :: f(3)
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: jrel(3, 3), jtan(3, 3)
    REAL(wp), INTENT(IN), OPTIONAL :: ufree(3)
    REAL(wp) :: speed, t(3), alpha, vn(3), un, w(3), dfdt(3, 3), proj(3, 3), kg, f0(3), g, dgv(3), dgt(3)
    INTEGER :: i, j

    f = CD_ZERO
    IF (PRESENT(jrel)) THEN
      jrel = CD_ZERO
      jtan = CD_ZERO
    END IF
    speed = SQRT(rp(1)*rp(1) + rp(2)*rp(2) + rp(3)*rp(3))
    ok = speed > TINY_CHORD
    IF (.NOT. ok) RETURN
    t = rp/speed
    alpha = t(1)*urel(1) + t(2)*urel(2) + t(3)*urel(3)
    vn = urel - alpha*t
    un = SQRT(vn(1)*vn(1) + vn(2)*vn(2) + vn(3)*vn(3))
    w = cross3(t, urel)                ! = t x v_n
    kg = k
    IF (PRESENT(ufree)) THEN
      f0 = (k*un)*w
      CALL stream_factor(t, ufree, urel, g, dgv, dgt)
      kg = k*g
    END IF
    f = (kg*un)*w
    IF (.NOT. PRESENT(jrel)) RETURN
    IF (.NOT. (un > CD_ZERO)) RETURN
    ! df/dv_r = k [w (x) v_n/U + U [t]x]
    DO j = 1, 3
      DO i = 1, 3
        jrel(i, j) = kg*w(i)*vn(j)/un
      END DO
    END DO
    jrel(1, 2) = jrel(1, 2) - kg*un*t(3)
    jrel(1, 3) = jrel(1, 3) + kg*un*t(2)
    jrel(2, 1) = jrel(2, 1) + kg*un*t(3)
    jrel(2, 3) = jrel(2, 3) - kg*un*t(1)
    jrel(3, 1) = jrel(3, 1) - kg*un*t(2)
    jrel(3, 2) = jrel(3, 2) + kg*un*t(1)
    IF (PRESENT(ufree)) jrel = jrel + outer3(f0, dgv)
    ! df/dt = k [-(alpha/U) w (x) v_r - U [v_r]x], chained through dt/drp = (I - t t^T)/|rp|
    DO j = 1, 3
      DO i = 1, 3
        dfdt(i, j) = -kg*(alpha/un)*w(i)*urel(j)
      END DO
    END DO
    dfdt(1, 2) = dfdt(1, 2) + kg*un*urel(3)
    dfdt(1, 3) = dfdt(1, 3) - kg*un*urel(2)
    dfdt(2, 1) = dfdt(2, 1) - kg*un*urel(3)
    dfdt(2, 3) = dfdt(2, 3) + kg*un*urel(1)
    dfdt(3, 1) = dfdt(3, 1) + kg*un*urel(2)
    dfdt(3, 2) = dfdt(3, 2) - kg*un*urel(1)
    IF (PRESENT(ufree)) dfdt = dfdt + outer3(f0, dgt)
    DO j = 1, 3
      DO i = 1, 3
        proj(i, j) = -t(i)*t(j)/speed
      END DO
      proj(j, j) = proj(j, j) + CD_ONE/speed
    END DO
    jtan = MATMUL(dfdt, proj)
  END SUBROUTINE CD_VIV_Lift_Per_Length

  PURE SUBROUTINE CD_VIV_Crossflow_Along(tdir, rd, rdd, u, yd, ydd, un, ok, xd, xdd)
    !! CD_VIV_Crossflow_Motion with the line tangent given directly (tdir, any length: the
    !! slope DOFs of a finite-EI node) instead of the chord of two neighbours, with the same
    !! optional in-line velocity and acceleration (both or neither).
    REAL(wp), INTENT(IN) :: tdir(3), rd(3), rdd(3), u(3)
    REAL(wp), INTENT(OUT) :: yd, ydd, un
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: xd, xdd
    REAL(wp) :: speed, t(3), vr(3), vn(3), e(3)

    yd = CD_ZERO
    ydd = CD_ZERO
    un = CD_ZERO
    IF (PRESENT(xd)) THEN
      xd = CD_ZERO
      xdd = CD_ZERO
    END IF
    speed = SQRT(tdir(1)*tdir(1) + tdir(2)*tdir(2) + tdir(3)*tdir(3))
    ok = speed > TINY_CHORD
    IF (.NOT. ok) RETURN
    t = tdir/speed
    vr = u - rd
    vn = vr - (t(1)*vr(1) + t(2)*vr(2) + t(3)*vr(3))*t
    un = SQRT(vn(1)*vn(1) + vn(2)*vn(2) + vn(3)*vn(3))
    IF (.NOT. (un > CD_ZERO)) RETURN
    e = cross3(t, vn)/un
    yd = rd(1)*e(1) + rd(2)*e(2) + rd(3)*e(3)
    ydd = rdd(1)*e(1) + rdd(2)*e(2) + rdd(3)*e(3)
    IF (PRESENT(xd)) THEN
      xd = (rd(1)*vn(1) + rd(2)*vn(2) + rd(3)*vn(3))/un
      xdd = (rdd(1)*vn(1) + rdd(2)*vn(2) + rdd(3)*vn(3))/un
    END IF
  END SUBROUTINE CD_VIV_Crossflow_Along

  ELEMENTAL REAL(wp) FUNCTION CD_VIV_Mean_Square(ms_old, sample, weight) RESULT(ms)
    !! One step of the running mean square, ms_old + weight (sample^2 - ms_old); weight =
    !! 1/n_m is MoorDyn's ((n_m - 1) old^2 + new^2)/n_m, and 1 - exp(-h) over a time h T_w
    !! (CD_VIV_Mean_Square_Weight) the exact average over that time of a sample held there.
    REAL(wp), INTENT(IN) :: ms_old, sample, weight
    ms = ms_old + weight*(sample*sample - ms_old)
  END FUNCTION CD_VIV_Mean_Square

  ELEMENTAL REAL(wp) FUNCTION CD_VIV_Mean_Square_Weight(h) RESULT(w)
    !! The weight 1 - exp(-h) of CD_VIV_Mean_Square over a time h T_w: the running mean square is
    !! the first-order filter d ms/dt = (s^2 - ms)/T_w of the squared sample s^2, and with the
    !! sample at the interval's mid-point it advances by the mid-point rule (second order).
    REAL(wp), INTENT(IN) :: h
    w = CD_ONE - EXP(-h)
  END FUNCTION CD_VIV_Mean_Square_Weight

  ELEMENTAL REAL(wp) FUNCTION CD_VIV_Filter_Linear(xbar, x0, x1, h) RESULT(xn)
    !! The first-order low-pass filter d xbar/dt = (x - xbar)/T_f over a time h T_f, exact for the
    !! input linear from x0 to x1 over it (the converged velocities of a step): exp(-h) xbar +
    !! (1 - exp(-h)) x0 + c (x1 - x0), c = 1 - (1 - exp(-h))/h (h/2 - h^2/6 below h = 1e-4, where the
    !! difference loses its digits). The limits: x1 as h grows, xbar as h vanishes.
    REAL(wp), INTENT(IN) :: xbar, x0, x1, h
    REAL(wp) :: e, c
    e = EXP(-h)
    IF (h < 1.0e-4_wp) THEN
      c = h*(0.5_wp - h/6.0_wp)
    ELSE
      c = CD_ONE - (CD_ONE - e)/h
    END IF
    xn = e*xbar + (CD_ONE - e)*x0 + c*(x1 - x0)
  END FUNCTION CD_VIV_Filter_Linear

  PURE REAL(wp) FUNCTION CD_VIV_Phase_Rate(yd, ydd, ms_yd, ms_ydd, phi, un, diameter, cf, df, phi_rest) RESULT(rate)
    !! Rate of the vortex-shedding phase, d phi/dt = 2 pi (cF + dF sin(phi_y - phi)) U/D, with
    !! the cross-flow velocity phase phi_y from y', y'' normalised by their running RMS values
    !! (unnormalised while either mean square is still zero, as MoorDyn). A node with no
    !! cross-flow motion takes phi_y = phi_rest (default 0, MoorDyn's): pi on a line whose node
    !! tangent runs against MoorDyn's, which turns the cross-flow axis and so phi_y half a turn.
    REAL(wp), INTENT(IN) :: yd, ydd, ms_yd, ms_ydd, phi, un, diameter, cf, df
    REAL(wp), INTENT(IN), OPTIONAL :: phi_rest
    REAL(wp) :: phi_y, rest

    rest = CD_ZERO
    IF (PRESENT(phi_rest)) rest = phi_rest
    phi_y = motion_phase(yd, ydd, ms_yd, ms_ydd, rest)
    rate = CD_VIV_TWO_PI*(cf + df*SIN(phi_y - phi))*un/diameter
  END FUNCTION CD_VIV_Phase_Rate

  PURE REAL(wp) FUNCTION CD_VIV_Inline_Phase_Rate(xd, xdd, ms_xd, ms_xdd, phi_x, rate_y, alpha) RESULT(rate)
    !! Rate of the in-line shedding phase, d phi_x/dt = 2 rate_y [1 + alpha sin(phi_xd - phi_x)]
    !! (Ulveseter et al. 2018, Eq. 6), rate_y the cross-flow shedding rate (CD_VIV_Phase_Rate) and
    !! phi_xd the phase of the in-line velocity from x', x'' as the cross-flow one; a node with no
    !! in-line motion takes phi_xd = 0.
    REAL(wp), INTENT(IN) :: xd, xdd, ms_xd, ms_xdd, phi_x, rate_y, alpha
    rate = 2.0_wp*rate_y*(CD_ONE + alpha*SIN(motion_phase(xd, xdd, ms_xd, ms_xdd, CD_ZERO) - phi_x))
  END FUNCTION CD_VIV_Inline_Phase_Rate

  PURE REAL(wp) FUNCTION motion_phase(sd, sdd, ms_sd, ms_sdd, rest) RESULT(ph)
    !! The phase of a velocity in [0, 2 pi), atan2(-s''/rms(s''), s'/rms(s')), unnormalised while
    !! either mean square is still zero (MoorDyn), and rest for a node with no motion.
    REAL(wp), INTENT(IN) :: sd, sdd, ms_sd, ms_sdd, rest
    IF (.NOT. (ABS(sd) > CD_ZERO .OR. ABS(sdd) > CD_ZERO)) THEN
      ph = rest
    ELSE IF (ms_sd > CD_ZERO .AND. ms_sdd > CD_ZERO) THEN
      ph = ATAN2(-sdd/SQRT(ms_sdd), sd/SQRT(ms_sd))
    ELSE
      ph = ATAN2(-sdd, sd)
    END IF
    IF (ph < CD_ZERO) ph = ph + CD_VIV_TWO_PI
  END FUNCTION motion_phase

  PURE SUBROUTINE CD_VIV_Node_Inline(r_prev, r_next, rd, u, coef, phi_x, force, ok, jac_v, jac_prev, jac_next)
    !! In-line shedding force on one node, F = coef cos(phi_x) U v_n, and optionally its residual
    !! Jacobians (all three present or none) in CD_VIV_Node_Lift's convention: jac_v = -dF/dr',
    !! jac_prev = -dF/dr_prev, jac_next = -dF/dr_next. ok = .FALSE. (and F = 0) when the two
    !! neighbours coincide.
    REAL(wp), INTENT(IN) :: r_prev(3), r_next(3), rd(3), u(3), coef, phi_x
    REAL(wp), INTENT(OUT) :: force(3)
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: jac_v(3, 3), jac_prev(3, 3), jac_next(3, 3)
    REAL(wp) :: q(3), chord, vr(3), vn(3), un, s, dfdv(3, 3), dfdq(3, 3), proj(3, 3)
    INTEGER :: i, j

    force = CD_ZERO
    IF (PRESENT(jac_v)) THEN
      jac_v = CD_ZERO
      jac_prev = CD_ZERO
      jac_next = CD_ZERO
    END IF
    CALL node_frame(r_prev, r_next, rd, u, q, chord, vr, vn, un, ok)
    IF (.NOT. ok) RETURN
    s = coef*COS(phi_x)
    force = (s*un)*vn
    IF (.NOT. PRESENT(jac_v)) RETURN
    IF (.NOT. (un > CD_ZERO)) RETURN
    ! dF/dv_r and dF/dq of F = s U v_n (inline_jacobians); dr' enters v_r with a minus sign
    CALL inline_jacobians(s, q, vr, vn, un, dfdv, dfdq)
    jac_v = dfdv
    DO j = 1, 3
      DO i = 1, 3
        proj(i, j) = -q(i)*q(j)/chord
      END DO
      proj(j, j) = proj(j, j) + CD_ONE/chord
    END DO
    jac_next = -MATMUL(dfdq, proj)
    jac_prev = -jac_next
  END SUBROUTINE CD_VIV_Node_Inline

  PURE SUBROUTINE CD_VIV_Inline_Per_Length(urel, rp, k, f, ok, jrel, jtan)
    !! In-line shedding force per unit length of a cable centreline point, f = k U v_n with
    !! k = 1/2 rho D C_vx cos(phi_x), the unit tangent t = rp/|rp|, the relative flow v_r = urel,
    !! its normal part v_n and speed U; optionally (both or neither) jrel = df/dv_r and
    !! jtan = df/drp, as CD_VIV_Lift_Per_Length. ok = .FALSE. (and f = 0) for a degenerate
    !! centreline; f and its derivatives vanish with the normal flow.
    REAL(wp), INTENT(IN) :: urel(3), rp(3), k
    REAL(wp), INTENT(OUT) :: f(3)
    LOGICAL, INTENT(OUT) :: ok
    REAL(wp), INTENT(OUT), OPTIONAL :: jrel(3, 3), jtan(3, 3)
    REAL(wp) :: speed, t(3), vn(3), un, dfdt(3, 3), proj(3, 3)
    INTEGER :: i, j

    f = CD_ZERO
    IF (PRESENT(jrel)) THEN
      jrel = CD_ZERO
      jtan = CD_ZERO
    END IF
    speed = SQRT(rp(1)*rp(1) + rp(2)*rp(2) + rp(3)*rp(3))
    ok = speed > TINY_CHORD
    IF (.NOT. ok) RETURN
    t = rp/speed
    vn = urel - (t(1)*urel(1) + t(2)*urel(2) + t(3)*urel(3))*t
    un = SQRT(vn(1)*vn(1) + vn(2)*vn(2) + vn(3)*vn(3))
    f = (k*un)*vn
    IF (.NOT. PRESENT(jrel)) RETURN
    IF (.NOT. (un > CD_ZERO)) RETURN
    CALL inline_jacobians(k, t, urel, vn, un, jrel, dfdt)
    DO j = 1, 3
      DO i = 1, 3
        proj(i, j) = -t(i)*t(j)/speed
      END DO
      proj(j, j) = proj(j, j) + CD_ONE/speed
    END DO
    jtan = MATMUL(dfdt, proj)
  END SUBROUTINE CD_VIV_Inline_Per_Length

  PURE SUBROUTINE inline_jacobians(s, t, vr, vn, un, dfdv, dfdt)
    !! Derivatives of F = s U v_n, v_n = (I - t t^T) v_r, U = |v_n| > 0, with respect to the
    !! relative flow and the unit tangent: dF/dv_r = s [v_n (x) v_n/U + U (I - t t^T)] and, with
    !! alpha = t.v_r (dv_n/dt = -(alpha I + t (x) v_r), dU/dt = -alpha v_n/U as v_n.t = 0),
    !! dF/dt = -s [alpha v_n (x) v_n/U + U (alpha I + t (x) v_r)].
    REAL(wp), INTENT(IN) :: s, t(3), vr(3), vn(3), un
    REAL(wp), INTENT(OUT) :: dfdv(3, 3), dfdt(3, 3)
    REAL(wp) :: alpha
    INTEGER :: i, j
    alpha = t(1)*vr(1) + t(2)*vr(2) + t(3)*vr(3)
    DO j = 1, 3
      DO i = 1, 3
        dfdv(i, j) = s*(vn(i)*vn(j)/un - un*t(i)*t(j))
        dfdt(i, j) = -s*(alpha*vn(i)*vn(j)/un + un*t(i)*vr(j))
      END DO
      dfdv(j, j) = dfdv(j, j) + s*un
      dfdt(j, j) = dfdt(j, j) - s*un*alpha
    END DO
  END SUBROUTINE inline_jacobians

  PURE REAL(wp) FUNCTION CD_VIV_Wake_Stream_Factor(ua, un) RESULT(g)
    !! The factor of the wake lift and of the wake's acceleration coupling at a free-stream speed
    !! ua and a relative speed un, both normal to the line. The lift of Facchinetti et al. (2004)
    !! goes with the free stream, U_a^2. The lift here takes the relative flow U, which in still
    !! water would leave a moving line a lift with no wake to give it, driven by a q that has no
    !! restoring term there. So where U_a < c U (c = CD_VIV_WAKE_STREAM_SHARE) the lift goes with
    !! U_a^2/c^2 in place of U^2, and the coupling falls with it: g = min(1, (U_a/(c U))^2),
    !! continuous, 1 in lock-in and 0 in still water.
    REAL(wp), INTENT(IN) :: ua, un
    REAL(wp) :: r
    g = CD_ONE
    r = CD_VIV_WAKE_STREAM_SHARE*un
    IF (ua < r) g = (ua/r)*(ua/r)
  END FUNCTION CD_VIV_Wake_Stream_Factor

  PURE SUBROUTINE stream_factor(t, us, vr, g, dgv, dgt)
    !! CD_VIV_Wake_Stream_Factor of the free stream us and the relative flow vr across the unit
    !! tangent t, with dgv = dg/dv_r at a fixed free stream and dgt = dg/dt (U^2 = |v_r|^2 -
    !! (t.v_r)^2, as in the lift's own dF/dt).
    REAL(wp), INTENT(IN) :: t(3), us(3), vr(3)
    REAL(wp), INTENT(OUT) :: g, dgv(3), dgt(3)
    REAL(wp) :: vn(3), usn(3), alpha, beta, un2, c2
    dgv = CD_ZERO
    dgt = CD_ZERO
    alpha = t(1)*vr(1) + t(2)*vr(2) + t(3)*vr(3)
    beta = t(1)*us(1) + t(2)*us(2) + t(3)*us(3)
    vn = vr - alpha*t
    usn = us - beta*t
    un2 = vn(1)*vn(1) + vn(2)*vn(2) + vn(3)*vn(3)
    g = CD_VIV_Wake_Stream_Factor(SQRT(usn(1)*usn(1) + usn(2)*usn(2) + usn(3)*usn(3)), SQRT(un2))
    IF (.NOT. (g < CD_ONE)) RETURN
    c2 = CD_VIV_WAKE_STREAM_SHARE*CD_VIV_WAKE_STREAM_SHARE
    dgv = -(2.0_wp*g/un2)*vn
    dgt = (2.0_wp*g*alpha/un2)*vr - (2.0_wp*beta/(c2*un2))*us
  END SUBROUTINE stream_factor

  PURE FUNCTION outer3(a, b) RESULT(c)
    REAL(wp), INTENT(IN) :: a(3), b(3)
    REAL(wp) :: c(3, 3)
    INTEGER :: j
    DO j = 1, 3
      c(:, j) = a*b(j)
    END DO
  END FUNCTION outer3

  PURE SUBROUTINE CD_VIV_Wake_Advance(s, om, eps, ad, f0, f1, h)
    !! Advance the wake oscillator of Facchinetti et al. (2004, Eq. 5 with the acceleration
    !! coupling F = A Y''/D; Violette et al., J. Fluids Struct. 26, 2010, Eq. 3) over a time h:
    !!
    !!   q'' + eps om (q^2 - 1) q' + om^2 q = ad y''(t)
    !!
    !! s = (q, q'), om the wake frequency 2 pi St U/D, ad = A/D and the cross-flow acceleration
    !! y'' of the line, taken linear from f0 at the start of the interval to f1 at its end.
    !! Classical Runge-Kutta in equal sub-steps of r dt <= 0.1 (at least one), r = om max(1,
    !! eps q^2) the faster of the oscillation and the van der Pol damping rate eps om (q^2 - 1) at
    !! the start of the interval, so the error is that of a resolved oscillation however long h is
    !! against the wake period and however large eps is. Should the rate at a sub-step exceed
    !! 0.2/dt (q grown on the way) or the result not be finite, the interval is redone from its
    !! start with twice the sub-steps. q = 2 C_L/C_L0: the free oscillator settles on its limit
    !! cycle q = 2 cos(om t), the lift of a fixed cylinder. Without flow (om = 0) no wake forms and
    !! the state is held.
    REAL(wp), INTENT(INOUT) :: s(2)
    REAL(wp), INTENT(IN) :: om, eps, ad, f0, f1, h
    INTEGER :: n, i, attempt
    REAL(wp) :: dt, t, k1(2), k2(2), k3(2), k4(2), s0(2)
    LOGICAL :: ok
    IF (.NOT. (h > CD_ZERO)) RETURN
    IF (ABS(om) <= CD_ZERO) RETURN
    s0 = s
    n = MAX(1, CEILING(MIN(rate(s0)*h/0.1_wp, 1.0e6_wp)))
    DO attempt = 1, 24
      s = s0
      dt = h/REAL(n, wp)
      ok = .TRUE.
      DO i = 0, n - 1
        IF (rate(s)*dt > 0.2_wp .AND. n < 1000000) THEN
          ok = .FALSE.
          EXIT
        END IF
        t = REAL(i, wp)*dt
        k1 = rhs(s, t)
        k2 = rhs(s + 0.5_wp*dt*k1, t + 0.5_wp*dt)
        k3 = rhs(s + 0.5_wp*dt*k2, t + 0.5_wp*dt)
        k4 = rhs(s + dt*k3, t + dt)
        s = s + (dt/6.0_wp)*(k1 + 2.0_wp*k2 + 2.0_wp*k3 + k4)
      END DO
      IF (ok) ok = ABS(s(1)) <= HUGE(s(1)) .AND. ABS(s(2)) <= HUGE(s(2))
      IF (ok .OR. n >= 1000000) EXIT
      n = MIN(2*n, 1000000)
    END DO
  CONTAINS
    PURE REAL(wp) FUNCTION rate(x) RESULT(r)
      !! The faster of the oscillation and the damping rate of state x (finite or not).
      REAL(wp), INTENT(IN) :: x(2)
      r = ABS(om)*MAX(CD_ONE, eps*x(1)*x(1))
      IF (.NOT. (r <= HUGE(r))) r = HUGE(r)
    END FUNCTION rate
    PURE FUNCTION rhs(x, tau) RESULT(d)
      REAL(wp), INTENT(IN) :: x(2), tau
      REAL(wp) :: d(2)
      d(1) = x(2)
      d(2) = ad*(f0 + (f1 - f0)*tau/h) - eps*om*(x(1)*x(1) - CD_ONE)*x(2) - om*om*x(1)
    END FUNCTION rhs
  END SUBROUTINE CD_VIV_Wake_Advance

  PURE SUBROUTINE CD_VIV_Amplitude_Update(st, yd, dt)
    !! One time step dt of the cross-flow amplitude estimate of Thorsen, Saevik and Larsen
    !! (J. Fluids Struct. 61, 2016, Eq. 8 and 9) at a node, with the cross-flow velocity yd at the
    !! end of the step. st = (s, y0, y0s, yd_last):
    !!
    !!   s       the travel since the last zero crossing of y', signed: int y' dt (trapezoidal),
    !!           which is +-int |y'| dt as y' keeps its sign between crossings, and whose sign
    !!           is that of the half cycle
    !!   y0      the amplitude |s|/2 of the last half cycle, set at each zero crossing of y' (the
    !!           node travels 2 y0 between two crossings of a narrow-band response, Eq. 8)
    !!   y0s     the smoothed amplitude, y0s + k_a dt (y0 - y0s) per step (Eq. 9, k_a = 0.1/dt)
    !!   yd_last y' at the start of the step
    !!
    !! A crossing is a change of sign of y' from that of the running half cycle: of yd_last, or
    !! after samples at y' = 0 the sign of s, so a reversal through a sample at zero (+1, 0, -1)
    !! ends the half cycle there and a touch (+1, 0, +1) does not. A crossing inside the step is
    !! placed by linear interpolation of y', and the travel splits there between the half cycle
    !! it ends and the next.
    REAL(wp), INTENT(INOUT) :: st(4)
    REAL(wp), INTENT(IN) :: yd, dt
    REAL(wp) :: y_old, theta, p
    IF (.NOT. (dt > CD_ZERO)) RETURN
    y_old = st(4)
    p = y_old
    IF (ABS(p) <= CD_ZERO) p = st(1)
    IF ((p > CD_ZERO .AND. yd < CD_ZERO) .OR. (p < CD_ZERO .AND. yd > CD_ZERO)) THEN
      ! theta = 0 when the step starts on the sample at zero that ends the half cycle
      theta = y_old/(y_old - yd)
      st(1) = st(1) + 0.5_wp*y_old*theta*dt
      st(2) = 0.5_wp*ABS(st(1))
      st(1) = 0.5_wp*yd*(CD_ONE - theta)*dt
    ELSE
      st(1) = st(1) + 0.5_wp*(y_old + yd)*dt
    END IF
    st(3) = st(3) + CD_VIV_AMP_KDT*(st(2) - st(3))
    st(4) = yd
  END SUBROUTINE CD_VIV_Amplitude_Update

  PURE REAL(wp) FUNCTION CD_VIV_Ambient_Crossflow_Rate(tdir, rd, u) RESULT(yd)
    !! The cross-flow velocity of a node across the AMBIENT flow, the y' of the amplitude estimate
    !! (Thorsen et al. 2016, Fig. 1: y across the incoming flow): rd . (t x u_n)/|u_n|, with t the
    !! unit line tangent along tdir and u_n the ambient velocity u normal to it; 0 without ambient
    !! normal flow or with a degenerate tangent. Unlike the cross-flow axis of the phase (across the
    !! relative flow), this axis does not turn with the node's own velocity, which at a response
    !! velocity comparable to the flow would shorten the projected velocity by U/|v_n|.
    REAL(wp), INTENT(IN) :: tdir(3), rd(3), u(3)
    REAL(wp) :: t(3), un(3), s, e(3)
    yd = CD_ZERO
    s = SQRT(tdir(1)*tdir(1) + tdir(2)*tdir(2) + tdir(3)*tdir(3))
    IF (.NOT. (s > TINY_CHORD)) RETURN
    t = tdir/s
    un = u - (t(1)*u(1) + t(2)*u(2) + t(3)*u(3))*t
    s = SQRT(un(1)*un(1) + un(2)*un(2) + un(3)*un(3))
    IF (.NOT. (s > CD_ZERO)) RETURN
    e = cross3(t, un)/s
    yd = rd(1)*e(1) + rd(2)*e(2) + rd(3)*e(3)
  END FUNCTION CD_VIV_Ambient_Crossflow_Rate

  PURE SUBROUTINE CD_VIV_Check_Amp_Table(amp, amp_n, cl, msg)
    !! Check the per-element amplitude tables of a line (CD_VIV_Amplitude_Update): amp (3,
    !! CD_VIV_AMP_MAXP, n_elem) holds amp_n(e) rows (A/D, C_v, drag factor) of element e, cl the
    !! element lift coefficients. msg is blank when the tables are valid: amp_n in [0,
    !! CD_VIV_AMP_MAXP], > 0 only where cl > 0, the used rows finite with A/D >= 0 strictly
    !! increasing, C_v >= 0 and the drag factor > 0, each at most 1e15.
    REAL(wp), INTENT(IN) :: amp(:, :, :), cl(:)
    INTEGER, INTENT(IN) :: amp_n(:)
    CHARACTER(*), INTENT(OUT) :: msg
    INTEGER :: e, n, i
    REAL(wp) :: prev
    REAL(wp), PARAMETER :: big = 1.0e15_wp
    msg = ''
    IF (SIZE(amp, 1) /= 3 .OR. SIZE(amp, 2) /= CD_VIV_AMP_MAXP .OR. SIZE(amp, 3) /= SIZE(cl) .OR. &
        SIZE(amp_n) /= SIZE(cl)) THEN
      msg = 'VIV amplitude tables must have shapes (3, 32, n_elem) and (n_elem)'
      RETURN
    END IF
    DO e = 1, SIZE(cl)
      n = amp_n(e)
      IF (n < 0 .OR. n > CD_VIV_AMP_MAXP) THEN
        msg = 'a VIV amplitude table holds 0 to 32 rows'
        RETURN
      END IF
      IF (n == 0) CYCLE
      IF (.NOT. (cl(e) > CD_ZERO)) THEN
        msg = 'a VIV amplitude table needs the cross-flow lift (cl > 0) on its element'
        RETURN
      END IF
      ! the previous row's A/D; below every valid first row, which the range check holds at >= 0
      prev = -CD_ONE
      DO i = 1, n
        IF (.NOT. (amp(1, i, e) >= CD_ZERO .AND. amp(1, i, e) <= big .AND. amp(2, i, e) >= CD_ZERO .AND. &
                   amp(2, i, e) <= big .AND. amp(3, i, e) > CD_ZERO .AND. amp(3, i, e) <= big)) THEN
          msg = 'VIV amplitude table rows need finite A/D >= 0, C_v >= 0 and drag factor > 0, each at most 1e15'
          RETURN
        END IF
        IF (.NOT. (amp(1, i, e) > prev)) THEN
          msg = 'the A/D of a VIV amplitude table must increase strictly'
          RETURN
        END IF
        prev = amp(1, i, e)
      END DO
    END DO
  END SUBROUTINE CD_VIV_Check_Amp_Table

  PURE REAL(wp) FUNCTION CD_VIV_Table(x, xs, ys) RESULT(y)
    !! Piecewise-linear interpolation of the table (xs, ys) at x, xs strictly increasing, held
    !! at the end values outside [xs(1), xs(n)]; a one-row table is constant.
    REAL(wp), INTENT(IN) :: x, xs(:), ys(:)
    INTEGER :: n, i
    n = SIZE(xs)
    IF (n < 1) THEN
      y = CD_ZERO
      RETURN
    END IF
    IF (n == 1 .OR. x <= xs(1)) THEN
      y = ys(1)
      RETURN
    END IF
    IF (x >= xs(n)) THEN
      y = ys(n)
      RETURN
    END IF
    ! The search stops at the last segment (i = n) also for an x that compares false with
    ! every row (NaN), which then propagates instead of indexing past the table.
    DO i = 2, n - 1
      IF (x <= xs(i)) EXIT
    END DO
    y = ys(i - 1) + (ys(i) - ys(i - 1))*(x - xs(i - 1))/(xs(i) - xs(i - 1))
  END FUNCTION CD_VIV_Table

  PURE SUBROUTINE CD_VIV_Sto_Node(sigma, c, cf, nf, seed, node, a, fhat, p0)
    !! The stochastic band centre of a node (Ulveseter et al. 2017, Eq. 6, Fig. 4): nf components of
    !! a flat spectrum of variance sigma^2 over (0, c cf], at the mid-points f_i = (i - 1/2) c cf/nf
    !! of its nf intervals, each of amplitude a = sigma sqrt(2/nf), with start phases p0 uniform in
    !! [0, 2 pi) drawn from a minimal-standard (Park-Miller) stream that the integer seed (0 to
    !! 2^31 - 2) and the node number select, so a run repeats its realisation and two nodes
    !! differ. fhat and p0 are filled in 1:nf.
    REAL(wp), INTENT(IN) :: sigma, c, cf
    INTEGER, INTENT(IN) :: nf, seed, node
    REAL(wp), INTENT(OUT) :: a, fhat(:), p0(:)
    INTEGER(INT64), PARAMETER :: M = 2147483647_INT64, MUL = 48271_INT64
    INTEGER(INT64) :: state
    INTEGER :: i
    a = sigma*SQRT(2.0_wp/REAL(nf, wp))
    state = MOD(INT(seed, INT64)*69621_INT64 + INT(node, INT64)*16807_INT64 + 1_INT64, M - 1_INT64) + 1_INT64
    DO i = 1, 3
      state = MOD(MUL*state, M)
    END DO
    DO i = 1, nf
      fhat(i) = (REAL(i, wp) - 0.5_wp)*c*cf/REAL(nf, wp)
      state = MOD(MUL*state, M)
      p0(i) = CD_VIV_TWO_PI*REAL(state - 1_INT64, wp)/REAL(M - 1_INT64, wp)
    END DO
  END SUBROUTINE CD_VIV_Sto_Node

  PURE REAL(wp) FUNCTION CD_VIV_Sto_Centre(cf, a, fhat, p0, theta) RESULT(centre)
    !! The band centre cF + sum_i a sin(p0_i + 2 pi fhat_i theta) at the node's travelled
    !! non-dimensional distance theta = integral U/D dt (CD_VIV_Sto_Node).
    REAL(wp), INTENT(IN) :: cf, a, fhat(:), p0(:), theta
    centre = cf + a*SUM(SIN(p0 + CD_VIV_TWO_PI*theta*fhat))
  END FUNCTION CD_VIV_Sto_Centre

  PURE SUBROUTINE CD_VIV_Cycle_Init(st, v)
    !! The cycle-mean frame state (CD_VIV_Cycle_Update) of a node that has moved at the constant
    !! velocity v for all past time: its frame velocity is then v.
    REAL(wp), INTENT(OUT) :: st(CD_VIV_NMS_CYC)
    REAL(wp), INTENT(IN) :: v(3)
    INTEGER :: j
    st(1) = CD_ZERO
    st(2) = CD_ONE
    ! slot j holds the sample j - 1 intervals h before the latest, (I - I(t))/h = -(j - 1) v
    DO j = 1, CD_VIV_CYC_NB + 2
      st(3 + 3*(j - 1):5 + 3*(j - 1)) = -REAL(j - 1, wp)*v
    END DO
  END SUBROUTINE CD_VIV_Cycle_Init

  PURE SUBROUTINE CD_VIV_Cycle_Update(st, v0, v1, dt, tw, vs)
    !! One step dt of the cycle-mean flow frame of a node: with the node velocity linear from v0
    !! to v1 over the step, the frame velocity at the step end is
    !!
    !!   v_s(t) = (I(t) - I(t - T))/T + (v(t) - v(t - T))/2,   I(t) = int^t v dt'
    !!
    !! over the window T = tw: the mean velocity over the last window plus half its change over it.
    !! A component of period T and its harmonics drop out of both terms exactly (to the sampling
    !! below), and a velocity linear in time passes unchanged, with no lag; a quadratic one with
    !! the error T^2/6 of its second derivative. I is sampled every h = T/NB (NB = CD_VIV_CYC_NB) in
    !! a ring of NB + 2 samples, exactly for the velocity linear over the step, and I(t - T) and
    !! v(t - T) = I'(t - T) come from the quadratic through the three samples around t - T. The ring
    !! holds I relative to its value at the step end, (I - I(t))/h, so it stays of the order of the
    !! velocity however long the run. st: (1) the time since the latest sample over h, (2) the
    !! ring slot of the latest sample, (3:) the ring (CD_VIV_Cycle_Init).
    REAL(wp), INTENT(INOUT) :: st(CD_VIV_NMS_CYC)
    REAL(wp), INTENT(IN) :: v0(3), v1(3), dt, tw
    REAL(wp), INTENT(OUT) :: vs(3)
    INTEGER, PARAMETER :: nr = CD_VIV_CYC_NB + 2
    REAL(wp) :: h, tau, di(3), s, is(3), x, c0, c1, c2, d0, d1, d2, ia(3), ib(3), ic(3)
    INTEGER :: latest, j, ja, jb, jc
    h = tw/REAL(CD_VIV_CYC_NB, wp)
    tau = st(1)*h
    latest = NINT(st(2))
    ! the integral over the step, per h: the ring shifts so that it stays relative to I(t_end)
    di = 0.5_wp*dt*(v0 + v1)/h
    DO j = 1, nr
      st(3 + 3*(j - 1):5 + 3*(j - 1)) = st(3 + 3*(j - 1):5 + 3*(j - 1)) - di
    END DO
    ! the samples inside the step, at s = h - tau, 2h - tau, ... from its start
    s = h - tau
    DO WHILE (s <= dt)
      ! I(t0 + s) - I(t_end) = -int_s^dt v, v linear: per h
      is = -((dt - s)*v0 + 0.5_wp*(dt*dt - s*s)*(v1 - v0)/dt)/h
      latest = MODULO(latest - 2, nr) + 1
      st(3 + 3*(latest - 1):5 + 3*(latest - 1)) = is
      s = s + h
    END DO
    ! the time since the latest sample, in [0, h]: at a sample landing on the step end the
    ! difference can round to a few ulps below 0 (Tf 1 s, dt 0.01 s), which must stay a valid state
    tau = MIN(MAX(dt - (s - h), CD_ZERO), h)
    st(1) = tau/h
    st(2) = REAL(latest, wp)
    ! t - T lies x = NB - tau/h sample intervals before the latest sample, x in (NB - 1, NB]: the
    ! quadratic through the samples NB - 1, NB and NB + 1 intervals back (age a, increasing back in
    ! time), Lagrange weights at x and of the derivative in x
    x = REAL(CD_VIV_CYC_NB, wp) - st(1)
    ja = slot(CD_VIV_CYC_NB - 1)
    jb = slot(CD_VIV_CYC_NB)
    jc = slot(CD_VIV_CYC_NB + 1)
    x = x - REAL(CD_VIV_CYC_NB, wp)   ! in [-1, 0): the ages NB - 1, NB, NB + 1 sit at -1, 0, 1
    c0 = 0.5_wp*x*(x - CD_ONE)
    c1 = (CD_ONE - x)*(CD_ONE + x)
    c2 = 0.5_wp*x*(x + CD_ONE)
    d0 = x - 0.5_wp
    d1 = -2.0_wp*x
    d2 = x + 0.5_wp
    ia = st(3 + 3*(ja - 1):5 + 3*(ja - 1))
    ib = st(3 + 3*(jb - 1):5 + 3*(jb - 1))
    ic = st(3 + 3*(jc - 1):5 + 3*(jc - 1))
    ! (I(t) - I(t - T))/T with I(t) = 0 in the ring's units (per h, T = NB h); age grows back in
    ! time, so dI/dt = -(1/h) dI/dage
    vs = -(c0*ia + c1*ib + c2*ic)/REAL(CD_VIV_CYC_NB, wp) + 0.5_wp*(v1 + (d0*ia + d1*ib + d2*ic))
  CONTAINS
    PURE INTEGER FUNCTION slot(age) RESULT(j)
      INTEGER, INTENT(IN) :: age
      j = MODULO(latest - 1 + age, nr) + 1
    END FUNCTION slot
  END SUBROUTINE CD_VIV_Cycle_Update

  PURE LOGICAL FUNCTION CD_VIV_Cycle_Valid(st) RESULT(ok)
    !! A cycle-mean frame state (CD_VIV_Cycle_Update) that a restart may install: finite, the time
    !! since the latest sample in [0, 1] sample intervals and the ring slot an integer of the ring.
    REAL(wp), INTENT(IN) :: st(:)
    ok = SIZE(st) == CD_VIV_NMS_CYC
    IF (.NOT. ok) RETURN
    ok = ALL(ABS(st) <= HUGE(CD_ONE)) .AND. st(1) >= CD_ZERO .AND. st(1) <= CD_ONE .AND. &
         st(2) >= CD_ONE .AND. st(2) <= REAL(CD_VIV_CYC_NB + 2, wp) .AND. .NOT. (ABS(st(2) - ANINT(st(2))) > CD_ZERO)
  END FUNCTION CD_VIV_Cycle_Valid

  ELEMENTAL REAL(wp) FUNCTION CD_VIV_Wrap_Phase(phi) RESULT(wrapped)
    !! The phase mapped to [0, 2 pi); the model only uses cos(phi) and sin(. - phi).
    REAL(wp), INTENT(IN) :: phi
    wrapped = MODULO(phi, CD_VIV_TWO_PI)
    ! a tiny negative phase can round to exactly 2 pi
    IF (wrapped >= CD_VIV_TWO_PI .OR. wrapped < CD_ZERO) wrapped = CD_ZERO
  END FUNCTION CD_VIV_Wrap_Phase

END MODULE CableDyn_VIV
