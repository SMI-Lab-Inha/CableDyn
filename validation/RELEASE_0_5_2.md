<!-- SPDX-License-Identifier: Apache-2.0 -->

# CableDyn v0.5.2 release record

This record lists what was built and tested for the v0.5.2 release: the source commit,
toolchains, dependency pins, test results and asset hashes. Case definitions and pass criteria
are in [`VALIDATION.md`](../VALIDATION.md). The release moves the OpenFAST integration from
v5.0.0 to v5.0.1; the reference LAPACK is that of [v0.5.1](RELEASE_0_5_1.md).

## Source and pins

| Item | Value |
| --- | --- |
| CableDyn | `0.5.2` (2026-12-29), C ABI 1, minor extension 4 |
| Source | The release tree (`release/0.5.2`): v0.5.1 with #204 to #206, of which #205 (Chaplin's drag amplification held at the end of its data) and #206 (OpenFAST v5.0.1) change the solver or the OpenFAST module, the version (`5057e32`) and the experiment records of the release (`007de50`). The Windows assets and the PyPI preflight distributions were built from `5057e32`, which has the same solver, driver, OpenFAST-module and Python-package sources as the release tree. This record is added afterwards |
| OpenFAST base | `190ed7ec464f341c7a66861480610b356e96aa9f` (v5.0.1); the 23 patches of [`integration/openfast/patches`](../integration/openfast/patches), regenerated for v5.0.1, applied to a clean checkout |
| OpenFAST r-test | `63be288b3a252c86fe7340459151a8f34864e17f` |
| Reference LAPACK/BLAS | 3.12.1, release-tag archive with SHA-256 `2ca6407a001a474d4d4d35f3a61550156050c48016d949f0da0529c0aa052422`, built with IFX for x86-64-v3 (`/fp:precise /arch:CORE-AVX2`) |

## Toolchains

| Item | Version |
| --- | --- |
| GNU Fortran (test builds) | conda-forge GCC 16.2.0, with OpenBLAS and LAPACK from the conda environment |
| Intel Fortran (Windows release) | IFX 2025.3.2, `/fp:precise /arch:CORE-AVX2 /Qfma-`, `/Qauto` |
| OpenFAST configuration of the release `openfast.exe` | Visual Studio `Double_Release\|x64` (double precision) |
| Microsoft C/C++ | Visual Studio 2022 (release workflow) |
| Python wheels | scikit-build-core; cibuildwheel (Linux `manylinux_2_28`, macOS arm64); IFX static build on Windows (`release/build_windows_wheel.ps1`) |

## Test results

| Gate | Result |
| --- | --- |
| GNU Release CTest, including the slow tier (Windows, local, fresh build directory, OpenBLAS Prescott kernel) | 439 of 440 before the experiment rerun; the one failure is `validation_records`, which needs provenance records that name the release, and it passes on the release tree. 0 compiler warnings |
| GNU Debug CTest (`-fcheck=all`), including the slow tier (Windows, local, fresh build directory, Prescott kernel) | 439 of 440, with the same `validation_records` row, which passes on the release tree; 0 compiler warnings |
| Fortran fast tier on two OpenBLAS kernels, on #206 | 422 of 422 on each (default kernel and Prescott) |
| Release metadata, release-tree audit, pre-commit | passed (CableDyn v0.5.2, 2026-12-29) |
| Experimental comparisons ([`experiments`](experiments/README.md)) | Holcombe (12 cases) and Bergdahl (30 primary and 8 refinement cases) rerun with a GNU Release build of the release sources (`cabledyn.exe` SHA-256 `8558ea2b7d808010740074ec0c6e1826aa0fd9aabc42061cb4df1887c224e1cd`). Both reproduce their summaries, metrics, refinement figures and the hashed Holcombe static profiles. The Bergdahl waveform comparison was not rerun; its files and metrics are those of v0.3.0, as `provenance.json` states |
| Bodies suite (102 metrics) | 102 of 102 pass with the same GNU Release build |
| OpenFAST build gate (a GNU double-precision OpenFAST v5.0.1 of the release sources with the 23 patches) | passed (`integration/openfast/openfast_build_gate.ps1` on the IEA-15 MW mixed `CompMooring = 5` case in a JONSWAP sea): the module compiles, names itself CableDyn 0.5.2 on OpenFAST v5.0.1 (`Precision: double`) and runs 60 s with finite output. The patches applied to a fresh checkout of the base give the same tree |
| OpenFAST linearisation (`validation/scripts/openfast_lin_ab.py`, IEA-15 MW UMaine twin decks with the r-test `MD_Shared` turbine-1 inputs, and the mixed cable deck) | passed with the release `openfast.exe`. The CableDyn mooring block is symmetric to 7.2e-6 and its sway leak is 6.8e-13. Surge stiffness is 7.721e4 N/m. The dominant fairlead-block entries agree with MoorDyn-F to 1.04e-3, and every entry above 1 % of its block to 2.9e-3. The platform 6×6 stiffness agrees to 1.04e-3 and the lowest nine line frequencies to 3.0e-3 with MoorDyn-F; the mixed cable deck's point stiffness agrees to 1.05e-4 with its static solves. These are the v0.5.1 values. It also passed with the GNU double-precision build of #206 |
| `CompMooring = 5` in OpenFAST v5.0.1 (GNU double-precision build of #206) | twelve coupled cases complete, among them the tight coupling with and without corrections, `dtM` above `DT`, grid and node-wise waves, near-bed current, still water, a line failure, a body with rods and mixed chains and a cable; restarts reproduce the uninterrupted run bit for bit; a debug build agrees within 5e-6 of the channel ranges; a FAST.Farm case with `MooringMod = 5` completes |
| Shipped examples, the v0.5.1 release driver against the v0.5.2 release driver (every output file compared) | all 66 driver decks run with both; every one of the 131 output files is byte-identical but for the provenance records, which name the version and the time |

## Windows executable gates

Every gate of `build_static_windows.ps1` passed in the release workflow (`release-windows-static.yml`,
run 52453030381, on `5057e32`). The smoke runs used a system-only `PATH`.

| Gate | Result |
| --- | --- |
| Compiler | IFX 2025.3.2 (minimum 2025.3) |
| OpenFAST solution build | `Double_Release\|x64`, one pass: 34 projects succeeded, 0 failed |
| `CableDyn_driver.exe` imports | `KERNEL32.dll`, `SHELL32.dll` and `imagehlp.dll` only; stack reserve 268,435,456 bytes; `--version` reports `Build x86-64-v3 (AVX2)` |
| `openfast.exe` imports and identity | `KERNEL32.dll` and `imagehlp.dll` only; `-v` reports `OpenFAST-v5.0.1-CableDyn-0.5.2` and `Precision: double` |
| Processor check | both executables stop at start with exit 3 and the message on a simulated missing x86-64-v3 feature |
| Standalone smoke | the shallow-chain static deck converges |
| Memory growth over a 10x longer run | 2.7 -> 2.7 MiB (`dynamic_chain_current.dat`), 21.5 -> 21.8 MiB (`lozon_gomex80_power_cable.dat`); limit +16 MiB |
| Exit contract | a run states the exit contract after the banner; a refused input ends stderr with the closing line |
| `CompMooring = 5` smoke | CableDyn banner, `dtM` 0.025 s (one glue step), t = 0 fairlead tensions 2.437 / 2.437 / 2.437 MN, normal termination |

## Clean-machine test

A self-contained check ran the preflight assets from a folder whose path holds spaces, an
accented letter and Hangul, with a system-only `PATH`. It checked:

- the checksums of the four files and the manifest;
- that both executables start and name 0.5.2, that `openfast.exe` reports v5.0.1 and double
  precision, and that both stop at start on a simulated missing processor feature;
- every shipped example deck (66) with the release `CableDyn_driver.exe`, with no fallback note;
- three `CompMooring = 5` runs of the IEA-15 MW examples (mixed chains and a cable, a line
  failure, and the chain mooring), all with normal termination;
- three checkpoints with restarts, one of them between two mooring steps and one in the
  line-failure case, whose remaining output (OpenFAST and CableDyn files) is identical to that of
  the uninterrupted run;
- the pure-Python wheel in a new conda environment, where it imports as 0.5.2 and runs the release
  driver.

The Windows wheel of the PyPI preflight, installed into a new conda environment, passed
`release/smoke_test_wheel.py` (library `CableDyn 0.5.2 C-ABI 1`, driver, build x86-64-v3).

## Python distribution

The PyPI distribution is built by `.github/workflows/wheels.yml`; each wheel is installed into a
clean environment and smoke-tested on its own platform. The preflight run (52453034842, on
`5057e32`) built the files below; the release run rebuilds them from the tag before the upload.

| File | SHA-256 (preflight) |
| --- | --- |
| `cabledyn-0.5.2.tar.gz` | `9fa97f9fc1401f7ea8d63232165dec81775bd4ec53ae35e02d52c5efaef366d5` |
| `cabledyn-0.5.2-py3-none-win_amd64.whl` | `0bea64390a7ab9a88fd59d0e347360d5a972e59479321541411405021b8881a5` |
| `cabledyn-0.5.2-py3-none-macosx_15_0_arm64.whl` | `02243ee6429f1ce3d8d3e4729e8f8ad77213f0bbbec6e908eca22d21ef046705` |
| `cabledyn-0.5.2-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl` | `494c0cb1db46bcaa2b15144f8ae00a8d306cc1f83b23816e3ccd43e120fbb1fd` |

## Assets

The release assets are those of the preflight run 52453030381:

| File | SHA-256 |
| --- | --- |
| `CableDyn_driver.exe` | `bb2e44268fc7eac9e4a13b9b726c3c7557789b0254a24ed72579197c4562769a` |
| `openfast.exe` | `14076cb2a5d9ef59fe2d9144ba7cf300e8d2bba3f23706bdef2ecbe6b3b9be42` |
| `cabledyn-0.5.2-py3-none-any.whl` | `73eaf7b0c80da6b40b5f1c54fe599dd42492c8f21cd01e3ae95137c38a18b8e7` |
| `cabledyn-0.5.2.tar.gz` | `d4a60cdfaff48adb23d5901a819624dfed6dfa66e77bd763e56060dff015336e` |
