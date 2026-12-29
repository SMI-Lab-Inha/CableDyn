! File: src/openfast/CableDyn_WaveKin_Check.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM CableDyn_WaveKin_Check
   !! Vertex check of the node-wise wave kinematics (WaterKin SEASTATE_SPECTRAL) against SeaState's
   !! own grid, with no coupled run: SeaState is initialised from an input file, the node-wise field
   !! is built from its components exactly as the CableDyn OpenFAST module builds it
   !! (CD_NWK_From_WaveField), and at every grid vertex in the water (a stride of them on large
   !! grids) and a set of wave steps the velocity, acceleration, dynamic pressure and free-surface
   !! elevation are compared with the stored grid. With wave stretching (WaveStMod 1 to 3) the
   !! stretched values are compared with SeaState's own sampler (WaveField_GetNodeWaveKin) at
   !! points above or beside the vertices where the sampler reads grid levels only.
   !! At points below the seabed, where a grounded line rests in the seabed springs, both routes
   !! must give the values at the seabed: SeaState's sampler is asked there as the module asks it
   !! (CD_WaveField_Sample_Point), since it returns no kinematics below its water depth.
   !!
   !!    cabledyn_wavekin_check <SeaState input> [WtrDpth] [PtfmLocationX PtfmLocationY] [WaveTimeShift]
   !!
   !! A PtfmLocation pair applies FAST.Farm's Mod_WaveField = 2 phase shift. A WaveTimeShift (s)
   !! moves the times at which SeaState's sampler is asked, the elevation included; the stored grid
   !! is not shifted. The program prints, per
   !! quantity, the largest difference relative to the largest grid magnitude, and stops with a
   !! nonzero code when one exceeds TOL (single-precision FFT round-off of the grid).
   USE NWTC_Library
   USE SeaState
   USE SeaState_Types
   USE SeaSt_WaveField, ONLY: WaveField_GetNodeWaveKin
   USE GridInterp_Types, ONLY: GridInterp_MiscVarType
   USE CableDyn_Precision, ONLY: wp
   USE CableDyn_WaveNodewise, ONLY: CD_NWK_Field, CD_NWK_Locate_Step, CD_NWK_Set_Step, CD_NWK_Eval, CD_NWK_NQ
   USE CableDyn, ONLY: CD_NWK_From_WaveField, CD_WaveField_Sample_Point
   IMPLICIT NONE

   REAL(wp), PARAMETER :: TOL = 1.0E-5_wp
   REAL(wp), PARAMETER :: PEN(5) = [0.0_wp, 1.0E-7_wp, 1.0E-4_wp, 0.02_wp, 5.0_wp] !< depths below the seabed (m)
   TYPE(SeaSt_InitInputType)       :: InitInp
   TYPE(SeaSt_InputType)           :: u
   TYPE(SeaSt_ParameterType)       :: p
   TYPE(SeaSt_ContinuousStateType) :: x
   TYPE(SeaSt_DiscreteStateType)   :: xd
   TYPE(SeaSt_ConstraintStateType) :: z
   TYPE(SeaSt_OtherStateType)      :: other
   TYPE(SeaSt_OutputType)          :: y
   TYPE(SeaSt_MiscVarType)         :: m
   TYPE(SeaSt_InitOutputType)      :: InitOut
   TYPE(CD_NWK_Field)              :: f
   TYPE(GridInterp_MiscVarType)    :: gm
   REAL(DbKi)                      :: interval, t_sim
   INTEGER(IntKi)                  :: ErrStat, nx, ny, nz, nt, i, j, k, it, nsel, steps(8), st, ix, iy, q
   CHARACTER(ErrMsgLen)            :: ErrMsg
   CHARACTER(1024)                 :: arg
   REAL(wp)                        :: val(CD_NWK_NQ, 2), der(CD_NWK_NQ, 2), xv, yv, zv, h, dz, gmax(4), dmax(4)
   REAL(wp)                        :: smax(4), sdmax(4), zp, zlev, zeta, vb(CD_NWK_NQ, 2), s, t_mid
   REAL(SiKi)                      :: z1, z2, zt, pd, fv(3), fa(3), fam(3)
   INTEGER(IntKi)                  :: inwater, stride(2), stmod
   LOGICAL                         :: fail

   CALL NWTC_Init()
   IF (COMMAND_ARGUMENT_COUNT() < 1) THEN
      WRITE (*, '(A)') 'usage: cabledyn_wavekin_check <SeaState input> [WtrDpth] [PtfmLocationX PtfmLocationY] '// &
         '[WaveTimeShift]'
      STOP 2
   END IF
   CALL GET_COMMAND_ARGUMENT(1, InitInp%InputFile)
   InitInp%defWtrDpth = 200.0_ReKi
   IF (COMMAND_ARGUMENT_COUNT() >= 2) THEN
      CALL GET_COMMAND_ARGUMENT(2, arg)
      READ (arg, *) InitInp%defWtrDpth
   END IF
   InitInp%WaveFieldMod = 0
   InitInp%PtfmLocationX = 0.0_ReKi
   InitInp%PtfmLocationY = 0.0_ReKi
   IF (COMMAND_ARGUMENT_COUNT() >= 4) THEN
      CALL GET_COMMAND_ARGUMENT(3, arg)
      READ (arg, *) InitInp%PtfmLocationX
      CALL GET_COMMAND_ARGUMENT(4, arg)
      READ (arg, *) InitInp%PtfmLocationY
      InitInp%WaveFieldMod = 2
   END IF
   InitInp%UseInputFile = .TRUE.
   InitInp%OutRootName = 'wavekin_check'
   InitInp%Gravity = 9.80665_ReKi
   InitInp%defWtrDens = 1025.0_ReKi
   InitInp%defMSL2SWL = 0.0_ReKi
   InitInp%TMax = 10.0_DbKi
   InitInp%WaveTimeShift = 0.0_DbKi
   IF (COMMAND_ARGUMENT_COUNT() >= 5) THEN
      CALL GET_COMMAND_ARGUMENT(5, arg)
      READ (arg, *) InitInp%WaveTimeShift
   END IF
   InitInp%HasIce = .FALSE.
   InitInp%hasCurrField = .FALSE.
   InitInp%MHK = 0
   interval = 0.025_DbKi
   CALL SeaSt_Init(InitInp, u, p, x, xd, z, other, y, m, interval, InitOut, ErrStat, ErrMsg)
   IF (ErrStat >= AbortErrLev) THEN
      WRITE (*, '(A)') 'FAIL: SeaState init: '//TRIM(ErrMsg)
      STOP 1
   END IF
   CALL CD_NWK_From_WaveField(p%WaveField, REAL(InitInp%Gravity, wp), 0.0_wp, f, ErrStat, ErrMsg)
   IF (ErrStat >= AbortErrLev) THEN
      WRITE (*, '(A)') 'FAIL: node-wise field: '//TRIM(ErrMsg)
      STOP 1
   END IF
   nt = p%WaveField%NStepWave
   nx = p%WaveField%VolGridParams%n(2)
   ny = p%WaveField%VolGridParams%n(3)
   nz = p%WaveField%VolGridParams%n(4)
   h = REAL(p%WaveField%EffWtrDpth, wp)
   dz = REAL(p%WaveField%VolGridParams%delta(4), wp)
   WRITE (*, '(A,I0,A,I0,A,I0,A,I0,A,I0,A,I0)') 'SeaState grid ', nx, ' x ', ny, ' x ', nz, ', ', nt, &
      ' wave steps, WaveStMod ', p%WaveField%WaveStMod, ', components ', f%m
   steps = [0, 1, 2, 7, nt/3, nt/2 + 1, nt - 2, nt - 1]
   ! the grid holds the kinematics unstretched: compare the field without stretching there
   stmod = f%stmod
   f%stmod = 0
   nsel = 8
   stride = [MAX(1, nx/12), MAX(1, ny/12)]
   gmax = 0.0_wp
   dmax = 0.0_wp
   DO it = 1, nsel
      st = steps(it)
      CALL CD_NWK_Set_Step(f, st)
      DO j = 1, ny, stride(2)
         yv = REAL(p%WaveField%VolGridParams%pZero(3) + (j - 1)*p%WaveField%VolGridParams%delta(3), wp)
         DO i = 1, nx, stride(1)
            xv = REAL(p%WaveField%VolGridParams%pZero(2) + (i - 1)*p%WaveField%VolGridParams%delta(2), wp)
            ! the elevation at the vertex
            CALL CD_NWK_Eval(f, xv, yv, 0.0_wp, f%m, val, der)
            CALL acc(4, val(7, 1), REAL(p%WaveField%WaveElev1(st, i, j), wp))
            DO k = 1, nz
               zv = REAL(p%WaveField%GridDepth, wp)*(SIN(REAL(k - 1, wp)*dz) - 1.0_wp)
               IF (zv < -h - 1.0E-6_wp*h .OR. zv > 0.0_wp) CYCLE
               CALL CD_NWK_Eval(f, xv, yv, MAX(zv, -h), f%m, val, der)
               DO q = 1, 3
                  CALL acc(1, val(q, 1), REAL(p%WaveField%WaveVel(st, i, j, k, q), wp))
                  CALL acc(2, val(q + 3, 1), REAL(p%WaveField%WaveAcc(st, i, j, k, q), wp))
               END DO
               CALL acc(3, val(8, 1), REAL(p%WaveField%WaveDynP(st, i, j, k), wp))
            END DO
         END DO
      END DO
   END DO
   f%stmod = stmod
   fail = .FALSE.
   CALL report('velocity', 1)
   CALL report('acceleration', 2)
   CALL report('dynamic pressure', 3)
   CALL report('elevation', 4)

   ! stretched values: against SeaState's sampler where it reads grid levels only (at a vertex in x
   ! and y, at a wave step, and at z = 0 above the still-water level for WaveStMod 1 and 2, at a
   ! Wheeler-mapped depth that is a grid level for WaveStMod 3)
   IF (p%WaveField%WaveStMod > 0) THEN
      smax = 0.0_wp
      sdmax = 0.0_wp
      DO it = 1, nsel
         ! the simulation time whose wave time is the wave step steps(it), and that step again
         t_sim = REAL(steps(it), DbKi)*REAL(f%dt, DbKi) - p%WaveField%WaveTimeShift
         CALL CD_NWK_Locate_Step(REAL(t_sim, wp), REAL(p%WaveField%WaveTimeShift, wp), f%dt, st, s, t_mid)
         CALL CD_NWK_Set_Step(f, st)
         DO iy = 1, ny, stride(2)
            yv = REAL(p%WaveField%VolGridParams%pZero(3) + (iy - 1)*p%WaveField%VolGridParams%delta(3), wp)
            DO ix = 1, nx, stride(1)
               xv = REAL(p%WaveField%VolGridParams%pZero(2) + (ix - 1)*p%WaveField%VolGridParams%delta(2), wp)
               zeta = REAL(p%WaveField%WaveElev1(st, ix, iy), wp)
               DO k = 1, 3
                  IF (p%WaveField%WaveStMod == 3) THEN
                     zlev = REAL(p%WaveField%GridDepth, wp)*(SIN(REAL(nz - k, wp)*dz) - 1.0_wp)
                     zp = (zlev + h)*(h + zeta)/h - h
                  ELSE
                     zp = 0.4_wp*REAL(k, wp)
                  END IF
                  CALL WaveField_GetNodeWaveKin(p%WaveField, gm, t_sim, &
                                                REAL([xv, yv, zp], ReKi), .TRUE., .FALSE., inwater, z1, z2, zt, pd, &
                                                fv, fa, fam, ErrStat, ErrMsg)
                  CALL CD_NWK_Eval(f, xv, yv, zp, f%m, val, der)
                  DO q = 1, 3
                     smax(1) = MAX(smax(1), ABS(REAL(fv(q), wp)))
                     sdmax(1) = MAX(sdmax(1), ABS(val(q, 1) - REAL(fv(q), wp)))
                     smax(2) = MAX(smax(2), ABS(REAL(fa(q), wp)))
                     sdmax(2) = MAX(sdmax(2), ABS(val(q + 3, 1) - REAL(fa(q), wp)))
                  END DO
                  smax(3) = MAX(smax(3), ABS(REAL(pd, wp)))
                  sdmax(3) = MAX(sdmax(3), ABS(val(8, 1) - REAL(pd, wp)))
               END DO
            END DO
         END DO
      END DO
      gmax(1:3) = smax(1:3)
      dmax(1:3) = sdmax(1:3)
      CALL report('stretched velocity', 1)
      CALL report('stretched acceleration', 2)
      CALL report('stretched pressure', 3)
   END IF
   ! a grounded node: a few penetrations into the seabed, from round-off to metres, at the vertices
   IF (REAL(p%WaveField%GridDepth, wp) >= h*(1.0_wp - 1.0E-6_wp)) THEN
      gmax = 0.0_wp
      dmax = 0.0_wp
      DO it = 1, nsel
         ! the simulation time whose wave time is the wave step steps(it), and that step again
         t_sim = REAL(steps(it), DbKi)*REAL(f%dt, DbKi) - p%WaveField%WaveTimeShift
         CALL CD_NWK_Locate_Step(REAL(t_sim, wp), REAL(p%WaveField%WaveTimeShift, wp), f%dt, st, s, t_mid)
         CALL CD_NWK_Set_Step(f, st)
         DO iy = 1, ny, stride(2)
            yv = REAL(p%WaveField%VolGridParams%pZero(3) + (iy - 1)*p%WaveField%VolGridParams%delta(3), wp)
            DO ix = 1, nx, stride(1)
               xv = REAL(p%WaveField%VolGridParams%pZero(2) + (ix - 1)*p%WaveField%VolGridParams%delta(2), wp)
               CALL CD_NWK_Eval(f, xv, yv, -h, f%m, vb, der)
               DO k = 1, SIZE(PEN)
                  zp = -h - PEN(k)
                  CALL WaveField_GetNodeWaveKin(p%WaveField, gm, t_sim, &
                                                CD_WaveField_Sample_Point(p%WaveField, [xv, yv, zp]), .TRUE., &
                                                .FALSE., inwater, z1, z2, zt, pd, fv, fa, fam, ErrStat, ErrMsg)
                  CALL CD_NWK_Eval(f, xv, yv, zp, f%m, val, der)
                  IF (ANY(ABS(val(:, 1) - vb(:, 1)) > 0.0_wp)) THEN
                     WRITE (*, '(A)') '  the node-wise value below the seabed is not the one at the seabed'
                     fail = .TRUE.
                  END IF
                  DO q = 1, 3
                     CALL acc(1, REAL(fv(q), wp), val(q, 1))
                     CALL acc(2, REAL(fa(q), wp), val(q + 3, 1))
                  END DO
                  CALL acc(3, REAL(pd, wp), val(8, 1))
                  CALL acc(4, REAL(zt, wp), val(7, 1))
               END DO
            END DO
         END DO
      END DO
      CALL report('seabed velocity', 1)
      CALL report('seabed acceleration', 2)
      CALL report('seabed pressure', 3)
      CALL report('elevation there', 4)
   END IF
   IF (fail) THEN
      WRITE (*, '(A)') 'FAIL: the node-wise kinematics differ from the SeaState grid beyond the tolerance'
      STOP 1
   END IF
   WRITE (*, '(A)') 'PASS: the node-wise kinematics equal the SeaState grid at its vertices and wave steps'

CONTAINS

   SUBROUTINE acc(kq, a, b)
      INTEGER(IntKi), INTENT(IN) :: kq
      REAL(wp), INTENT(IN) :: a, b
      gmax(kq) = MAX(gmax(kq), ABS(b))
      dmax(kq) = MAX(dmax(kq), ABS(a - b))
   END SUBROUTINE acc

   SUBROUTINE report(name, kq)
      CHARACTER(*), INTENT(IN) :: name
      INTEGER(IntKi), INTENT(IN) :: kq
      REAL(wp) :: r
      r = 0.0_wp
      IF (gmax(kq) > 0.0_wp) r = dmax(kq)/gmax(kq)
      WRITE (*, '(2X,A,T28,A,ES10.3,A,ES10.3,A,ES10.3)') name, 'max |grid| ', gmax(kq), '  max |diff| ', dmax(kq), &
         '  relative ', r
      IF (r > TOL) fail = .TRUE.
   END SUBROUTINE report

END PROGRAM CableDyn_WaveKin_Check
