<!-- SPDX-License-Identifier: Apache-2.0 -->

# CableDyn v0.6.0 release record

This record lists what was built and tested for the v0.6.0 release: the source commit,
toolchains, dependency pins, test results and asset hashes. Case definitions and pass criteria
are in [`VALIDATION.md`](../VALIDATION.md). The OpenFAST and reference LAPACK revisions are those
of [v0.5.3](RELEASE_0_5_3.md).

## Source and pins

| Item | Value |
| --- | --- |
| CableDyn | `0.6.0` (2026-12-30), C ABI 1, minor extension 4 |
| Source | The release tree (`release/0.6.0`): v0.5.3 with #210 (seabed friction in line-failure runs), #211 (release of a cable end, `LIMITS`) and #212 (line break at an arc length), the version (`63494ca`) and the experiment records of the release (`ea579ac`). The Windows assets and the PyPI preflight distributions were built from `63494ca`, which has the same solver, driver, OpenFAST-module and Python-package sources as the release tree. This record is added afterwards |
| OpenFAST base | `190ed7ec464f341c7a66861480610b356e96aa9f` (v5.0.1); the 23 patches of [`integration/openfast/patches`](../integration/openfast/patches) applied to a clean checkout |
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
| GNU Release CTest, including the slow tier (Windows, local, fresh build directory, OpenBLAS Prescott kernel) | 442 of 443 on `63494ca`; 0 compiler warnings. The other test, `validation_records`, needs the experiment records to name the version and passes on `ea579ac` |
| GNU Debug CTest (`-fcheck=all`), including the slow tier (Windows, local, fresh build directory, Prescott kernel) | 443 of 443; 0 compiler warnings |
| The three feature branches (#210, #211, #212), each with the slow tier | every test passes in the GNU Release and Debug builds; 0 compiler warnings |
| Release metadata, release-tree audit, pre-commit | passed (CableDyn v0.6.0, 2026-12-30) |
| Experimental comparisons ([`experiments`](experiments/README.md)) | Holcombe (12 cases) and Bergdahl (30 primary and 8 refinement cases) rerun with a GNU Release build of the release sources (`cabledyn.exe` SHA-256 `2dc418f9a2adfc0de2381d6bac351bafb2c66ca49e03489ce8eac35a26e23f17`). Both reproduce their summaries, metrics, refinement figures and the hashed Holcombe static profiles. The Bergdahl waveform comparison was not rerun; its files and metrics are those of v0.3.0, as `provenance.json` states |
| Bodies suite (102 metrics) | 102 of 102 pass with the same GNU Release build |
| OpenFAST build gate (a GNU double-precision OpenFAST v5.0.1 of the release sources with the 23 patches) | passed (`integration/openfast/openfast_build_gate.ps1` on the IEA-15 MW mixed `CompMooring = 5` case in a JONSWAP sea): the module compiles, names itself CableDyn 0.6.0 on OpenFAST v5.0.1 (`Precision: double`) and runs 60 s with finite output |
| OpenFAST linearisation (`validation/scripts/openfast_lin_ab.py`, IEA-15 MW UMaine twin decks with the r-test `MD_Shared` turbine-1 inputs, and the mixed cable deck) | passed with the release `openfast.exe`. The CableDyn mooring block is symmetric to 7.2e-6 and its sway leak is 6.8e-13. Surge stiffness is 7.721e4 N/m. The dominant fairlead-block entries agree with MoorDyn-F to 1.04e-3, and every entry above 1 % of its block to 2.9e-3. The platform 6×6 stiffness agrees to 1.04e-3 and the lowest nine line frequencies to 3.0e-3 with MoorDyn-F; the mixed cable deck's point stiffness agrees to 1.05e-4 with its static solves. Every printed figure is that of v0.5.3 |
| Line failures in OpenFAST with the release `openfast.exe` (IEA-15 MW semi-submersible with chains and a lazy-wave cable) | 15 runs of 110 s to 800 s in a JONSWAP sea, all with normal termination: a chain break at the fairlead and at an arc length, with and without seabed friction; a cable release at the hang-off by time and by tension, at the other end, and at both ends one after the other (two moving hosts); and a break at the fairlead, a break at an arc length and a cable release in one run with friction and `LIMITS`. Five decks that v0.5.3 also runs (one intact, four with a chain break and no `frictionMu`) give the same CableDyn and OpenFAST output in every row. Eleven restarts from checkpoints before, between and after the events reproduce the uninterrupted run in every row. The surge at the end of the runs agrees with the GNU build to 3e-4 m, of up to 572 m, in the seven cases compared. With `frictionMu` 0.35 the drift after a chain break ends at 121 m; v0.5.3, which left the friction of the chains out, gives 207 m at 800 s |
| Shipped examples, the v0.5.3 release driver against the v0.6.0 release driver (every output file compared) | all 66 driver decks run with both; the 131 output files are byte-identical but for the provenance records, which name the version and the time |

## Windows executable gates

Every gate of `build_static_windows.ps1` passed in the release workflow (`release-windows-static.yml`,
run 52607743632, on `63494ca`). The smoke runs used a system-only `PATH`.

| Gate | Result |
| --- | --- |
| Compiler | IFX 2025.3.2 (minimum 2025.3) |
| OpenFAST solution build | `Double_Release\|x64`, one pass: 34 projects succeeded, 0 failed |
| `CableDyn_driver.exe` imports | `KERNEL32.dll`, `SHELL32.dll` and `imagehlp.dll` only; stack reserve 268,435,456 bytes; `--version` reports `Build x86-64-v3 (AVX2)` |
| `openfast.exe` imports and identity | `KERNEL32.dll` and `imagehlp.dll` only; `-v` reports `OpenFAST-v5.0.1-CableDyn-0.6.0` and `Precision: double` |
| Processor check | both executables stop at start with exit 3 and the message on a simulated missing x86-64-v3 feature |
| Standalone smoke | the shallow-chain static deck converges |
| Memory growth over a 10x longer run | 2.7 -> 2.7 MiB (`dynamic_chain_current.dat`), 22.9 -> 22.0 MiB (`lozon_gomex80_power_cable.dat`); limit +16 MiB |
| Exit contract | a run states the exit contract after the banner; a refused input ends stderr with the closing line |
| `CompMooring = 5` smoke | CableDyn banner, `dtM` 0.025 s (one glue step), t = 0 fairlead tensions 2.437 / 2.437 / 2.437 MN, normal termination |

## Clean-machine test

A self-contained check ran the preflight assets from a folder whose path holds spaces, an
accented letter and Hangul, with a system-only `PATH`. It checked:

- the checksums of the four files and the manifest;
- that both executables start and name 0.6.0, that `openfast.exe` reports v5.0.1 and double
  precision, and that both stop at start on a simulated missing processor feature;
- every shipped example deck (66) with the release `CableDyn_driver.exe`, with no fallback note;
- three `CompMooring = 5` runs of the IEA-15 MW examples (mixed chains and a cable, a line
  failure, and the chain mooring), all with normal termination;
- three checkpoints with restarts, one of them between two mooring steps and one in the
  line-failure case, whose remaining output (OpenFAST and CableDyn files) is identical to that of
  the uninterrupted run;
- the pure-Python wheel in a new conda environment, where it imports as 0.6.0 and runs the release
  driver.

The Windows wheel of the PyPI preflight, installed into a new conda environment, passed
`release/smoke_test_wheel.py` (library `CableDyn 0.6.0 C-ABI 1`, driver, build x86-64-v3).

## Python distribution

The PyPI distribution is built by `.github/workflows/wheels.yml`; each wheel is installed into a
clean environment and smoke-tested on its own platform. The preflight run (52607748506, on
`63494ca`) built the files below; the release run rebuilds them from the tag before the upload.

| File | SHA-256 (preflight) |
| --- | --- |
| `cabledyn-0.6.0.tar.gz` | `d42f8e88994679b66b0dc8fd7f2334771fca9d03cb6b16d5084cc6ef35a09a57` |
| `cabledyn-0.6.0-py3-none-win_amd64.whl` | `caccf5e2a15814311b5db0cec62ba1f2220be407560df3df21fd362ef58ceacc` |
| `cabledyn-0.6.0-py3-none-macosx_15_0_arm64.whl` | `1a7710c4c8113a8f6898fc4f4c3296bdbd1e7301b51d8ab81484fb42f957b364` |
| `cabledyn-0.6.0-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl` | `578fc447c861a4f74e4acac206cbe80f5404fb476f0160ceca3036f8a4caaa22` |

## Assets

The release assets are those of the preflight run 52607743632:

| File | SHA-256 |
| --- | --- |
| `CableDyn_driver.exe` | `7d2511a5d463c88fdc52f3ecf125ce7a9e7ce51937a9174628ef558f34ce83b3` |
| `openfast.exe` | `4a36545aa32844ab8a12e65ecc04349633f227614fbb028e415fb9f1c99efac5` |
| `cabledyn-0.6.0-py3-none-any.whl` | `38b8fbc915500ddad7c67c8853c9567315e0aeaa64e8f187cfe4b402fbcda2b5` |
| `cabledyn-0.6.0.tar.gz` | `5ae20816ab7bfd74b09d98f9b5c764a97009a1ac73931b5c6bf3cd3e1d6272ea` |
