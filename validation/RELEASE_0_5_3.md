<!-- SPDX-License-Identifier: Apache-2.0 -->

# CableDyn v0.5.3 release record

This record lists what was built and tested for the v0.5.3 release: the source commit,
toolchains, dependency pins, test results and asset hashes. Case definitions and pass criteria
are in [`VALIDATION.md`](../VALIDATION.md). The OpenFAST and reference LAPACK revisions are those
of [v0.5.2](RELEASE_0_5_2.md).

## Source and pins

| Item | Value |
| --- | --- |
| CableDyn | `0.5.3` (2026-12-29), C ABI 1, minor extension 4 |
| Source | The release tree (`release/0.5.3`): v0.5.2 with #208 (line failures beside a finite-EI cable), the version (`bf50064`), the loose-end fix of its review (`ceaf107`) and the experiment records of the release (`f8b50f7`). The Windows assets and the PyPI preflight distributions were built from `ceaf107`, which has the same solver, driver, OpenFAST-module and Python-package sources as the release tree. This record is added afterwards |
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
| GNU Release CTest, including the slow tier (Windows, local, fresh build directory, OpenBLAS Prescott kernel) | 440 of 440; 0 compiler warnings |
| GNU Debug CTest (`-fcheck=all`), including the slow tier (Windows, local, fresh build directory, Prescott kernel) | 440 of 440; 0 compiler warnings |
| Line failures on #208 (`test_openfast_aggregate`, `test_deck_driver` and the rest of the fast tier) | 422 of 422 in the GNU Release and Debug builds; 0 compiler warnings |
| Release metadata, release-tree audit, pre-commit | passed (CableDyn v0.5.3, 2026-12-29) |
| Experimental comparisons ([`experiments`](experiments/README.md)) | Holcombe (12 cases) and Bergdahl (30 primary and 8 refinement cases) rerun with a GNU Release build of the release sources (`cabledyn.exe` SHA-256 `5ced1169cecf344e4ecc6fe93804676a6b9986a7bb37b9da1d74e774a5cc1552`). Both reproduce their summaries, metrics, refinement figures and the hashed Holcombe static profiles. The Bergdahl waveform comparison was not rerun; its files and metrics are those of v0.3.0, as `provenance.json` states |
| Bodies suite (102 metrics) | 102 of 102 pass with the same GNU Release build |
| OpenFAST build gate (a GNU double-precision OpenFAST v5.0.1 of the release sources with the 23 patches) | passed (`integration/openfast/openfast_build_gate.ps1` on the IEA-15 MW mixed `CompMooring = 5` case in a JONSWAP sea): the module compiles, names itself CableDyn 0.5.3 on OpenFAST v5.0.1 (`Precision: double`) and runs 60 s with finite output |
| OpenFAST linearisation (`validation/scripts/openfast_lin_ab.py`, IEA-15 MW UMaine twin decks with the r-test `MD_Shared` turbine-1 inputs, and the mixed cable deck) | passed with the release `openfast.exe`. The CableDyn mooring block is symmetric to 7.2e-6 and its sway leak is 6.8e-13. Surge stiffness is 7.721e4 N/m. The dominant fairlead-block entries agree with MoorDyn-F to 1.04e-3, and every entry above 1 % of its block to 2.9e-3. The platform 6×6 stiffness agrees to 1.04e-3 and the lowest nine line frequencies to 3.0e-3 with MoorDyn-F; the mixed cable deck's point stiffness agrees to 1.05e-4 with its static solves. These are the v0.5.2 values |
| Line break beside a finite-EI cable in OpenFAST (GNU double-precision build of #208, IEA-15 MW semi-submersible with three or six chains and a lazy-wave cable) | A break leaves the output of the intact deck unchanged before it, and every channel in the same place. The result does not depend on where the cable stands in the deck. In still water the surge 4000 s after a break is that of the deck without the line to 2.1e-5 m of 101.4 m, and the tensions to 8e-5. On a shared fairlead the other chain stays attached. Three restarts, two from before the break and one from after it, reproduce the uninterrupted run bit for bit. Correction steps and the choice of `ModCoupling` change the motion by less than 1e-3 m, and a time step of a quarter changes the peak tensions by 0.003 % and the surge by at most 0.04 m of 121 m. A row that lists a cable is refused by name |
| Shipped examples, the v0.5.2 release driver against the v0.5.3 release driver (every output file compared) | all 66 driver decks run with both; 129 of the 131 output files are byte-identical but for the provenance records, which name the version and the time. The two others are the line-failure examples. `als_volturnus_line_break_time.dat` differs in `FairTen1` alone, which is now zero after the break. `als_volturnus_line_break_tension.dat` breaks at 240.6 s in place of 240.7 s, since `FailTen` now compares the end force |

## Windows executable gates

Every gate of `build_static_windows.ps1` passed in the release workflow (`release-windows-static.yml`,
run 52530492773, on `ceaf107`). The smoke runs used a system-only `PATH`.

| Gate | Result |
| --- | --- |
| Compiler | IFX 2025.3.2 (minimum 2025.3) |
| OpenFAST solution build | `Double_Release\|x64`, one pass: 34 projects succeeded, 0 failed |
| `CableDyn_driver.exe` imports | `KERNEL32.dll`, `SHELL32.dll` and `imagehlp.dll` only; stack reserve 268,435,456 bytes; `--version` reports `Build x86-64-v3 (AVX2)` |
| `openfast.exe` imports and identity | `KERNEL32.dll` and `imagehlp.dll` only; `-v` reports `OpenFAST-v5.0.1-CableDyn-0.5.3` and `Precision: double` |
| Processor check | both executables stop at start with exit 3 and the message on a simulated missing x86-64-v3 feature |
| Standalone smoke | the shallow-chain static deck converges |
| Memory growth over a 10x longer run | 2.7 -> 2.7 MiB (`dynamic_chain_current.dat`), 21.5 -> 21.8 MiB (`lozon_gomex80_power_cable.dat`); limit +16 MiB |
| Exit contract | a run states the exit contract after the banner; a refused input ends stderr with the closing line |
| `CompMooring = 5` smoke | CableDyn banner, `dtM` 0.025 s (one glue step), t = 0 fairlead tensions 2.437 / 2.437 / 2.437 MN, normal termination |

## Clean-machine test

A self-contained check ran the preflight assets from a folder whose path holds spaces, an
accented letter and Hangul, with a system-only `PATH`. It checked:

- the checksums of the four files and the manifest;
- that both executables start and name 0.5.3, that `openfast.exe` reports v5.0.1 and double
  precision, and that both stop at start on a simulated missing processor feature;
- every shipped example deck (66) with the release `CableDyn_driver.exe`, with no fallback note;
- three `CompMooring = 5` runs of the IEA-15 MW examples (mixed chains and a cable, a line
  failure, and the chain mooring), all with normal termination;
- three checkpoints with restarts, one of them between two mooring steps and one in the
  line-failure case, whose remaining output (OpenFAST and CableDyn files) is identical to that of
  the uninterrupted run;
- the pure-Python wheel in a new conda environment, where it imports as 0.5.3 and runs the release
  driver.

The Windows wheel of the PyPI preflight, installed into a new conda environment, passed
`release/smoke_test_wheel.py` (library `CableDyn 0.5.3 C-ABI 1`, driver, build x86-64-v3).

## Python distribution

The PyPI distribution is built by `.github/workflows/wheels.yml`; each wheel is installed into a
clean environment and smoke-tested on its own platform. The preflight run (52530497552, on
`ceaf107`) built the files below; the release run rebuilds them from the tag before the upload.

| File | SHA-256 (preflight) |
| --- | --- |
| `cabledyn-0.5.3.tar.gz` | `fc0132b2a7326064300e3e58102a454f57a8eda046c02d11170e043ddf6816b6` |
| `cabledyn-0.5.3-py3-none-win_amd64.whl` | `ceafc3cbc3abbfc756281b1d11305c92d15b95f7dd8bcc6f725c360572778b1f` |
| `cabledyn-0.5.3-py3-none-macosx_15_0_arm64.whl` | `9eb619327097326916c258b052e30aada28d0f2762db243bf1a11e98c0780646` |
| `cabledyn-0.5.3-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl` | `b776227bd88e2ce1e461a209410091a109fba3579aa610ac73100d56ed49d995` |

## Assets

The release assets are those of the preflight run 52530492773:

| File | SHA-256 |
| --- | --- |
| `CableDyn_driver.exe` | `099c280c5053d11488a8b0b314a38ae70521e127172d2cb91159599b9d5dcd0d` |
| `openfast.exe` | `c4bf5a0ef399bedccb2cac17b94b2f1f385b42bc98cf7371b2d1849fbabde4cd` |
| `cabledyn-0.5.3-py3-none-any.whl` | `e679d184a598b1af0183498c76bde275753c2107a48931975dee5df2e3aaad4c` |
| `cabledyn-0.5.3.tar.gz` | `b2a0ce748e416289f557617918e52858842303bd0d6dd4032634c8581f82e198` |
