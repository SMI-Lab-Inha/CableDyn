! File: src/CableDyn_Provenance.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
MODULE CableDyn_Provenance
  !! The provenance sidecar <root>.CD.provenance.json (schema "cabledyn.provenance/1"): a
  !! machine-readable record of the run that produced a CableDyn output -- the host, the wave
  !! route and the sea it took, the SeaState grid on the grid route, and per line the guard's
  !! out-of-grid and resolution findings and the variances the node-wise route dropped -- for a
  !! downstream tool (a cross-section analysis) to judge whether the line results it reads are
  !! fit for use. It is written at initialisation (status "init") and rewritten at the end of
  !! the run (status "complete"), each time to a temporary file that then replaces the record,
  !! so a reader never sees half a file. A value CableDyn does not know is null, never guessed.
  !!
  !! The sea's component fingerprint identifies the sea exactly without its seed: FNV-1a 64-bit
  !! over the bytes of the host's components as stored (CD_Fingerprint_*), so two runs on the
  !! same sea carry the same fingerprint.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_PathIO, ONLY: CD_Open_Write, CD_Path_Replace
  USE, INTRINSIC :: ISO_FORTRAN_ENV, ONLY: INT8, INT64, REAL32
  IMPLICIT NONE
  PRIVATE

  PUBLIC :: CD_ProvLine, CD_Prov, CD_Prov_Write, CD_Fingerprint, CD_Fingerprint_Init, CD_Fingerprint_Add, &
            CD_Fingerprint_Hex

  CHARACTER(*), PARAMETER, PUBLIC :: CD_PROV_SCHEMA = 'cabledyn.provenance/1'

  !> per line; a negative count, an empty string or has_* = .FALSE. writes null
  TYPE :: CD_ProvLine
    INTEGER :: id = 0
    INTEGER :: n_nodes = 0
    LOGICAL :: has_oog = .FALSE.                     !< the guard found nodes of the line outside the grid
    INTEGER :: oog_n_nodes_max = 0
    REAL(wp) :: oog_first_time = 0.0_wp
    REAL(wp) :: oog_deepest(3) = 0.0_wp, oog_shallowest(3) = 0.0_wp
    LOGICAL :: has_wvr = .FALSE.                     !< the weighted velocity ratio is known (wave components)
    REAL(wp) :: wvr = 0.0_wp                          !< rms wave velocity at the shallowest outside node / surface
    CHARACTER(64), ALLOCATABLE :: flags(:)            !< resolution flags of the line
    LOGICAL :: has_drop = .FALSE.                    !< node-wise route: the dropped variances
    REAL(wp) :: drop_v_max = 0.0_wp, drop_a_max = 0.0_wp
  END TYPE CD_ProvLine

  TYPE :: CD_Prov
    CHARACTER(32) :: cabledyn_version = ''
    CHARACTER(16) :: host = ''                        !< openfast | fast.farm | standalone | capi
    CHARACTER(64) :: host_version = ''
    CHARACTER(24) :: route = 'none'                   !< seastate_grid | seastate_spectral | deck | none
    LOGICAL :: has_wave_mod = .FALSE.
    INTEGER :: wave_mod = 0
    LOGICAL :: has_seed = .FALSE.
    CHARACTER(32) :: seed(2) = ''
    LOGICAL :: has_hs = .FALSE., has_tp = .FALSE., has_dir = .FALSE., has_dir_mod = .FALSE.
    REAL(wp) :: hs = 0.0_wp, tp = 0.0_wp, dir = 0.0_wp
    INTEGER :: dir_mod = 0
    LOGICAL :: has_ncomp = .FALSE., has_wave_dt = .FALSE., has_wave_tmax = .FALSE., has_depth = .FALSE.
    INTEGER :: ncomp = 0
    REAL(wp) :: wave_dt = 0.0_wp, wave_tmax = 0.0_wp, depth = 0.0_wp
    LOGICAL :: has_tol = .FALSE.
    REAL(wp) :: tol = 0.0_wp
    CHARACTER(1024) :: source_file = ''
    CHARACTER(16) :: fingerprint = ''
    LOGICAL :: has_grid = .FALSE.
    INTEGER :: nx = 0, ny = 0, nz = 0
    REAL(wp) :: x_half_width = 0.0_wp, y_half_width = 0.0_wp, z_depth = 0.0_wp
    CHARACTER(8) :: grid_check = 'error'
    LOGICAL :: has_restart = .FALSE.                  !< the run was restarted from a checkpoint
    REAL(wp) :: restarted_from = 0.0_wp               !< at this time (s)
    TYPE(CD_ProvLine), ALLOCATABLE :: lines(:)
  END TYPE CD_Prov

  !> FNV-1a 64-bit as four 16-bit limbs, least significant first (exact integer arithmetic)
  TYPE :: CD_Fingerprint
    INTEGER(INT64) :: limb(4) = [INT(Z'2325', INT64), INT(Z'8422', INT64), INT(Z'9CE4', INT64), INT(Z'CBF2', INT64)]
    LOGICAL :: used = .FALSE.
  END TYPE CD_Fingerprint

CONTAINS

  PURE SUBROUTINE CD_Fingerprint_Init(h)
    TYPE(CD_Fingerprint), INTENT(OUT) :: h
    h%limb = [INT(Z'2325', INT64), INT(Z'8422', INT64), INT(Z'9CE4', INT64), INT(Z'CBF2', INT64)]
    h%used = .FALSE.
  END SUBROUTINE CD_Fingerprint_Init

  PURE SUBROUTINE CD_Fingerprint_Add(h, x)
    !! Hash the bytes of the single-precision values x, in array element order, each value's
    !! bytes as stored (little-endian IEEE on x86-64 and arm64): for every byte b,
    !! h = (h XOR b) * 1099511628211 mod 2^64.
    TYPE(CD_Fingerprint), INTENT(INOUT) :: h
    REAL(REAL32), INTENT(IN) :: x(:)
    INTEGER(INT8), ALLOCATABLE :: bytes(:)
    INTEGER :: i
    IF (SIZE(x) == 0) RETURN
    bytes = TRANSFER(x, [0_INT8])
    DO i = 1, SIZE(bytes)
      h%limb(1) = IEOR(h%limb(1), IAND(INT(bytes(i), INT64), 255_INT64))
      CALL times_prime(h%limb)
    END DO
    h%used = .TRUE.
  END SUBROUTINE CD_Fingerprint_Add

  PURE FUNCTION CD_Fingerprint_Hex(h) RESULT(s)
    !! The hash as 16 lower-case hexadecimal digits.
    TYPE(CD_Fingerprint), INTENT(IN) :: h
    CHARACTER(16) :: s
    CHARACTER(16), PARAMETER :: HEX = '0123456789abcdef'
    INTEGER :: k, d, j
    INTEGER(INT64) :: v
    DO k = 1, 4
      v = h%limb(5 - k)
      DO j = 1, 4
        d = INT(IAND(ISHFT(v, -4*(4 - j)), 15_INT64))
        s(4*(k - 1) + j:4*(k - 1) + j) = HEX(d + 1:d + 1)
      END DO
    END DO
  END FUNCTION CD_Fingerprint_Hex

  PURE SUBROUTINE times_prime(a)
    !! a = a * 0x100000001b3 mod 2^64 on 16-bit limbs (the prime's limbs: 0x01b3, 0, 0x0100, 0)
    INTEGER(INT64), INTENT(INOUT) :: a(4)
    INTEGER(INT64) :: r(4), carry
    INTEGER :: k
    r(1) = a(1)*435_INT64
    r(2) = a(2)*435_INT64
    r(3) = a(3)*435_INT64 + a(1)*256_INT64
    r(4) = a(4)*435_INT64 + a(2)*256_INT64
    carry = 0_INT64
    DO k = 1, 4
      r(k) = r(k) + carry
      carry = ISHFT(r(k), -16)
      r(k) = IAND(r(k), 65535_INT64)
    END DO
    a = r
  END SUBROUTINE times_prime

  SUBROUTINE CD_Prov_Write(prov, path, status, ErrStat, ErrMsg)
    !! Write the record with `status` ("init" or "complete") to path: to path//'.tmp' first,
    !! which then replaces path. ErrStat /= 0 when either step fails (the run goes on; the
    !! caller reports it).
    TYPE(CD_Prov), INTENT(IN) :: prov
    CHARACTER(*), INTENT(IN) :: path, status
    INTEGER, INTENT(OUT) :: ErrStat
    CHARACTER(*), INTENT(OUT) :: ErrMsg
    INTEGER :: un, ios, i, k
    CHARACTER(:), ALLOCATABLE :: tmp
    LOGICAL :: replaced
    CHARACTER(*), PARAMETER :: I2 = '  ', I4 = '    ', I6 = '      ', I8 = '        '

    ErrStat = 0
    ErrMsg = ''
    tmp = TRIM(path)//'.tmp'
    CALL CD_Open_Write(un, tmp, ios)
    IF (ios /= 0) THEN
      ErrStat = 1
      ErrMsg = 'could not write the provenance record '//tmp
      RETURN
    END IF
    WRITE (un, '(A)') '{'
    WRITE (un, '(A)') I2//'"schema": '//js(CD_PROV_SCHEMA)//','
    WRITE (un, '(A)') I2//'"cabledyn_version": '//js(prov%cabledyn_version)//','
    WRITE (un, '(A)') I2//'"host": '//js(prov%host)//','
    WRITE (un, '(A)') I2//'"host_version": '//js(prov%host_version)//','
    WRITE (un, '(A)') I2//'"waves": {'
    WRITE (un, '(A)') I4//'"route": '//js(prov%route)//','
    WRITE (un, '(A)') I4//'"wave_mod": '//ji(prov%wave_mod, prov%has_wave_mod)//','
    IF (prov%has_seed) THEN
      WRITE (un, '(A)') I4//'"wave_seed": ['//seed_value(prov%seed(1))//', '//seed_value(prov%seed(2))//'],'
    ELSE
      WRITE (un, '(A)') I4//'"wave_seed": null,'
    END IF
    WRITE (un, '(A)') I4//'"wave_hs": '//jr(prov%hs, prov%has_hs)//','
    WRITE (un, '(A)') I4//'"wave_tp": '//jr(prov%tp, prov%has_tp)//','
    WRITE (un, '(A)') I4//'"wave_dir_deg": '//jr(prov%dir, prov%has_dir)//','
    WRITE (un, '(A)') I4//'"wave_dir_mod": '//ji(prov%dir_mod, prov%has_dir_mod)//','
    WRITE (un, '(A)') I4//'"n_components": '//ji(prov%ncomp, prov%has_ncomp)//','
    WRITE (un, '(A)') I4//'"component_fingerprint": '//js(prov%fingerprint)//','
    WRITE (un, '(A)') I4//'"wave_dt": '//jr_single(prov%wave_dt, prov%has_wave_dt)//','
    WRITE (un, '(A)') I4//'"wave_tmax": '//jr_single(prov%wave_tmax, prov%has_wave_tmax)//','
    WRITE (un, '(A)') I4//'"effective_water_depth": '//jr(prov%depth, prov%has_depth)//','
    WRITE (un, '(A)') I4//'"wave_kin_tol": '//jr(prov%tol, prov%has_tol)//','
    WRITE (un, '(A)') I4//'"source_file": '//js(prov%source_file)
    WRITE (un, '(A)') I2//'},'
    IF (prov%has_grid) THEN
      WRITE (un, '(A)') I2//'"grid": {'
      WRITE (un, '(A)') I4//'"nx": '//ji(prov%nx, .TRUE.)//', "ny": '//ji(prov%ny, .TRUE.)//', "nz": '// &
        ji(prov%nz, .TRUE.)//','
      WRITE (un, '(A)') I4//'"x_half_width": '//jr(prov%x_half_width, .TRUE.)//', "y_half_width": '// &
        jr(prov%y_half_width, .TRUE.)//', "z_depth": '//jr(prov%z_depth, .TRUE.)//','
      WRITE (un, '(A)') I4//'"wave_grid_check": '//js(prov%grid_check)
      WRITE (un, '(A)') I2//'},'
    ELSE
      WRITE (un, '(A)') I2//'"grid": null,'
    END IF
    WRITE (un, '(A)') I2//'"lines": ['
    IF (ALLOCATED(prov%lines)) THEN
      DO i = 1, SIZE(prov%lines)
        ASSOCIATE (ln => prov%lines(i))
          WRITE (un, '(A)') I4//'{'
          WRITE (un, '(A)') I6//'"id": '//ji(ln%id, .TRUE.)//', "n_nodes": '//ji(ln%n_nodes, ln%n_nodes > 0)//','
          IF (ln%has_oog) THEN
            WRITE (un, '(A)') I6//'"out_of_grid": {'
            WRITE (un, '(A)') I8//'"n_nodes_max": '//ji(ln%oog_n_nodes_max, .TRUE.)//', "first_time": '// &
              jr(ln%oog_first_time, .TRUE.)//','
            WRITE (un, '(A)') I8//'"deepest_xyz": '//jvec(ln%oog_deepest)//', "shallowest_xyz": '// &
              jvec(ln%oog_shallowest)//','
            WRITE (un, '(A)') I8//'"weighted_velocity_ratio_max": '//jr(ln%wvr, ln%has_wvr)
            WRITE (un, '(A)') I6//'},'
          ELSE
            WRITE (un, '(A)') I6//'"out_of_grid": null,'
          END IF
          IF (ALLOCATED(ln%flags)) THEN
            IF (SIZE(ln%flags) > 0) THEN
              WRITE (un, '(A)', ADVANCE='NO') I6//'"resolution_flags": ['
              DO k = 1, SIZE(ln%flags)
                IF (k > 1) WRITE (un, '(A)', ADVANCE='NO') ', '
                WRITE (un, '(A)', ADVANCE='NO') js(ln%flags(k))
              END DO
              WRITE (un, '(A)') '],'
            ELSE
              WRITE (un, '(A)') I6//'"resolution_flags": [],'
            END IF
          ELSE
            WRITE (un, '(A)') I6//'"resolution_flags": [],'
          END IF
          WRITE (un, '(A)') I6//'"dropped_velocity_variance_max": '//jr(ln%drop_v_max, ln%has_drop)//','
          WRITE (un, '(A)') I6//'"dropped_acceleration_variance_max": '//jr(ln%drop_a_max, ln%has_drop)
          IF (i < SIZE(prov%lines)) THEN
            WRITE (un, '(A)') I4//'},'
          ELSE
            WRITE (un, '(A)') I4//'}'
          END IF
        END ASSOCIATE
      END DO
    END IF
    WRITE (un, '(A)') I2//'],'
    WRITE (un, '(A)') I2//'"restarted_from": '//jr(prov%restarted_from, prov%has_restart)//','
    WRITE (un, '(A)') I2//'"status": '//js(status)
    WRITE (un, '(A)') '}'
    CLOSE (un, IOSTAT=ios)
    replaced = .FALSE.
    IF (ios == 0) replaced = CD_Path_Replace(tmp, TRIM(path))
    IF (.NOT. replaced) THEN
      ErrStat = 1
      ErrMsg = 'could not replace the provenance record '//TRIM(path)
    END IF
  END SUBROUTINE CD_Prov_Write

  ! ---------------------------------------------------------------------------------------------

  FUNCTION js(s) RESULT(o)
    !! A JSON string, or null for an empty one; backslash, quote and control characters escaped.
    CHARACTER(*), INTENT(IN) :: s
    CHARACTER(:), ALLOCATABLE :: o
    INTEGER :: i, c
    CHARACTER(6) :: u
    IF (LEN_TRIM(s) == 0) THEN
      o = 'null'
      RETURN
    END IF
    o = '"'
    DO i = 1, LEN_TRIM(s)
      c = IACHAR(s(i:i))
      IF (s(i:i) == '"' .OR. s(i:i) == '\') THEN
        o = o//'\'//s(i:i)
      ELSE IF (c < 32) THEN
        WRITE (u, '(A,Z4.4)') '\u', c
        o = o//u
      ELSE
        o = o//s(i:i)
      END IF
    END DO
    o = o//'"'
  END FUNCTION js

  FUNCTION seed_value(s) RESULT(o)
    !! A wave seed as written: a JSON number when it is an integer, else a string.
    CHARACTER(*), INTENT(IN) :: s
    CHARACTER(:), ALLOCATABLE :: o
    CHARACTER(:), ALLOCATABLE :: t
    INTEGER :: k
    t = TRIM(ADJUSTL(s))
    k = 1
    IF (LEN(t) > 0) THEN
      IF (t(1:1) == '+' .OR. t(1:1) == '-') k = 2
    END IF
    IF (LEN(t) >= k) THEN
      IF (VERIFY(t(k:), '0123456789') == 0) THEN
        o = t
        IF (o(1:1) == '+') o = o(2:)
        RETURN
      END IF
    END IF
    o = js(t)
  END FUNCTION seed_value

  FUNCTION ji(v, has) RESULT(o)
    INTEGER, INTENT(IN) :: v
    LOGICAL, INTENT(IN) :: has
    CHARACTER(:), ALLOCATABLE :: o
    CHARACTER(24) :: b
    IF (.NOT. has) THEN
      o = 'null'
      RETURN
    END IF
    WRITE (b, '(I0)') v
    o = TRIM(b)
  END FUNCTION ji

  FUNCTION jr(v, has) RESULT(o)
    !! A JSON number with 17 significant digits (the value round-trips), or null.
    REAL(wp), INTENT(IN) :: v
    LOGICAL, INTENT(IN) :: has
    CHARACTER(:), ALLOCATABLE :: o
    CHARACTER(32) :: b
    IF (.NOT. has .OR. .NOT. (ABS(v) <= HUGE(v))) THEN
      o = 'null'
      RETURN
    END IF
    WRITE (b, '(ES24.16E3)') v
    o = TRIM(ADJUSTL(b))
  END FUNCTION jr

  FUNCTION jr_single(v, has) RESULT(o)
    !! A value SeaState holds in single precision (its wave step) as the shortest number that
    !! reads back to the same single-precision value (0.2, not 0.200000003), or null.
    REAL(wp), INTENT(IN) :: v
    LOGICAL, INTENT(IN) :: has
    CHARACTER(:), ALLOCATABLE :: o
    CHARACTER(32) :: b
    CHARACTER(16) :: fmt
    REAL(REAL32) :: s, back
    INTEGER :: d, ios
    IF (.NOT. has .OR. .NOT. (ABS(v) <= REAL(HUGE(s), wp))) THEN
      o = 'null'
      RETURN
    END IF
    s = REAL(v, REAL32)
    DO d = 1, 9
      WRITE (fmt, '(A,I0,A)') '(ES30.', d, 'E3)'
      WRITE (b, fmt) s
      READ (b, *, IOSTAT=ios) back
      IF (ios == 0 .AND. .NOT. (ABS(back - s) > 0.0_REAL32)) EXIT
    END DO
    o = TRIM(ADJUSTL(b))
  END FUNCTION jr_single

  FUNCTION jvec(v) RESULT(o)
    REAL(wp), INTENT(IN) :: v(3)
    CHARACTER(:), ALLOCATABLE :: o
    o = '['//jr(v(1), .TRUE.)//', '//jr(v(2), .TRUE.)//', '//jr(v(3), .TRUE.)//']'
  END FUNCTION jvec

END MODULE CableDyn_Provenance
