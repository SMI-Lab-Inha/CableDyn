! File: tests/test_wave_nodewise.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_wave_nodewise
  !! The node-wise wave kinematics (CableDyn_WaveNodewise) against closed forms:
  !!   * one component in finite depth and one in deep water: elevation, velocity, acceleration
  !!     and dynamic pressure equal linear (Airy) theory in SeaState's convention to 1e-12, at both
  !!     ends of a wave step, with the zero-frequency term and the Nyquist weight 1/N;
  !!   * the time derivatives equal central differences, also under Wheeler stretching, where they
  !!     include the motion of the mapped depth;
  !!   * extrapolation stretching (WaveStMod 2) adds z times the vertical derivative at the surface,
  !!     vertical stretching (1) takes the surface value, Wheeler stretching (3) the value at
  !!     h (h + z)/(h + eta) - h;
  !!   * cubic Hermite interpolation over a wave step is exact at the ends and within (omega dt)^4
  !!     of the field between them;
  !!   * the wave step of a simulation time, with a wave time shift: the sea is the unshifted one
  !!     read at time + shift, also at a negative wave time;
  !!   * truncation: the kept prefix grows toward the surface, the dropped velocity and acceleration
  !!     variances, relative to the totals at the node's depth, stay within the tolerance there and
  !!     at every depth below, and tol = 0 keeps every component.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_WaveNodewise
  IMPLICIT NONE

  REAL(wp), PARAMETER :: PI = 3.14159265358979323846_wp, G = 9.80665_wp, RHO = 1025.0_wp
  INTEGER, PARAMETER :: N = 1000, N2 = N/2
  REAL(wp), PARAMETER :: DT = 0.5_wp
  REAL(wp) :: cre(0:N2), cim(0:N2), dir(0:N2), kv(0:N2)
  TYPE(CD_NWK_Field) :: f
  INTEGER :: nfail, es, i
  CHARACTER(256) :: em

  nfail = 0

  CALL single_component(50.0_wp, 64, 30.0_wp, 'finite depth')
  CALL single_component(3000.0_wp, 120, -150.0_wp, 'deep water')
  CALL derivatives()
  CALL stretching()
  CALL hermite()
  CALL time_shift()
  CALL truncation()
  CALL wheeler_truncation()
  CALL limits()
  CALL velocity_ratio()

  IF (nfail > 0) THEN
    WRITE (*, '(A,I0,A)') 'FAIL: ', nfail, ' assertion(s) failed'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'PASS: node-wise wave kinematics against Airy theory, derivatives, stretching, Hermite, truncation'

CONTAINS

  SUBROUTINE require(ok, what)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: what
    IF (.NOT. ok) THEN
      nfail = nfail + 1
      WRITE (*, '(A)') 'FAIL: '//what
    END IF
  END SUBROUTINE require

  REAL(wp) FUNCTION wavenumber(om, h) RESULT(k)
    REAL(wp), INTENT(IN) :: om, h
    INTEGER :: it
    k = om*om/G
    DO it = 1, 100
      k = k - (G*k*TANH(k*h) - om*om)/(G*TANH(k*h) + G*k*h/COSH(k*h)**2)
    END DO
  END FUNCTION wavenumber

  SUBROUTINE clear()
    cre = 0.0_wp
    cim = 0.0_wp
    dir = 0.0_wp
    kv = 0.0_wp
  END SUBROUTINE clear

  SUBROUTINE put(i, a, phi, beta, h)
    !! component i with amplitude a, phase phi and direction beta (deg)
    INTEGER, INTENT(IN) :: i
    REAL(wp), INTENT(IN) :: a, phi, beta, h
    cre(i) = a*COS(phi)*REAL(N, wp)/2.0_wp
    cim(i) = a*SIN(phi)*REAL(N, wp)/2.0_wp
    dir(i) = beta
    kv(i) = wavenumber(2.0_wp*PI*REAL(i, wp)/(REAL(N, wp)*DT), h)
  END SUBROUTINE put

  SUBROUTINE single_component(h, ic, beta, tag)
    REAL(wp), INTENT(IN) :: h, beta
    INTEGER, INTENT(IN) :: ic
    CHARACTER(*), INTENT(IN) :: tag
    REAL(wp), PARAMETER :: A = 1.3_wp, PHI = 0.7_wp, X = 13.0_wp, Y = -7.0_wp, Z = -11.0_wp, ETA0 = 0.1_wp
    REAL(wp) :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2), ref(CD_NWK_NQ), om, k, b, th, t, c1, c2, c3, scale
    INTEGER :: e, nstep, q
    CALL clear()
    CALL put(ic, A, PHI, beta, h)
    cre(0) = ETA0*REAL(N, wp)
    cre(N2) = 0.02_wp*REAL(N, wp)                    ! Nyquist: weight 1/N
    dir(N2) = 0.0_wp
    kv(N2) = wavenumber(PI/DT, h)
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, h, RHO, G, 0, 0.0_wp, es, em)
    CALL require(es == CD_NWK_OK, tag//': init '//TRIM(em))
    CALL require(f%m == 2, tag//': two components kept')
    nstep = 37
    CALL CD_NWK_Set_Step(f, nstep)
    CALL CD_NWK_Eval(f, X, Y, Z, f%m, val, der)
    om = 2.0_wp*PI*REAL(ic, wp)/(REAL(N, wp)*DT)
    k = kv(ic)
    b = beta*PI/180.0_wp
    c1 = COSH(k*(Z + h))/SINH(k*h)
    c2 = SINH(k*(Z + h))/SINH(k*h)
    c3 = COSH(k*(Z + h))/COSH(k*h)
    IF (k*h > 200.0_wp) THEN
      c1 = EXP(k*Z)
      c2 = EXP(k*Z)
      c3 = EXP(k*Z)
    END IF
    DO e = 1, 2
      t = REAL(nstep + e - 1, wp)*DT
      th = om*t - k*(X*COS(b) + Y*SIN(b)) + PHI
      ref(1) = A*om*COS(b)*c1*COS(th)
      ref(2) = A*om*SIN(b)*c1*COS(th)
      ref(3) = -A*om*c2*SIN(th)
      ref(4) = -A*om*om*COS(b)*c1*SIN(th)
      ref(5) = -A*om*om*SIN(b)*c1*SIN(th)
      ref(6) = -A*om*om*c2*COS(th)
      ! the Nyquist component: 0.02 cos(pi t/DT - k_N x) (x along 0 deg) in the elevation, pressure,
      ! and velocity; at the wave steps t = n DT its time factor is +-1
      ref(7) = ETA0 + A*COS(th) + 0.02_wp*COS(PI*REAL(nstep + e - 1, wp) - kv(N2)*X)
      ref(8) = RHO*G*(ETA0 + A*c3*COS(th))
      scale = A*MAX(1.0_wp, om*om)
      DO q = 1, 6
        CALL require(ABS(val(q, e) - (ref(q) + nyq_vel(q, e, h, nstep))) <= 1.0e-12_wp*scale, &
                     tag//': quantity '//CHAR(48 + q)//' at end '//CHAR(48 + e))
      END DO
      CALL require(ABS(val(7, e) - ref(7)) <= 1.0e-12_wp*scale, tag//': elevation')
      CALL require(ABS(val(8, e) - ref(8) - nyq_p(e, h, nstep)) <= 1.0e-12_wp*RHO*G*scale, tag//': pressure')
    END DO
  END SUBROUTINE single_component

  REAL(wp) FUNCTION nyq_vel(q, e, h, nstep) RESULT(v)
    !! the Nyquist component's contribution (amplitude 0.02, along x, zero phase)
    INTEGER, INTENT(IN) :: q, e, nstep
    REAL(wp), INTENT(IN) :: h
    REAL(wp) :: om, k, th, c1, c2
    om = PI/DT
    k = kv(N2)
    th = PI*REAL(nstep + e - 1, wp) - k*13.0_wp
    c1 = (EXP(k*(-11.0_wp)) + EXP(-k*(-11.0_wp + 2.0_wp*h)))/(1.0_wp - EXP(-2.0_wp*k*h))
    c2 = (EXP(k*(-11.0_wp)) - EXP(-k*(-11.0_wp + 2.0_wp*h)))/(1.0_wp - EXP(-2.0_wp*k*h))
    SELECT CASE (q)
    CASE (1)
      v = 0.02_wp*om*c1*COS(th)
    CASE (3)
      v = -0.02_wp*om*c2*SIN(th)
    CASE (4)
      v = -0.02_wp*om*om*c1*SIN(th)
    CASE (6)
      v = -0.02_wp*om*om*c2*COS(th)
    CASE DEFAULT
      v = 0.0_wp
    END SELECT
  END FUNCTION nyq_vel

  REAL(wp) FUNCTION nyq_p(e, h, nstep) RESULT(v)
    INTEGER, INTENT(IN) :: e, nstep
    REAL(wp), INTENT(IN) :: h
    REAL(wp) :: k, th
    k = kv(N2)
    th = PI*REAL(nstep + e - 1, wp) - k*13.0_wp
    v = RHO*G*0.02_wp*COS(th)*(EXP(k*(-11.0_wp)) + EXP(-k*(-11.0_wp + 2.0_wp*h)))/(1.0_wp + EXP(-2.0_wp*k*h))
  END FUNCTION nyq_p

  SUBROUTINE three_components(h, stmod, tol)
    REAL(wp), INTENT(IN) :: h, tol
    INTEGER, INTENT(IN) :: stmod
    CALL clear()
    CALL put(40, 0.8_wp, 0.3_wp, 10.0_wp, h)
    CALL put(70, 0.5_wp, 1.9_wp, 50.0_wp, h)
    CALL put(110, 0.2_wp, -2.2_wp, -35.0_wp, h)
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, h, RHO, G, stmod, tol, es, em)
    CALL require(es == CD_NWK_OK, 'three components: init '//TRIM(em))
  END SUBROUTINE three_components

  SUBROUTINE derivatives()
    REAL(wp), PARAMETER :: T0 = 123.4_wp, D = 1.0e-4_wp
    REAL(wp) :: v0(CD_NWK_NQ, 2), d0(CD_NWK_NQ, 2), vp(CD_NWK_NQ, 2), dp(CD_NWK_NQ, 2), fd, sc
    REAL(wp) :: zs(3)
    INTEGER :: st, q, iz
    zs = [-8.0_wp, -0.3_wp, 0.4_wp]
    DO st = 0, 3
      CALL three_components(60.0_wp, st, 0.0_wp)
      DO iz = 1, 3
        CALL CD_NWK_Set_Times(f, T0, T0)
        CALL CD_NWK_Eval(f, 5.0_wp, 9.0_wp, zs(iz), f%m, v0, d0)
        CALL CD_NWK_Set_Times(f, T0 - D, T0 + D)
        CALL CD_NWK_Eval(f, 5.0_wp, 9.0_wp, zs(iz), f%m, vp, dp)
        DO q = 1, CD_NWK_NQ
          fd = (vp(q, 2) - vp(q, 1))/(2.0_wp*D)
          sc = MAX(1.0_wp, MAXVAL(ABS(d0(1:7, 1))))
          IF (q == 8) sc = MAX(1.0_wp, ABS(d0(8, 1)), RHO*G)
          CALL require(ABS(d0(q, 1) - fd) <= 1.0e-6_wp*sc, 'time derivative of quantity '//CHAR(48 + q)// &
                       ', WaveStMod '//CHAR(48 + st)//', depth '//CHAR(48 + iz))
          CALL require(v0(q, 1) == v0(q, 2), 'both ends at the same time agree')
        END DO
      END DO
    END DO
  END SUBROUTINE derivatives

  SUBROUTINE stretching()
    REAL(wp), PARAMETER :: T0 = 77.0_wp, ZP = 0.6_wp, D = 1.0e-5_wp
    REAL(wp) :: v1(CD_NWK_NQ, 2), d1(CD_NWK_NQ, 2), v0(CD_NWK_NQ, 2), dz(CD_NWK_NQ, 2), v2(CD_NWK_NQ, 2)
    REAL(wp) :: v3(CD_NWK_NQ, 2), d3(CD_NWK_NQ, 2), vw(CD_NWK_NQ, 2), zeta, zmap, h
    INTEGER :: q
    h = 60.0_wp
    ! vertical stretching: above the still-water level the surface value
    CALL three_components(h, 1, 0.0_wp)
    CALL CD_NWK_Set_Times(f, T0, T0)
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, ZP, f%m, v1, d1)
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, 0.0_wp, f%m, v0, d1)
    CALL require(ALL(v1 == v0), 'WaveStMod 1 takes the surface value above the still-water level')
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, -D, f%m, dz, d1)
    ! extrapolation: surface value plus z times the vertical derivative there
    CALL three_components(h, 2, 0.0_wp)
    CALL CD_NWK_Set_Times(f, T0, T0)
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, ZP, f%m, v2, d1)
    DO q = 1, 6
      CALL require(ABS(v2(q, 1) - (v0(q, 1) + ZP*(v0(q, 1) - dz(q, 1))/D)) <= 1.0e-5_wp*MAX(1.0_wp, ABS(v0(q, 1))), &
                   'WaveStMod 2 extrapolates quantity '//CHAR(48 + q))
    END DO
    CALL require(ABS(v2(8, 1) - (v0(8, 1) + ZP*(v0(8, 1) - dz(8, 1))/D)) <= 1.0e-5_wp*RHO*G, &
                 'WaveStMod 2 extrapolates the pressure')
    CALL require(v2(7, 1) == v0(7, 1), 'the elevation is not stretched')
    ! Wheeler: the value at the mapped depth
    CALL three_components(h, 3, 0.0_wp)
    CALL CD_NWK_Set_Times(f, T0, T0)
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, -5.0_wp, f%m, v3, d3)
    zeta = v3(7, 1)
    zmap = h*(h - 5.0_wp)/(h + zeta) - h
    CALL three_components(h, 1, 0.0_wp)
    CALL CD_NWK_Set_Times(f, T0, T0)
    CALL CD_NWK_Eval(f, 1.0_wp, 2.0_wp, zmap, f%m, vw, d3)
    CALL require(MAXVAL(ABS(v3(1:6, 1) - vw(1:6, 1))) <= 1.0e-12_wp*MAX(1.0_wp, MAXVAL(ABS(vw(1:6, 1)))), &
                 'WaveStMod 3 evaluates at the Wheeler depth')
  END SUBROUTINE stretching

  SUBROUTINE hermite()
    REAL(wp) :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2), ve(CD_NWK_NQ, 2), q(CD_NWK_NQ), s, t0, err, bound
    INTEGER :: k
    CALL three_components(60.0_wp, 0, 0.0_wp)
    CALL CD_NWK_Set_Step(f, 211)
    CALL CD_NWK_Eval(f, 3.0_wp, -4.0_wp, -6.0_wp, f%m, val, der)
    CALL CD_NWK_Hermite(val, der, DT, 0.0_wp, q)
    CALL require(ALL(q == val(:, 1)), 'Hermite is exact at the start of the step')
    CALL CD_NWK_Hermite(val, der, DT, 1.0_wp, q)
    CALL require(MAXVAL(ABS(q - val(:, 2))) <= 1.0e-12_wp*RHO*G, 'Hermite is exact at the end of the step')
    t0 = 211.0_wp*DT
    DO k = 1, 9
      s = REAL(k, wp)/10.0_wp
      CALL CD_NWK_Hermite(val, der, DT, s, q)
      CALL CD_NWK_Set_Times(f, t0 + s*DT, t0 + s*DT)
      CALL CD_NWK_Eval(f, 3.0_wp, -4.0_wp, -6.0_wp, f%m, ve, der)
      CALL CD_NWK_Set_Step(f, 210)                   ! force a re-hold of step 211
      CALL CD_NWK_Set_Step(f, 211)
      CALL CD_NWK_Eval(f, 3.0_wp, -4.0_wp, -6.0_wp, f%m, val, der)
      ! the error of cubic Hermite on a sinusoid: (omega dt)^4/384 of its amplitude, summed
      err = ABS(q(1) - ve(1, 1))
      bound = 0.0_wp
      DO i = 1, f%m
        bound = bound + (f%om(i)*DT)**4/384.0_wp*f%om(i)*SQRT(f%ar(i)**2 + f%ai(i)**2)* &
                COSH(f%kk(i)*(60.0_wp - 6.0_wp))/SINH(f%kk(i)*60.0_wp)
      END DO
      CALL require(err <= 1.01_wp*bound, 'Hermite within (omega dt)^4/384 inside the step')
    END DO
  END SUBROUTINE hermite

  SUBROUTINE time_shift()
    REAL(wp), PARAMETER :: SHIFTS(5) = [0.0_wp, 2.0_wp*DT, -3.0_wp*DT, 0.37_wp, -40.21_wp]
    REAL(wp), PARAMETER :: TIMES(4) = [0.0_wp, 0.2_wp, 7.0_wp*DT, 31.43_wp]
    REAL(wp) :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2), ve(CD_NWK_NQ, 2), q(CD_NWK_NQ), s, t_mid
    INTEGER :: i, k, m
    CALL three_components(60.0_wp, 0, 0.0_wp)
    DO i = 1, SIZE(SHIFTS)
      DO k = 1, SIZE(TIMES)
        CALL CD_NWK_Locate_Step(TIMES(k), SHIFTS(i), DT, m, s, t_mid)
        CALL require(ABS((REAL(m, wp) + s)*DT - (TIMES(k) + SHIFTS(i))) <= 1.0e-9_wp*DT, &
                     'the wave step and fraction are those of time + shift')
        ! at the simulation time t_mid the wave time is the middle of the step
        CALL require(ABS(t_mid + SHIFTS(i) - (REAL(m, wp) + 0.5_wp)*DT) <= 1.0e-12_wp*MAX(1.0_wp, ABS(SHIFTS(i))), &
                     'the middle of the step in simulation time')
        CALL require(ABS(t_mid - TIMES(k)) <= (0.5_wp + 1.0e-9_wp)*DT, 'the node is advanced by half a step at most')
        CALL CD_NWK_Set_Step(f, m)
        CALL CD_NWK_Eval(f, 3.0_wp, -4.0_wp, -6.0_wp, f%m, val, der)
        CALL CD_NWK_Hermite(val, der, DT, s, q)
        CALL CD_NWK_Set_Times(f, TIMES(k) + SHIFTS(i), TIMES(k) + SHIFTS(i))
        CALL CD_NWK_Eval(f, 3.0_wp, -4.0_wp, -6.0_wp, f%m, ve, der)
        ! (omega dt)^4/384 of the shortest component is below 1e-3 of the amplitudes
        CALL require(MAXVAL(ABS(q(1:7) - ve(1:7, 1))) <= 2.0e-3_wp, 'the sea is the one of time + shift')
      END DO
    END DO
  END SUBROUTINE time_shift

  SUBROUTINE truncation()
    REAL(wp) :: dv, da, z, vf(CD_NWK_NQ, 2), vt(CD_NWK_NQ, 2), dd(CD_NWK_NQ, 2)
    INTEGER :: k, p, pprev, j
    REAL(wp) :: a, h
    h = 200.0_wp
    CALL clear()
    DO j = 20, 250
      a = 0.05_wp*EXP(-((REAL(j, wp) - 80.0_wp)/40.0_wp)**2)
      CALL put(j, a, 0.37_wp*REAL(j, wp), 0.0_wp, h)
    END DO
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, h, RHO, G, 0, 1.0e-4_wp, es, em)
    CALL require(es == CD_NWK_OK, 'truncation: init')
    pprev = -1
    DO k = 0, 40
      z = -h + h*REAL(k, wp)/40.0_wp
      p = CD_NWK_Prefix(f, z)
      CALL require(p >= pprev, 'the kept prefix grows toward the surface')
      pprev = p
      CALL CD_NWK_Dropped(f, z, p, dv, da)
      CALL require(dv <= 1.0e-4_wp .AND. da <= 1.0e-4_wp, 'the dropped variances stay within the tolerance')
      ! a node whose shallowest reach is z keeps that prefix at every depth below it, and the
      ! dropped variances, relative to the totals at each of those depths, stay within the tolerance
      DO j = 1, 8
        CALL CD_NWK_Dropped(f, z - REAL(j, wp)**2, p, dv, da)
        CALL require(dv <= 1.0e-4_wp .AND. da <= 1.0e-4_wp, 'the bound holds below the shallowest reach')
      END DO
    END DO
    CALL CD_NWK_Dropped(f, -h, 0, dv, da)
    CALL require(ABS(dv - 1.0_wp) < 1.0e-12_wp .AND. ABS(da - 1.0_wp) < 1.0e-12_wp, &
                 'the dropped share is relative to the totals at that depth')
    CALL require(CD_NWK_Prefix(f, -h) < f%m, 'a deep node drops components')
    CALL require(CD_NWK_Prefix(f, -150.0_wp) < CD_NWK_Prefix(f, 0.0_wp), 'deeper nodes keep fewer')
    CALL CD_NWK_Set_Step(f, 5)
    CALL CD_NWK_Eval(f, 0.0_wp, 0.0_wp, -120.0_wp, f%m, vf, dd)
    CALL CD_NWK_Eval(f, 0.0_wp, 0.0_wp, -120.0_wp, CD_NWK_Prefix(f, -120.0_wp), vt, dd)
    CALL require(ABS(vt(1, 1) - vf(1, 1)) <= 0.05_wp*SQRT(f%var_v), 'a truncated sum stays close to the full one')
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, h, RHO, G, 0, 0.0_wp, es, em)
    CALL require(CD_NWK_Prefix(f, -h) == f%m, 'tol = 0 keeps every component')
    CALL CD_NWK_End(f)
  END SUBROUTINE truncation

  SUBROUTINE wheeler_truncation()
    !! Under Wheeler stretching a short wave that does not reach the node still moves the surface,
    !! and so the depth its long waves are evaluated at: 200 m of water, unit amplitudes at 0.30
    !! and 3.0 rad/s with coincident crests, a node at -30 m. The node drops the short wave from its
    !! kinematics, but not from its elevation: at the crest the truncated velocity equals the full
    !! sum within the tolerance (it was 0.75 % off with the elevation of the kept wave alone).
    REAL(wp), PARAMETER :: H = 200.0_wp, ZN = -30.0_wp
    REAL(wp) :: vf(CD_NWK_NQ, 2), vt(CD_NWK_NQ, 2), dd(CD_NWK_NQ, 2), zs, lo
    INTEGER :: p
    CALL clear()
    CALL put(24, 1.0_wp, 0.0_wp, 0.0_wp, H)
    CALL put(239, 1.0_wp, 0.0_wp, 0.0_wp, H)
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, H, RHO, G, 3, 1.0e-6_wp, es, em)
    CALL require(es == CD_NWK_OK, 'Wheeler truncation: init')
    ! the shallowest mapped depth of the node, under the lowest elevation the sea can reach
    lo = H + f%eta0 - f%zeta_bound
    zs = H*(H + ZN)/lo - H
    p = CD_NWK_Prefix(f, zs)
    CALL require(p == 1, 'Wheeler truncation: the node drops the short wave from its kinematics')
    CALL CD_NWK_Set_Times(f, 0.0_wp, 0.0_wp)
    CALL CD_NWK_Eval(f, 0.0_wp, 0.0_wp, ZN, f%m, vf, dd)
    CALL CD_NWK_Eval(f, 0.0_wp, 0.0_wp, ZN, p, vt, dd)
    CALL require(ABS(vt(7, 1) - vf(7, 1)) <= 1.0e-12_wp, 'Wheeler truncation: the elevation keeps the short wave')
    CALL require(ABS(vt(1, 1) - vf(1, 1)) <= 1.0e-3_wp*ABS(vf(1, 1)), &
                 'Wheeler truncation: the velocity at the crest equals the full sum within the tolerance')
    ! without stretching the elevation decides only the wetting and takes the kept prefix
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, H, RHO, G, 0, 1.0e-6_wp, es, em)
    CALL require(f%pe_of_p(1) == 1, 'WaveStMod 0: the elevation takes the kept prefix')
    CALL CD_NWK_End(f)
  END SUBROUTINE wheeler_truncation

  SUBROUTINE limits()
    !! more components than CD_NWK_MAX_COMPONENTS stop with a named error; in very deep water a
    !! short wave's depth factor underflows to exactly 0 instead of a subnormal
    INTEGER, PARAMETER :: NB = 2*(CD_NWK_MAX_COMPONENTS + 1)
    REAL(wp), ALLOCATABLE :: br(:), bi(:), bd(:), bk(:)
    REAL(wp) :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2)
    TYPE(CD_NWK_Field) :: fb
    ALLOCATE (br(0:NB/2), bi(0:NB/2), bd(0:NB/2), bk(0:NB/2))
    br = 1.0_wp
    bi = 0.0_wp
    bd = 0.0_wp
    bk = 1.0_wp
    CALL CD_NWK_Init(fb, br, bi, bd, bk, NB, 0.1_wp, 100.0_wp, RHO, G, 0, 0.0_wp, es, em)
    CALL require(es /= CD_NWK_OK .AND. INDEX(em, 'exceed') > 0, 'too many components stop with a named error')
    CALL CD_NWK_End(fb)
    CALL clear()
    CALL put(400, 0.01_wp, 0.0_wp, 0.0_wp, 1000.0_wp)
    CALL put(10, 1.0_wp, 0.0_wp, 0.0_wp, 1000.0_wp)
    CALL CD_NWK_Init(f, cre, cim, dir, kv, N, DT, 1000.0_wp, RHO, G, 0, 0.0_wp, es, em)
    CALL CD_NWK_Set_Step(f, 3)
    CALL CD_NWK_Eval(f, 0.0_wp, 0.0_wp, -900.0_wp, f%m, val, der)
    CALL require(ALL(ABS(val(1:6, :)) < HUGE(1.0_wp)) .AND. ABS(val(1, 1)) > 0.0_wp, &
                 'a deep node with an underflowing short wave keeps the long wave')
    CALL CD_NWK_End(f)
  END SUBROUTINE limits

  SUBROUTINE velocity_ratio()
    !! the weighted velocity ratio against hand computations: one component, sqrt(cosh 2k(z+h) /
    !! cosh 2kh); a JONSWAP set summed directly with cosh and sinh; the deep-water limit; clamping
    REAL(wp), PARAMETER :: H = 60.0_wp, Z = -17.0_wp, HS = 4.0_wp, TP = 8.0_wp
    REAL(wp) :: w(1), k(1), r, ref, om, sw(200), sk(200), num, den, s, wp_, sig, d1, d2, d10, d20
    INTEGER :: j
    k(1) = 0.07_wp
    w(1) = 3.0_wp
    r = CD_NWK_Velocity_Ratio(w, k, H, Z)
    ref = SQRT(COSH(2.0_wp*k(1)*(Z + H))/COSH(2.0_wp*k(1)*H))
    CALL require(ABS(r - ref) < 1.0e-12_wp*ref, 'one component: sqrt(cosh 2k(z+h) / cosh 2kh)')
    num = 0.0_wp
    den = 0.0_wp
    wp_ = 2.0_wp*PI/TP
    DO j = 1, 200
      om = 0.02_wp*REAL(j, wp)
      sig = MERGE(0.07_wp, 0.09_wp, om <= wp_)
      s = 5.0_wp/16.0_wp*HS**2*wp_**4/om**5*EXP(-1.25_wp*(wp_/om)**4)*3.3_wp**EXP(-0.5_wp*((om/wp_ - 1.0_wp)/sig)**2)
      sk(j) = wavenumber(om, H)
      sw(j) = 2.0_wp*s*0.02_wp*om**2           ! |A|^2 omega^2 with |A|^2 = 2 S d omega
      d1 = COSH(sk(j)*(Z + H))/SINH(sk(j)*H)
      d2 = SINH(sk(j)*(Z + H))/SINH(sk(j)*H)
      d10 = COSH(sk(j)*H)/SINH(sk(j)*H)
      d20 = 1.0_wp
      num = num + sw(j)*(d1**2 + d2**2)
      den = den + sw(j)*(d10**2 + d20**2)
    END DO
    r = CD_NWK_Velocity_Ratio(sw, sk, H, Z)
    CALL require(ABS(r - SQRT(num/den)) < 1.0e-10_wp, 'a JONSWAP set: the direct finite-depth sum')
    CALL require(ABS(CD_NWK_Velocity_Ratio(sw, sk, H, 0.0_wp) - 1.0_wp) < 1.0e-12_wp .AND. &
                 ABS(CD_NWK_Velocity_Ratio(sw, sk, H, 5.0_wp) - 1.0_wp) < 1.0e-12_wp, &
                 '1 at the still-water level and above it')
    k(1) = 0.5_wp
    r = CD_NWK_Velocity_Ratio(w, k, 4000.0_wp, -30.0_wp)
    CALL require(ABS(r - EXP(0.5_wp*(-30.0_wp))) < 1.0e-12_wp, 'deep water: e^{kz}, no overflow')
    CALL require(CD_NWK_Velocity_Ratio([0.0_wp], k, H, Z) < 0.0_wp, '-1 without components')
  END SUBROUTINE velocity_ratio

END PROGRAM test_wave_nodewise
