<!-- SPDX-License-Identifier: Apache-2.0 -->

# CableDyn v0.5.1 release record

This record lists what was built and tested for the v0.5.1 release: the source commit,
toolchains, dependency pins, test results and asset hashes. Case definitions and pass criteria
are in [`VALIDATION.md`](../VALIDATION.md). The OpenFAST and r-test pins, the reference LAPACK and
the 23 OpenFAST patches are those of [v0.5.0](RELEASE_0_5_0.md).

## Source and pins

| Item | Value |
| --- | --- |
| CableDyn | `0.5.1` (2026-12-07), C ABI 1, minor extension 4 |
| Source | The release tree (`release/0.5.1`): dev with #200 (double-precision release `openfast.exe`), #201 (twist as an option of a line, documentation) and #202 (the twist of the element at a prescribed end), the version (`f161806`) and the experiment records of the release (`ae770b8`). The Windows assets and the PyPI preflight distributions were built from `f161806`, which has the same solver, driver, OpenFAST-module and Python-package sources as the release tree. This record is added afterwards |
| OpenFAST base | `2895884d2be01862173c88d70f86b358d2f1a50a`; the 23 patches of [`integration/openfast/patches`](../integration/openfast/patches), unchanged since v0.5.0, applied to a clean checkout |
| OpenFAST r-test | `dd5feaaaa500ba7283140107806300d551cff0a7` |
| Reference LAPACK/BLAS | 3.12.1, release-tag archive with SHA-256 `2ca6407a001a474d4d4d35f3a61550156050c48016d949f0da0529c0aa052422`, built with IFX for x86-64-v3 (`/fp:precise /arch:CORE-AVX2`) |

## Toolchains

| Item | Version |
| --- | --- |
| GNU Fortran (test builds) | conda-forge GCC 16.2.0, with OpenBLAS and LAPACK from the conda environment |
| Intel Fortran (Windows release) | IFX 2025.3.2, `/fp:precise /arch:CORE-AVX2 /Qfma-`, `/Qauto` |
| OpenFAST configuration of the release `openfast.exe` | Visual Studio `Double_Release\|x64` (double precision; up to v0.5.0 the single-precision `Release\|x64`) |
| Microsoft C/C++ | Visual Studio 2022 (release workflow) |
| Python wheels | scikit-build-core; cibuildwheel (Linux `manylinux_2_28`, macOS arm64); IFX static build on Windows (`release/build_windows_wheel.ps1`) |

## Test results

| Gate | Result |
| --- | --- |
| GNU Release CTest, including the slow tier (Windows, local, fresh build directory, OpenBLAS Prescott kernel) | 439 of 440 before the experiment rerun; the one failure is `validation_records`, which needs provenance records that name the release, and it passes on the release tree. 0 compiler warnings |
| GNU Debug CTest (`-fcheck=all`), including the slow tier (Windows, local, fresh build directory, Prescott kernel) | 439 of 440, with the same `validation_records` row; 0 compiler warnings |
| Fortran fast tier on two OpenBLAS kernels, on #202 | 422 of 422 on each (default kernel and Prescott) |
| CI matrix of the release tree (#203 at `ae770b8`) | Linux and Windows, Release and Debug (the pull-request Debug tier); the Prescott round-off job with the example fallback scan; Python 3.10 and 3.13 on three platforms with coverage and strict type checks; the wheel builds; Sphinx; all passed. Codex review of the release tree: no findings, no thread open |
| Release metadata | `check_release_metadata.py` passed (CableDyn v0.5.1, 2026-12-07) |
| Release-tree audit, pre-commit | passed |
| Experimental comparisons ([`experiments`](experiments/README.md)) | Holcombe (12 cases) and Bergdahl (30 primary and 8 refinement cases) rerun with a GNU Release build of the release sources (`cabledyn.exe` SHA-256 `cab90535724180c683ccdb5e06599191f639cccfff8793533d39dcd3627f6ab8`). Both reproduce their summaries, metrics, refinement figures and the hashed Holcombe static profiles byte for byte. The Bergdahl waveform comparison was not rerun; its files and metrics are those of v0.3.0, as `provenance.json` states |
| Bodies suite (102 metrics) | 102 of 102 pass with the same GNU Release build |
| OpenFAST build gate (a GNU double-precision OpenFAST of the release sources, the 23 patches applied to a fresh checkout of the base) | passed (`integration/openfast/openfast_build_gate.ps1` on the IEA-15 MW mixed `CompMooring = 5` case in a JONSWAP sea): the module compiles, names itself `OpenFAST-v5.0.0-CableDyn-0.5.1` (`Precision: double`) and runs 60 s with finite output |
| OpenFAST linearisation (`validation/scripts/openfast_lin_ab.py`, IEA-15 MW UMaine twin decks with the r-test `MD_Shared` turbine-1 inputs, and the mixed cable deck) | passed with the release `openfast.exe`, now double precision. The CableDyn mooring block is symmetric to 7.2e-6 and its sway leak is 6.8e-13 (1.4e-9 with the single-precision v0.5.0 executable). Surge stiffness is 7.721e4 N/m. The dominant fairlead-block entries agree with MoorDyn-F to 1.04e-3, and every entry above 1 % of its block to 2.9e-3. The platform 6×6 stiffness agrees to 1.04e-3 with MoorDyn-F's quasi-static reduction, and the mixed cable deck's point stiffness to its static solves to 1.05e-4: the values of the GNU double-precision build of v0.5.0. It also passed with the GNU double-precision build of the release sources (symmetry 7.2e-6, fairlead blocks and 6×6 to 1.04e-3, cable deck to 1.04e-4) |
| Shipped examples, v0.5.0 against the release sources (GNU Release builds, every output file compared) | all 66 driver decks run with both. Every output is byte-identical but for the provenance records, which name the version and the time, and `torsion_free_end_armoured_cable.dat`, the cable with coupled, damped twist clamped at a hang-off driven by a sampled heave record that #202 corrects: its `Twist1` and `Torq1N1` change by at most 3.7e-5 of their ranges and its tensions and bending moment by at most 1.9e-7 |

## Windows executable gates

Every gate of `build_static_windows.ps1` passed in the release workflow (`release-windows-static.yml`,
run 47811172590, on `f161806`). The smoke runs used a system-only `PATH`.

| Gate | Result |
| --- | --- |
| Compiler | IFX 2025.3.2 (minimum 2025.3) |
| OpenFAST solution build | `Double_Release\|x64`, one pass: 34 projects succeeded, 0 failed |
| `CableDyn_driver.exe` imports | `KERNEL32.dll`, `SHELL32.dll` and `imagehlp.dll` only; stack reserve 268,435,456 bytes; `--version` reports `Build x86-64-v3 (AVX2)` |
| `openfast.exe` imports and identity | `KERNEL32.dll` and `imagehlp.dll` only; `-v` reports `OpenFAST-v5.0.0-CableDyn-0.5.1` and `Precision: double` |
| Processor check | both executables stop at start with exit 3 and the message on a simulated missing x86-64-v3 feature |
| Standalone smoke | the shallow-chain static deck converges |
| Memory growth over a 10x longer run | 2.7 -> 2.7 MiB (`dynamic_chain_current.dat`), 21.5 -> 21.8 MiB (`lozon_gomex80_power_cable.dat`); limit +16 MiB |
| Exit contract | a run states the exit contract after the banner; a refused input ends stderr with the closing line |
| `CompMooring = 5` smoke | CableDyn banner, `dtM` 0.025 s (one glue step), t = 0 fairlead tensions 2.436 / 2.436 / 2.436 MN, the wave-grid guard's findings for the r-test grid, normal termination |

## Clean-machine test

A self-contained check ran the preflight assets from a folder whose path holds spaces, an
accented letter and Hangul, with a system-only `PATH`. It checked:

- the checksums of the four files and the manifest;
- that both executables start and name 0.5.1, that `openfast.exe` reports double precision, and
  that both stop at start on a simulated missing processor feature;
- every shipped example deck (66) with the release `CableDyn_driver.exe`, with no fallback note;
- four `CompMooring = 5` runs: a 70 s JONSWAP sea with mixed chains and a cable; a 400 s line
  failure (line 1 breaks at 100 s; the platform drifts 142 m); a checkpoint at 30 s with a
  restart whose last 10 s of output (400 rows) are bit-identical; a checkpoint between two
  mooring steps (`dtM` = 2 `DT`, at 30.025 s) whose restart matches the rest of the run
  (198 rows) bit for bit;
- the pure-Python wheel in a new conda environment, where it imports as 0.5.1 and runs the release
  driver.

The Windows wheel of the PyPI preflight, installed into a new conda environment, passed
`release/smoke_test_wheel.py` (library `CableDyn 0.5.1 C-ABI 1`, driver, build x86-64-v3).

## Python distribution

The PyPI distribution is built by `.github/workflows/wheels.yml`; each wheel is installed into a
clean environment and smoke-tested on its own platform. The preflight run (47811177592, on
`f161806`) built the files below; the release run rebuilds them from the tag before the upload.

| File | SHA-256 (preflight) |
| --- | --- |
| `cabledyn-0.5.1.tar.gz` | `b121a4427db2cd275358fc012f85fcf90bbaca329ca97fc2bc61c54e124fd87f` |
| `cabledyn-0.5.1-py3-none-win_amd64.whl` | `dda5449a44e4453d3de1aac824bd43047a8b1aa524e653b9e369c14063823922` |
| `cabledyn-0.5.1-py3-none-macosx_15_0_arm64.whl` | `13c736d48225e6187eae87dbdf453961daffa470aff51e45e3abcf9fc73c3796` |
| `cabledyn-0.5.1-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl` | `0ace09beaa763c89b1f639b30caf91b7095ecfe6db02a70c5527a415b2563b12` |

## Assets

The release assets are those of the preflight run 47811172590:

| File | SHA-256 |
| --- | --- |
| `CableDyn_driver.exe` | `069c29836dea079fdcd106ef303bac82c9ac0ec5b0e1ade83084a24a5db6feeb` |
| `openfast.exe` | `bb361f97e7efc6f6b7e234b7a063382e363c35f0cd1253548a7e6fc37f5b6d97` |
| `cabledyn-0.5.1-py3-none-any.whl` | `c0b704dd3f7e9f6bc6ae6119583c48db2364064ce04fafa7a147f146b9ac2b03` |
| `cabledyn-0.5.1.tar.gz` | `74741334882d2da10bfde065f22d0755d5d93bf16b2efb651a92a222f4b7dde9` |
