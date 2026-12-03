! File: tests/test_provenance.f90
! SPDX-License-Identifier: Apache-2.0
! Copyright (c) 2026 Jae Hoon Seo, SMI Lab, Inha University
PROGRAM test_provenance
  !! The provenance record (CableDyn_Provenance):
  !!   * the component fingerprint is FNV-1a 64-bit over the bytes as stored: the empty input
  !!     gives the offset basis cbf29ce484222325, the bytes "abcd" fc179f83ee0724dd and the
  !!     single-precision values 1, -2.5, 3.25 01970969efc013e8 (reference values of the
  !!     algorithm, computed independently);
  !!   * the record is written with null for what is unknown, a seed as written (a number or a
  !!     string), the line entries, and replaced in one step: a second write leaves the new
  !!     status and no temporary file.
  USE CableDyn_Precision, ONLY: wp
  USE CableDyn_Provenance
  USE, INTRINSIC :: ISO_FORTRAN_ENV, ONLY: INT8, INT32, REAL32
  IMPLICIT NONE

  TYPE(CD_Fingerprint) :: h
  TYPE(CD_Prov) :: p
  INTEGER :: nfail, es, u, ios, nbytes
  CHARACTER(256) :: em
  CHARACTER(:), ALLOCATABLE :: text
  LOGICAL :: there
  CHARACTER(*), PARAMETER :: PATH = 'provenance_test.CD.provenance.json'

  nfail = 0
  CALL CD_Fingerprint_Init(h)
  CALL require(CD_Fingerprint_Hex(h) == 'cbf29ce484222325', 'FNV-1a offset basis')
  CALL CD_Fingerprint_Add(h, TRANSFER([97_INT8, 98_INT8, 99_INT8, 100_INT8], [0.0_REAL32]))
  CALL require(CD_Fingerprint_Hex(h) == 'fc179f83ee0724dd', 'FNV-1a of "abcd": '//CD_Fingerprint_Hex(h))
  CALL CD_Fingerprint_Init(h)
  CALL CD_Fingerprint_Add(h, [1.0_REAL32, -2.5_REAL32, 3.25_REAL32])
  CALL require(CD_Fingerprint_Hex(h) == '01970969efc013e8', 'FNV-1a of three singles: '//CD_Fingerprint_Hex(h))

  p%cabledyn_version = '9.9.9'
  p%host = 'openfast'
  p%route = 'seastate_grid'
  p%has_wave_mod = .TRUE.
  p%wave_mod = 2
  p%has_seed = .TRUE.
  p%seed = ['123456789', 'RANLUX   ']
  p%has_dir = .TRUE.
  p%dir = 30.0_wp
  p%fingerprint = '0123456789abcdef'
  p%has_grid = .TRUE.
  p%nx = 37
  p%ny = 2
  p%nz = 11
  p%grid_check = 'warn'
  p%has_wave_dt = .TRUE.
  p%wave_dt = REAL(0.2_REAL32, wp)          ! SeaState's single-precision wave step
  ALLOCATE (p%lines(2))
  p%lines(1)%id = 1
  p%lines(1)%n_nodes = 51
  p%lines(1)%has_oog = .TRUE.
  p%lines(1)%oog_n_nodes_max = 49
  p%lines(1)%oog_deepest = [-735.5_wp, 0.0_wp, -200.0_wp]
  p%lines(1)%oog_shallowest = [-77.5_wp, 0.0_wp, -41.9_wp]
  p%lines(1)%has_wvr = .TRUE.
  p%lines(1)%wvr = 0.375_wp
  p%lines(1)%flags = [CHARACTER(64) :: 'grid_coarse_across_waves']
  p%lines(2)%id = 4
  ALLOCATE (p%lines(2)%flags(0))
  CALL CD_Prov_Write(p, PATH, 'init', es, em)
  CALL require(es == 0, 'the first write: '//TRIM(em))
  CALL CD_Prov_Write(p, PATH, 'complete', es, em)
  CALL require(es == 0, 'the second write: '//TRIM(em))
  INQUIRE (FILE=PATH//'.tmp', EXIST=there)
  CALL require(.NOT. there, 'no temporary file is left')
  OPEN (NEWUNIT=u, FILE=PATH, ACCESS='STREAM', FORM='UNFORMATTED', ACTION='READ', IOSTAT=ios)
  CALL require(ios == 0, 'the record opens')
  IF (ios == 0) THEN
    INQUIRE (UNIT=u, SIZE=nbytes)
    ALLOCATE (CHARACTER(MAX(nbytes, 1)) :: text)
    READ (u, IOSTAT=ios) text
    CALL require(ios == 0, 'the record reads')
    CLOSE (u)
    CALL has('"schema": "cabledyn.provenance/1"')
    CALL has('"cabledyn_version": "9.9.9"')
    CALL has('"host_version": null')
    CALL has('"wave_seed": [123456789, "RANLUX"]')
    CALL has('"wave_hs": null')
    CALL has('"wave_dir_deg": 3.0000000000000000E+001')
    CALL has('"component_fingerprint": "0123456789abcdef"')
    CALL has('"nx": 37, "ny": 2, "nz": 11')
    CALL has('"wave_grid_check": "warn"')
    CALL has('"id": 1, "n_nodes": 51')
    CALL has('"n_nodes_max": 49')
    CALL has('"weighted_velocity_ratio_max": 3.7500000000000000E-001')
    CALL has('"resolution_flags": ["grid_coarse_across_waves"]')
    CALL has('"id": 4, "n_nodes": null')
    CALL has('"out_of_grid": null')
    CALL has('"resolution_flags": []')
    CALL has('"dropped_velocity_variance_max": null')
    CALL has('"restarted_from": null')
    CALL has('"wave_dt": 2.0E-001')
    CALL has('"status": "complete"')
  END IF
  ! a record that cannot replace its target (a directory of that name, made by CMake) fails
  ! and leaves no temporary file
  CALL CD_Prov_Write(p, 'blocked.json', 'init', es, em)
  CALL require(es /= 0, 'a failed replacement is reported')
  INQUIRE (FILE='blocked.json.tmp', EXIST=there)
  CALL require(.NOT. there, 'a failed replacement leaves no temporary file')
  OPEN (NEWUNIT=u, FILE=PATH, STATUS='OLD', IOSTAT=ios)
  IF (ios == 0) CLOSE (u, STATUS='DELETE')

  IF (nfail > 0) THEN
    WRITE (*, '(A,I0,A)') 'FAIL: ', nfail, ' assertion(s) failed'
    ERROR STOP 1
  END IF
  WRITE (*, '(A)') 'PASS: provenance record (FNV-1a fingerprint, nulls, seeds, lines, atomic rewrite)'

CONTAINS

  SUBROUTINE require(ok, what)
    LOGICAL, INTENT(IN) :: ok
    CHARACTER(*), INTENT(IN) :: what
    IF (.NOT. ok) THEN
      nfail = nfail + 1
      WRITE (*, '(A)') 'FAIL: '//what
    END IF
  END SUBROUTINE require

  SUBROUTINE has(s)
    CHARACTER(*), INTENT(IN) :: s
    CALL require(INDEX(text, s) > 0, 'the record holds '//s)
  END SUBROUTINE has

END PROGRAM test_provenance
