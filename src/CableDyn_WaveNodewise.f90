! File: src/CableDyn_WaveNodewise.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
MODULE CableDyn_WaveNodewise
  !! First-order wave kinematics evaluated at a point from a host's wave components, without a
  !! grid: the node-wise route of the OpenFAST module (WaterKin SEASTATE_SPECTRAL). The components
  !! are SeaState's own (WaveElevC0, WaveDirArr, its wavenumbers), and the sums reproduce the
  !! inverse real FFT with which SeaState fills its grid, so at a grid vertex and a wave step the
  !! values equal the grid's. With N = NStepWave, omega_i = 2 pi i/(N WaveDT) and
  !! theta_i = omega_i t - k_i (x cos beta_i + y sin beta_i):
  !!
  !!   eta = (1/N) Re C_0 + sum_i Re(A_i e^{j theta_i}),     A_i = w_i C_i/N,
  !!   w_i = 2, and 1 for the component at the Nyquist frequency (i = N/2);
  !!   u, v = sum cos/sin beta_i omega_i D1_i(z) Re(A_i e^{j theta_i}),
  !!   w    = -sum omega_i D2_i(z) Im(A_i e^{j theta_i}),
  !!   a    = the time derivative of the velocity (a factor j omega_i),
  !!   pdyn = rho g [(1/N) Re C_0 + sum D3_i(z) Re(A_i e^{j theta_i})],
  !!
  !! with D1 = cosh k(z+h)/sinh kh, D2 = sinh k(z+h)/sinh kh, D3 = cosh k(z+h)/cosh kh, written as
  !! (e^{kz} +- e^{-k(z+2h)})/(1 -+ e^{-2kh}) so that deep components do not overflow. The
  !! component at zero frequency carries no velocity (SeaState gives it 0 * HUGE = 0).
  !!
  !! Stretching follows SeaState's access rules (SeaSt_WaveField WaveField_GetNodeWaveKin, called
  !! with the node forced into the water): WaveStMod 0 evaluates at min(z, 0) (the caller zeroes
  !! a node above the still-water level); 1 at min(z, 0); 2 above the still-water level the value
  !! at z = 0 plus z times its vertical derivative there (SeaState's PWave*0 terms); 3 at the
  !! Wheeler depth z' = h (h + z)/(h + eta) - h, at most 0. A node below the seabed takes the
  !! seabed values (SeaState's grid clamps there).
  !!
  !! Time: the field is evaluated at the two wave steps t_n = n WaveDT and t_n+1 that bracket the
  !! sample time, at one position per node and interval (the caller's choice), with the exact time
  !! derivatives (under Wheeler stretching including the motion of the mapped depth), and
  !! interpolated between them by cubic Hermite polynomials (CD_NWK_Hermite).
  !!
  !! Truncation: the components are sorted by wavenumber. A node at depth z keeps the shortest
  !! prefix whose dropped velocity variance, sum 0.5 omega^2 |A|^2 D1(z)^2 over the dropped
  !! components, is at most tol times the velocity variance of all components at that depth, and
  !! whose dropped acceleration variance (omega^4) is at most tol times its own total there. The
  !! prefix is tabulated on NLEV depth levels from the seabed to the surface. A dropped component
  !! has a larger wavenumber than every kept one and decays faster with depth, so the dropped share
  !! of a prefix only falls with depth: a node takes the prefix of the level at or above the
  !! shallowest depth it can reach, and both bounds hold at every depth it reaches. tol = 0 keeps
  !! every component.
  !!
  !! Under Wheeler stretching the elevation sets the mapped depth, z' = h (h + z)/(h + eta) - h, of
  !! the kept components, and a short wave too short to reach the node still moves the surface.
  !! The elevation there is summed over its own prefix, at least the kept one: an elevation error
  !! d eta moves z' by (h + z')/(h + eta) d eta and the kept velocity by its vertical gradient
  !! times that, so the prefix is the shortest one for which the variance of that velocity error,
  !! sum k^2 (D1^2 + D2^2) |A|^2 omega^2 / 2 over the kept components times ((h + z')/(h + eta_min))^2
  !! times the dropped elevation variance, is at most tol times the velocity variance at z', and
  !! the same for the acceleration (weights omega^4, and the dropped elevation rate through the
  !! moving depth). Both factors fall with depth, so the prefix of the node's shallowest mapped
  !! depth serves every depth it reaches. It is tabulated with the kept prefix (pe_of_p). Without
  !! Wheeler stretching the elevation only decides the wetting, of a node near the surface that
  !! keeps nearly every component, and takes the kept prefix.
  !!
  !! Cost per node and wave step: one block sine/cosine of the position phase over the retained
  !! components (CD_Wave_SinCos), and one or two block exponentials (two under Wheeler
  !! stretching, at each end's mapped depth), then the sums, each in CD_WAVE_LANES interleaved
  !! partial sums added in a fixed order (CD_Wave_Sum_Lanes): the result does not depend on the
  !! thread count or the compiler's vector width. No allocation after CD_NWK_Init. The field holds
  !! the workspaces of the evaluation, so CD_NWK_Eval is not reentrant: one field serves one thread
  !! at a time (the OpenFAST module evaluates its nodes in turn).
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_WaveMath, ONLY: CD_Wave_SinCos, CD_Wave_Exp, CD_Wave_Sum_Lanes, CD_WAVE_LANES
  IMPLICIT NONE
  PRIVATE

  PUBLIC :: CD_NWK_Field, CD_NWK_Init, CD_NWK_Set_Step, CD_NWK_Set_Times, CD_NWK_Eval, CD_NWK_Hermite
  PUBLIC :: CD_NWK_Locate_Step, CD_NWK_Prefix, CD_NWK_Dropped, CD_NWK_End, CD_NWK_Velocity_Ratio

  INTEGER, PARAMETER, PUBLIC :: CD_NWK_OK = 0, CD_NWK_BADINPUT = 1
  !> quantities: 1-3 velocity, 4-6 acceleration, 7 free-surface elevation, 8 dynamic pressure
  INTEGER, PARAMETER, PUBLIC :: CD_NWK_NQ = 8
  INTEGER, PARAMETER :: NLEV = 1024
  REAL(wp), PARAMETER :: TWO_PI = 6.28318530717958647692_wp
  REAL(wp), PARAMETER :: EX_FLUSH = -708.0_wp          !< exponents at or below it give 0 (depth_factors)
  INTEGER, PARAMETER, PUBLIC :: CD_NWK_MAX_COMPONENTS = 100000  !< the most components the route takes

  TYPE :: CD_NWK_Field
    INTEGER :: m = 0                                  !< components with a nonzero amplitude
    INTEGER :: stmod = 0                              !< SeaState WaveStMod
    INTEGER :: nstep = 0                              !< SeaState NStepWave
    REAL(wp) :: dt = 0.0_wp, h = 0.0_wp, rho_g = 0.0_wp, tol = 0.0_wp
    REAL(wp) :: eta0 = 0.0_wp                         !< the zero-frequency term (1/N) Re C_0
    REAL(wp) :: zeta_bound = 0.0_wp                   !< |eta - eta0| <= zeta_bound
    REAL(wp) :: var_v = 0.0_wp, var_a = 0.0_wp        !< surface velocity and acceleration variances
    ! the components, sorted by k
    REAL(wp), ALLOCATABLE :: ar(:), ai(:), om(:), kk(:), cb(:), sb(:), dsh(:), dch(:), e2h(:)
    INTEGER, ALLOCATABLE :: src(:)                    !< SeaState index of each component
    ! the truncation table: prefix per depth level, uniform from -h (level 1) to 0 (level NLEV)
    INTEGER, ALLOCATABLE :: plev(:)
    ! the elevation prefix of a node that keeps p components (Wheeler stretching; else p)
    INTEGER, ALLOCATABLE :: pe_of_p(:)
    ! the wave step the time phasors hold, and the phasors exp(j omega t) at its two ends
    INTEGER :: step = -HUGE(1)
    REAL(wp) :: ta = 0.0_wp
    REAL(wp), ALLOCATABLE :: ca(:), sa(:), cbe(:), sbe(:)
    ! workspaces
    REAL(wp), ALLOCATABLE :: th(:), cs(:), sn(:), ex(:), ee(:), rr(:, :), ii(:, :), d1(:), d2(:), d3(:), d4(:)
  END TYPE CD_NWK_Field

CONTAINS

  SUBROUTINE CD_NWK_Init(f, c_re, c_im, dir_deg, k, nstep, wave_dt, depth, rho, g, stmod, tol, ErrStat, ErrMsg)
    !! Build the field from SeaState's components, indexed 0 .. N/2 as WaveElevC0(1:2, :),
    !! WaveDirArr(:) (deg) and the wavenumbers k (SeaState's WaveNumber of each frequency, in
    !! the depth `depth` = EffWtrDpth).
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    REAL(wp), INTENT(IN) :: c_re(0:), c_im(0:), dir_deg(0:), k(0:)
    INTEGER, INTENT(IN) :: nstep, stmod
    REAL(wp), INTENT(IN) :: wave_dt, depth, rho, g, tol
    INTEGER, INTENT(OUT) :: ErrStat
    CHARACTER(*), INTENT(OUT) :: ErrMsg
    INTEGER :: n2, i, j, m, lev, p
    INTEGER, ALLOCATABLE :: idx(:)
    REAL(wp) :: wgt, d2r, a2, z, tail_v, tail_a, e, loc_v, loc_a
    REAL(wp) :: lo, c2, gv, ga, e1, e2, gk, tail_e, tail_r
    INTEGER :: pe
    REAL(wp), ALLOCATABLE :: kv(:), wv(:), wa(:), ez(:), we(:), wr(:)

    ErrStat = CD_NWK_OK
    ErrMsg = ''
    CALL CD_NWK_End(f)
    n2 = nstep/2
    IF (nstep < 2 .OR. MOD(nstep, 2) /= 0 .OR. .NOT. (wave_dt > 0.0_wp) .OR. .NOT. (depth > 0.0_wp) .OR. &
        UBOUND(c_re, 1) < n2 .OR. UBOUND(c_im, 1) < n2 .OR. UBOUND(dir_deg, 1) < n2 .OR. UBOUND(k, 1) < n2 .OR. &
        stmod < 0 .OR. stmod > 3 .OR. .NOT. (tol >= 0.0_wp .AND. tol < 1.0_wp)) THEN
      ErrStat = CD_NWK_BADINPUT
      ErrMsg = 'CD_NWK_Init: inconsistent wave components (NStepWave, WaveDT, depth, array bounds, WaveStMod or tol)'
      RETURN
    END IF
    f%nstep = nstep
    f%dt = wave_dt
    f%h = depth
    f%rho_g = rho*g
    f%stmod = stmod
    f%tol = tol
    f%eta0 = c_re(0)/REAL(nstep, wp)
    m = COUNT([(c_re(i)**2 + c_im(i)**2 > 0.0_wp, i=1, n2)])
    IF (m > CD_NWK_MAX_COMPONENTS) THEN
      ErrStat = CD_NWK_BADINPUT
      WRITE (ErrMsg, '(A,I0,A,I0,A)') 'CD_NWK_Init: ', m, ' wave components exceed the ', CD_NWK_MAX_COMPONENTS, &
        ' the node-wise route takes (each node sums them at every wave step); shorten WaveTMax or narrow '// &
        'WvLowCOff to WvHiCOff'
      RETURN
    END IF
    ALLOCATE (idx(m), kv(m))
    j = 0
    DO i = 1, n2
      IF (.NOT. (c_re(i)**2 + c_im(i)**2 > 0.0_wp)) CYCLE
      IF (.NOT. (k(i) > 0.0_wp)) THEN
        ErrStat = CD_NWK_BADINPUT
        ErrMsg = 'CD_NWK_Init: a wave component has no positive wavenumber'
        RETURN
      END IF
      j = j + 1
      idx(j) = i
      kv(j) = k(i)
    END DO
    CALL sort_by_key(kv, idx)
    f%m = m
    ALLOCATE (f%ar(m), f%ai(m), f%om(m), f%kk(m), f%cb(m), f%sb(m), f%dsh(m), f%dch(m), f%e2h(m), f%src(m), &
              f%ca(m), f%sa(m), f%cbe(m), f%sbe(m), f%th(m), f%cs(m), f%sn(m), f%ex(2*m), f%ee(2*m), &
              f%rr(m, 2), f%ii(m, 2), f%d1(m), f%d2(m), f%d3(m), f%d4(m), f%plev(NLEV))
    d2r = TWO_PI/360.0_wp
    f%zeta_bound = 0.0_wp
    DO j = 1, m
      i = idx(j)
      wgt = 2.0_wp
      IF (i == n2) wgt = 1.0_wp
      f%src(j) = i
      f%ar(j) = wgt*c_re(i)/REAL(nstep, wp)
      f%ai(j) = wgt*c_im(i)/REAL(nstep, wp)
      f%om(j) = TWO_PI*REAL(i, wp)/(REAL(nstep, wp)*wave_dt)
      f%kk(j) = k(i)
      f%cb(j) = COS(d2r*dir_deg(i))
      f%sb(j) = SIN(d2r*dir_deg(i))
      f%e2h(j) = EXP(-2.0_wp*k(i)*depth)
      f%dsh(j) = 1.0_wp/(1.0_wp - f%e2h(j))
      f%dch(j) = 1.0_wp/(1.0_wp + f%e2h(j))
      f%zeta_bound = f%zeta_bound + SQRT(f%ar(j)**2 + f%ai(j)**2)
    END DO
    ! surface variances and the truncation table
    ALLOCATE (wv(m), wa(m))
    f%var_v = 0.0_wp
    f%var_a = 0.0_wp
    DO j = 1, m
      a2 = 0.5_wp*(f%ar(j)**2 + f%ai(j)**2)
      wv(j) = a2*f%om(j)**2
      wa(j) = a2*f%om(j)**4
      e = (1.0_wp + f%e2h(j))*f%dsh(j)               ! D1(0) = coth kh
      f%var_v = f%var_v + wv(j)*e*e
      f%var_a = f%var_a + wa(j)*e*e
    END DO
    ALLOCATE (ez(m))
    DO lev = 1, NLEV
      IF (tol <= 0.0_wp .OR. m == 0) THEN
        f%plev(lev) = m
        CYCLE
      END IF
      z = -depth + depth*REAL(lev - 1, wp)/REAL(NLEV - 1, wp)
      ! the variances at this depth: the bound is relative to them, not to the surface totals
      loc_v = 0.0_wp
      loc_a = 0.0_wp
      DO j = 1, m
        ez(j) = ((EXP(f%kk(j)*z) + EXP(-f%kk(j)*(z + 2.0_wp*depth)))*f%dsh(j))**2
        loc_v = loc_v + wv(j)*ez(j)
        loc_a = loc_a + wa(j)*ez(j)
      END DO
      tail_v = 0.0_wp
      tail_a = 0.0_wp
      p = m
      DO j = m, 1, -1
        IF (tail_v + wv(j)*ez(j) > tol*loc_v .OR. tail_a + wa(j)*ez(j) > tol*loc_a) EXIT
        tail_v = tail_v + wv(j)*ez(j)
        tail_a = tail_a + wa(j)*ez(j)
        p = j - 1
      END DO
      f%plev(lev) = p
    END DO
    ! a prefix never shrinks toward the surface (the table is monotone by construction; enforce it)
    DO lev = 2, NLEV
      f%plev(lev) = MAX(f%plev(lev), f%plev(lev - 1))
    END DO
    ! the elevation prefix under Wheeler stretching (see the module header): at each level, of the
    ! components beyond the kept prefix those whose elevation moves the mapped depth too little to
    ! matter; per kept prefix the largest over the levels that give it
    ALLOCATE (f%pe_of_p(0:m))
    f%pe_of_p = -1
    lo = depth + f%eta0 - f%zeta_bound              ! h + eta at its lowest
    IF (stmod == 3 .AND. tol > 0.0_wp .AND. m > 0 .AND. lo > 0.0_wp) THEN
      ALLOCATE (we(m), wr(m))
      DO j = 1, m
        we(j) = 0.5_wp*(f%ar(j)**2 + f%ai(j)**2)
        wr(j) = we(j)*f%om(j)**2
      END DO
      DO lev = 1, NLEV
        z = -depth + depth*REAL(lev - 1, wp)/REAL(NLEV - 1, wp)
        p = f%plev(lev)
        loc_v = 0.0_wp
        loc_a = 0.0_wp
        gv = 0.0_wp
        ga = 0.0_wp
        DO j = 1, m
          e1 = (EXP(f%kk(j)*z) + EXP(-f%kk(j)*(z + 2.0_wp*depth)))*f%dsh(j)
          loc_v = loc_v + wv(j)*e1*e1
          loc_a = loc_a + wa(j)*e1*e1
          IF (j > p) CYCLE
          e2 = (EXP(f%kk(j)*z) - EXP(-f%kk(j)*(z + 2.0_wp*depth)))*f%dsh(j)
          gk = f%kk(j)**2*(e1*e1 + e2*e2)
          gv = gv + wv(j)*gk
          ga = ga + wa(j)*gk
        END DO
        c2 = ((depth + z)/lo)**2
        pe = m
        tail_e = 0.0_wp
        tail_r = 0.0_wp
        DO j = m, p + 1, -1
          IF (c2*gv*(tail_e + we(j)) > tol*loc_v .OR. &
              c2*(ga*(tail_e + we(j)) + gv*(tail_r + wr(j))) > tol*loc_a) EXIT
          tail_e = tail_e + we(j)
          tail_r = tail_r + wr(j)
          pe = j - 1
        END DO
        f%pe_of_p(p) = MAX(f%pe_of_p(p), pe)
      END DO
    END IF
    ! a prefix no level gives keeps every elevation component under Wheeler stretching
    DO j = 0, m
      IF (f%pe_of_p(j) < 0) f%pe_of_p(j) = MERGE(m, j, stmod == 3)
    END DO
  END SUBROUTINE CD_NWK_Init

  SUBROUTINE CD_NWK_End(f)
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    IF (ALLOCATED(f%ar)) DEALLOCATE (f%ar, f%ai, f%om, f%kk, f%cb, f%sb, f%dsh, f%dch, f%e2h, f%src, f%ca, f%sa, &
                                     f%cbe, f%sbe, f%th, f%cs, f%sn, f%ex, f%ee, f%rr, f%ii, f%d1, f%d2, f%d3, &
                                     f%d4, f%plev)
    IF (ALLOCATED(f%pe_of_p)) DEALLOCATE (f%pe_of_p)
    f%m = 0
    f%step = -HUGE(1)
  END SUBROUTINE CD_NWK_End

  PURE INTEGER FUNCTION CD_NWK_Prefix(f, z_shallow) RESULT(p)
    !! The components a node keeps when it can reach no shallower than z_shallow (m: all).
    TYPE(CD_NWK_Field), INTENT(IN) :: f
    REAL(wp), INTENT(IN) :: z_shallow
    INTEGER :: lev
    REAL(wp) :: s
    IF (f%m == 0) THEN
      p = 0
      RETURN
    END IF
    s = (MIN(MAX(z_shallow, -f%h), 0.0_wp) + f%h)/f%h*REAL(NLEV - 1, wp)
    lev = MIN(NLEV, MAX(1, CEILING(s - 1.0e-12_wp) + 1))
    p = f%plev(lev)
  END FUNCTION CD_NWK_Prefix

  SUBROUTINE CD_NWK_Dropped(f, z, p, drop_v, drop_a)
    !! The velocity and acceleration variances a node at depth z drops when it keeps the first p
    !! components, each relative to its own total at that depth.
    TYPE(CD_NWK_Field), INTENT(IN) :: f
    REAL(wp), INTENT(IN) :: z
    INTEGER, INTENT(IN) :: p
    REAL(wp), INTENT(OUT) :: drop_v, drop_a
    INTEGER :: j
    REAL(wp) :: zc, e, a2, loc_v, loc_a
    drop_v = 0.0_wp
    drop_a = 0.0_wp
    loc_v = 0.0_wp
    loc_a = 0.0_wp
    zc = MIN(MAX(z, -f%h), 0.0_wp)
    DO j = 1, f%m
      a2 = 0.5_wp*(f%ar(j)**2 + f%ai(j)**2)
      e = ((EXP(f%kk(j)*zc) + EXP(-f%kk(j)*(zc + 2.0_wp*f%h)))*f%dsh(j))**2
      loc_v = loc_v + a2*f%om(j)**2*e
      loc_a = loc_a + a2*f%om(j)**4*e
      IF (j <= p) CYCLE
      drop_v = drop_v + a2*f%om(j)**2*e
      drop_a = drop_a + a2*f%om(j)**4*e
    END DO
    IF (loc_v > 0.0_wp) drop_v = drop_v/loc_v
    IF (loc_a > 0.0_wp) drop_a = drop_a/loc_a
  END SUBROUTINE CD_NWK_Dropped

  PURE REAL(wp) FUNCTION CD_NWK_Velocity_Ratio(w, k, depth, z) RESULT(r)
    !! The rms wave-particle velocity magnitude (horizontal and vertical) at depth z over its value
    !! at the still-water level, for components of weights w = |A|^2 omega^2 (any common factor) and
    !! wavenumbers k in water of depth `depth`, with the finite-depth Airy transfer: per component
    !! D1^2 + D2^2 = 2 (e^{2kz} + e^{-2k(z+2h)}) / (1 - e^{-2kh})^2 (D1 = cosh k(z+h)/sinh kh,
    !! D2 = sinh k(z+h)/sinh kh), which tends to 2 e^{2kz} in deep water and does not overflow. z
    !! is clamped to the water column; -1 when the weights are all zero.
    REAL(wp), INTENT(IN) :: w(:), k(:), depth, z
    REAL(wp) :: zc, num, den, s
    INTEGER :: j
    zc = MIN(MAX(z, -depth), 0.0_wp)
    num = 0.0_wp
    den = 0.0_wp
    DO j = 1, MIN(SIZE(w), SIZE(k))
      IF (.NOT. (w(j) > 0.0_wp .AND. k(j) > 0.0_wp)) CYCLE
      s = (1.0_wp - EXP(-2.0_wp*k(j)*depth))**2
      num = num + w(j)*(EXP(2.0_wp*k(j)*zc) + EXP(-2.0_wp*k(j)*(zc + 2.0_wp*depth)))/s
      den = den + w(j)*(1.0_wp + EXP(-4.0_wp*k(j)*depth))/s
    END DO
    r = -1.0_wp
    IF (den > 0.0_wp) r = SQRT(num/den)
  END FUNCTION CD_NWK_Velocity_Ratio

  PURE SUBROUTINE CD_NWK_Locate_Step(time, shift, dt, n, s, t_mid)
    !! The wave step n and the fraction s in [0, 1] of it at which the sea of the simulation time
    !! `time` is read: the wave time is time + shift (SeaState's WaveTimeShift), which may be
    !! negative (the components are periodic, CD_NWK_Set_Step). t_mid is the simulation time of the
    !! middle of that step, to which a node is advanced for its evaluation.
    REAL(wp), INTENT(IN) :: time, shift, dt
    INTEGER, INTENT(OUT) :: n
    REAL(wp), INTENT(OUT) :: s, t_mid
    REAL(wp) :: tw
    tw = time + shift
    n = FLOOR(tw/dt + 1.0E-9_wp)
    s = MIN(MAX((tw - REAL(n, wp)*dt)/dt, 0.0_wp), 1.0_wp)
    t_mid = REAL(n, wp)*dt + 0.5_wp*dt - shift
  END SUBROUTINE CD_NWK_Locate_Step

  SUBROUTINE CD_NWK_Set_Step(f, n)
    !! Hold the time phasors exp(j omega t) of wave steps n and n + 1 (shared by every node).
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    INTEGER, INTENT(IN) :: n
    INTEGER :: j, nm
    REAL(wp) :: ph
    IF (n == f%step .OR. f%m == 0) THEN
      f%step = n
      f%ta = REAL(n, wp)*f%dt
      RETURN
    END IF
    f%step = n
    f%ta = REAL(n, wp)*f%dt
    ! omega_j t_n = 2 pi i n/N exactly: reduce i n modulo N in integers first
    nm = MODULO(n, f%nstep)
    DO j = 1, f%m
      ph = TWO_PI*REAL(MODULO(INT(f%src(j), KIND=8)*INT(nm, KIND=8), INT(f%nstep, KIND=8)), wp)/REAL(f%nstep, wp)
      f%th(j) = ph
    END DO
    CALL CD_Wave_SinCos(f%m, f%th, f%sa, f%ca)
    nm = MODULO(n + 1, f%nstep)
    DO j = 1, f%m
      f%th(j) = TWO_PI*REAL(MODULO(INT(f%src(j), KIND=8)*INT(nm, KIND=8), INT(f%nstep, KIND=8)), wp)/ &
                REAL(f%nstep, wp)
    END DO
    CALL CD_Wave_SinCos(f%m, f%th, f%sbe, f%cbe)
  END SUBROUTINE CD_NWK_Set_Step

  SUBROUTINE CD_NWK_Set_Times(f, ta, tb)
    !! Hold the time phasors of two arbitrary times ta and tb (tests and diagnostics; the run uses
    !! CD_NWK_Set_Step, whose phases at the wave steps are exact). Marks no wave step as held.
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    REAL(wp), INTENT(IN) :: ta, tb
    f%step = -HUGE(1)
    f%ta = ta
    IF (f%m == 0) RETURN
    f%th(1:f%m) = f%om*ta
    CALL CD_Wave_SinCos(f%m, f%th, f%sa, f%ca)
    f%th(1:f%m) = f%om*tb
    CALL CD_Wave_SinCos(f%m, f%th, f%sbe, f%cbe)
  END SUBROUTINE CD_NWK_Set_Times

  SUBROUTINE CD_NWK_Eval(f, x, y, z, p, val, der)
    !! The quantities (CD_NWK_NQ) and their time derivatives at the two ends of the held wave
    !! step (val(:, e), der(:, e), e = 1 at t_n, 2 at t_n+1) at the point (x, y, z), from the first
    !! p components (the elevation under Wheeler stretching from its own prefix, pe_of_p(p), at
    !! least p). Stretching per f%stmod (see the module header); a node above the still-water
    !! level is not zeroed here (WaveStMod 0 evaluates at the surface; the caller decides).
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    REAL(wp), INTENT(IN) :: x, y, z
    INTEGER, INTENT(IN) :: p
    REAL(wp), INTENT(OUT) :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2)
    REAL(wp) :: zb, ze(2), zeta(2), dzeta(2), dzdt(2), s(CD_NWK_NQ), sd(CD_NWK_NQ), sz(CD_NWK_NQ), szt(CD_NWK_NQ)
    REAL(wp) :: h
    INTEGER :: j, e, np, ne
    LOGICAL :: shared, extrap

    val = 0.0_wp
    der = 0.0_wp
    val(7, :) = f%eta0
    val(8, :) = f%rho_g*f%eta0
    np = MIN(MAX(p, 0), f%m)
    IF (np == 0) RETURN
    h = f%h
    ne = MAX(np, MIN(f%pe_of_p(np), f%m))
    ! the position phase and the complex amplitude at both ends
    DO j = 1, ne
      f%th(j) = -f%kk(j)*(x*f%cb(j) + y*f%sb(j))
    END DO
    CALL CD_Wave_SinCos(ne, f%th, f%sn, f%cs)
    DO j = 1, ne
      ! e^{j(theta_x + omega t)} = (cs + j sn)(ca + j sa), times A = ar + j ai
      CALL cmul3(f%ar(j), f%ai(j), f%cs(j), f%sn(j), f%ca(j), f%sa(j), f%rr(j, 1), f%ii(j, 1))
      CALL cmul3(f%ar(j), f%ai(j), f%cs(j), f%sn(j), f%cbe(j), f%sbe(j), f%rr(j, 2), f%ii(j, 2))
    END DO
    ! the free-surface elevation and its rate at both ends
    DO e = 1, 2
      zeta(e) = f%eta0 + lane_sum(ne, f%rr(:, e))
      dzeta(e) = -lane_dot(ne, f%om, f%ii(:, e))
    END DO
    ! the evaluation depths
    zb = MAX(z, -h)
    extrap = f%stmod == 2 .AND. z > 0.0_wp
    dzdt = 0.0_wp
    DO e = 1, 2
      IF (f%stmod == 3) THEN
        ze(e) = 0.0_wp
        IF (h + zeta(e) > 0.0_wp) THEN
          ze(e) = h*(h + z)/(h + zeta(e)) - h
          IF (ze(e) < 0.0_wp) THEN
            dzdt(e) = -h*(h + z)/(h + zeta(e))**2*dzeta(e)
          ELSE
            ze(e) = 0.0_wp
          END IF
        END IF
        IF (ze(e) <= -h) THEN
          ze(e) = -h
          dzdt(e) = 0.0_wp
        END IF
      ELSE
        ze(e) = MIN(zb, 0.0_wp)
      END IF
    END DO
    shared = .NOT. (ABS(ze(1) - ze(2)) > 0.0_wp)
    DO e = 1, 2
      IF (e == 1 .OR. .NOT. shared) CALL depth_factors(f, np, ze(e))
      CALL sums(f, np, e, s, sd, sz, szt, f%stmod == 3 .OR. extrap, extrap)
      IF (extrap) THEN
        val(:, e) = s + z*sz
        der(:, e) = sd + z*szt
      ELSE IF (f%stmod == 3) THEN
        val(:, e) = s
        der(:, e) = sd + sz*dzdt(e)
      ELSE
        val(:, e) = s
        der(:, e) = sd
      END IF
      val(7, e) = zeta(e)
      der(7, e) = dzeta(e)
      val(8, e) = val(8, e) + f%rho_g*f%eta0
    END DO
  END SUBROUTINE CD_NWK_Eval

  PURE SUBROUTINE CD_NWK_Hermite(val, der, dt, s, q)
    !! Cubic Hermite interpolation at the fraction s in [0, 1] of the wave step dt between the
    !! end values val(:, 1:2) with the end time derivatives der(:, 1:2).
    REAL(wp), INTENT(IN) :: val(:, :), der(:, :), dt, s
    REAL(wp), INTENT(OUT) :: q(:)
    REAL(wp) :: s2, s3, h00, h10, h01, h11
    s2 = s*s
    s3 = s2*s
    h00 = 2.0_wp*s3 - 3.0_wp*s2 + 1.0_wp
    h10 = s3 - 2.0_wp*s2 + s
    h01 = -2.0_wp*s3 + 3.0_wp*s2
    h11 = s3 - s2
    q = h00*val(:, 1) + h10*dt*der(:, 1) + h01*val(:, 2) + h11*dt*der(:, 2)
  END SUBROUTINE CD_NWK_Hermite

  ! ---------------------------------------------------------------------------------------------

  PURE SUBROUTINE cmul3(ar, ai, c1, s1, c2, s2, re, im)
    !! (ar + j ai)(c1 + j s1)(c2 + j s2)
    REAL(wp), INTENT(IN) :: ar, ai, c1, s1, c2, s2
    REAL(wp), INTENT(OUT) :: re, im
    REAL(wp) :: c, s
    c = c1*c2 - s1*s2
    s = s1*c2 + c1*s2
    re = ar*c - ai*s
    im = ar*s + ai*c
  END SUBROUTINE cmul3

  SUBROUTINE depth_factors(f, np, z)
    !! D1..D4 of the first np components at depth z (-h <= z <= 0).
    TYPE(CD_NWK_Field), INTENT(INOUT) :: f
    INTEGER, INTENT(IN) :: np
    REAL(wp), INTENT(IN) :: z
    INTEGER :: j
    REAL(wp) :: a, b
    ! an exponent below EX_FLUSH gives 0: exp(-708) is under 1e-307 of the amplitude, and the
    ! clamp keeps the block exponential on its vector path (no libm call, no subnormals)
    DO j = 1, np
      f%ex(j) = MAX(f%kk(j)*z, EX_FLUSH)
      f%ex(np + j) = MAX(-f%kk(j)*(z + 2.0_wp*f%h), EX_FLUSH)
    END DO
    CALL CD_Wave_Exp(2*np, f%ex, f%ee)
    DO j = 1, 2*np
      f%ee(j) = MERGE(0.0_wp, f%ee(j), f%ex(j) <= EX_FLUSH)
    END DO
    DO j = 1, np
      a = f%ee(j) + f%ee(np + j)
      b = f%ee(j) - f%ee(np + j)
      f%d1(j) = a*f%dsh(j)
      f%d2(j) = b*f%dsh(j)
      f%d3(j) = a*f%dch(j)
      f%d4(j) = b*f%dch(j)
    END DO
  END SUBROUTINE depth_factors

  SUBROUTINE sums(f, np, e, s, sd, sz, szt, want_z, want_zt)
    !! The quantities s, their time derivatives sd, and on request their vertical derivatives sz
    !! and the time derivatives of those szt, at end e, from the held depth factors.
    TYPE(CD_NWK_Field), INTENT(IN) :: f
    INTEGER, INTENT(IN) :: np, e
    REAL(wp), INTENT(OUT) :: s(CD_NWK_NQ), sd(CD_NWK_NQ), sz(CD_NWK_NQ), szt(CD_NWK_NQ)
    LOGICAL, INTENT(IN) :: want_z, want_zt
    INTEGER, PARAMETER :: NS = 29
    REAL(wp) :: lane(CD_WAVE_LANES, NS), w1, w2, w3, r, q, k
    INTEGER :: i0, l, j, nl, n

    n = 16
    IF (want_z) n = 24
    IF (want_zt) n = NS
    ! only the lanes and columns this call uses
    lane(1:MIN(CD_WAVE_LANES, np), 1:n) = 0.0_wp
    DO i0 = 1, np, CD_WAVE_LANES
      nl = MIN(CD_WAVE_LANES, np - i0 + 1)
      DO l = 1, nl
        j = i0 + l - 1
        r = f%rr(j, e)
        q = f%ii(j, e)
        w1 = f%om(j)
        w2 = w1*w1
        w3 = w2*w1
        ! values
        lane(l, 1) = lane(l, 1) + w1*f%cb(j)*f%d1(j)*r
        lane(l, 2) = lane(l, 2) + w1*f%sb(j)*f%d1(j)*r
        lane(l, 3) = lane(l, 3) - w1*f%d2(j)*q
        lane(l, 4) = lane(l, 4) - w2*f%cb(j)*f%d1(j)*q
        lane(l, 5) = lane(l, 5) - w2*f%sb(j)*f%d1(j)*q
        lane(l, 6) = lane(l, 6) - w2*f%d2(j)*r
        lane(l, 7) = lane(l, 7) + f%d3(j)*r
        ! time derivatives of the accelerations and of the pressure
        lane(l, 8) = lane(l, 8) - w3*f%cb(j)*f%d1(j)*r
        lane(l, 9) = lane(l, 9) - w3*f%sb(j)*f%d1(j)*r
        lane(l, 10) = lane(l, 10) + w3*f%d2(j)*q
        lane(l, 11) = lane(l, 11) - w1*f%d3(j)*q
      END DO
      IF (n > 16) THEN
        DO l = 1, nl
          j = i0 + l - 1
          r = f%rr(j, e)
          q = f%ii(j, e)
          w1 = f%om(j)
          w2 = w1*w1
          k = f%kk(j)
          ! vertical derivatives: dD1/dz = k D2, dD2/dz = k D1, dD3/dz = k D4
          lane(l, 17) = lane(l, 17) + w1*f%cb(j)*k*f%d2(j)*r
          lane(l, 18) = lane(l, 18) + w1*f%sb(j)*k*f%d2(j)*r
          lane(l, 19) = lane(l, 19) - w1*k*f%d1(j)*q
          lane(l, 20) = lane(l, 20) - w2*f%cb(j)*k*f%d2(j)*q
          lane(l, 21) = lane(l, 21) - w2*f%sb(j)*k*f%d2(j)*q
          lane(l, 22) = lane(l, 22) - w2*k*f%d1(j)*r
          lane(l, 23) = lane(l, 23) + k*f%d4(j)*r
        END DO
      END IF
      IF (n > 24) THEN
        DO l = 1, nl
          j = i0 + l - 1
          r = f%rr(j, e)
          q = f%ii(j, e)
          w1 = f%om(j)
          w3 = w1*w1*w1
          k = f%kk(j)
          lane(l, 25) = lane(l, 25) - w3*f%cb(j)*k*f%d2(j)*r
          lane(l, 26) = lane(l, 26) - w3*f%sb(j)*k*f%d2(j)*r
          lane(l, 27) = lane(l, 27) + w3*k*f%d1(j)*q
          lane(l, 28) = lane(l, 28) - w1*k*f%d4(j)*q
        END DO
      END IF
    END DO
    nl = MIN(CD_WAVE_LANES, np)
    s(1) = CD_Wave_Sum_Lanes(lane(:, 1), nl)
    s(2) = CD_Wave_Sum_Lanes(lane(:, 2), nl)
    s(3) = CD_Wave_Sum_Lanes(lane(:, 3), nl)
    s(4) = CD_Wave_Sum_Lanes(lane(:, 4), nl)
    s(5) = CD_Wave_Sum_Lanes(lane(:, 5), nl)
    s(6) = CD_Wave_Sum_Lanes(lane(:, 6), nl)
    s(7) = 0.0_wp                                     ! the elevation is set by the caller
    s(8) = f%rho_g*CD_Wave_Sum_Lanes(lane(:, 7), nl)
    sd(1:3) = s(4:6)
    sd(4) = CD_Wave_Sum_Lanes(lane(:, 8), nl)
    sd(5) = CD_Wave_Sum_Lanes(lane(:, 9), nl)
    sd(6) = CD_Wave_Sum_Lanes(lane(:, 10), nl)
    sd(7) = 0.0_wp
    sd(8) = f%rho_g*CD_Wave_Sum_Lanes(lane(:, 11), nl)
    sz = 0.0_wp
    szt = 0.0_wp
    IF (n > 16) THEN
      DO j = 1, 6
        sz(j) = CD_Wave_Sum_Lanes(lane(:, 16 + j), nl)
      END DO
      sz(8) = f%rho_g*CD_Wave_Sum_Lanes(lane(:, 23), nl)
    END IF
    IF (n > 24) THEN
      szt(1:3) = sz(4:6)
      szt(4) = CD_Wave_Sum_Lanes(lane(:, 25), nl)
      szt(5) = CD_Wave_Sum_Lanes(lane(:, 26), nl)
      szt(6) = CD_Wave_Sum_Lanes(lane(:, 27), nl)
      szt(8) = f%rho_g*CD_Wave_Sum_Lanes(lane(:, 28), nl)
    END IF
  END SUBROUTINE sums

  REAL(wp) FUNCTION lane_sum(n, a) RESULT(total)
    INTEGER, INTENT(IN) :: n
    REAL(wp), INTENT(IN) :: a(:)
    REAL(wp) :: lane(CD_WAVE_LANES)
    INTEGER :: i0, l
    lane = 0.0_wp
    DO i0 = 1, n, CD_WAVE_LANES
      DO l = 1, MIN(CD_WAVE_LANES, n - i0 + 1)
        lane(l) = lane(l) + a(i0 + l - 1)
      END DO
    END DO
    total = CD_Wave_Sum_Lanes(lane, MIN(CD_WAVE_LANES, n))
  END FUNCTION lane_sum

  REAL(wp) FUNCTION lane_dot(n, a, b) RESULT(total)
    INTEGER, INTENT(IN) :: n
    REAL(wp), INTENT(IN) :: a(:), b(:)
    REAL(wp) :: lane(CD_WAVE_LANES)
    INTEGER :: i0, l
    lane = 0.0_wp
    DO i0 = 1, n, CD_WAVE_LANES
      DO l = 1, MIN(CD_WAVE_LANES, n - i0 + 1)
        lane(l) = lane(l) + a(i0 + l - 1)*b(i0 + l - 1)
      END DO
    END DO
    total = CD_Wave_Sum_Lanes(lane, MIN(CD_WAVE_LANES, n))
  END FUNCTION lane_dot

  SUBROUTINE sort_by_key(key, idx)
    !! Stable ascending sort of key, carrying idx (insertion into a merge; m is a few thousand).
    REAL(wp), INTENT(INOUT) :: key(:)
    INTEGER, INTENT(INOUT) :: idx(:)
    REAL(wp), ALLOCATABLE :: kt(:)
    INTEGER, ALLOCATABLE :: it(:)
    INTEGER :: n, width, lo, mid, hi, i, j, k
    n = SIZE(key)
    IF (n < 2) RETURN
    ALLOCATE (kt(n), it(n))
    width = 1
    DO WHILE (width < n)
      DO lo = 1, n, 2*width
        mid = MIN(lo + width - 1, n)
        hi = MIN(lo + 2*width - 1, n)
        i = lo
        j = mid + 1
        DO k = lo, hi
          IF (i <= mid .AND. (j > hi .OR. key(MIN(i, n)) <= key(MIN(j, n)))) THEN
            kt(k) = key(i)
            it(k) = idx(i)
            i = i + 1
          ELSE
            kt(k) = key(j)
            it(k) = idx(j)
            j = j + 1
          END IF
        END DO
      END DO
      key = kt
      idx = it
      width = 2*width
    END DO
  END SUBROUTINE sort_by_key

END MODULE CableDyn_WaveNodewise
