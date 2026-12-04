<!-- SPDX-License-Identifier: Apache-2.0 -->

# CableDyn v0.5.0 release record

This record lists what was built and tested for the v0.5.0 release: the source commit,
toolchains, dependency pins, test results and asset hashes. Case definitions and pass criteria
are in [`VALIDATION.md`](../VALIDATION.md). The OpenFAST and r-test pins and the reference LAPACK
are those of [v0.4.3](RELEASE_0_4_3.md); the 23 OpenFAST patches are those of this release.

## Source and pins

| Item | Value |
| --- | --- |
| CableDyn | `0.5.0` (2026-12-04), C ABI 1, minor extension 4 |
| Source | The release tree (`release/0.5.0` at `e807c2b`): dev with #190 to #198, the version, the experiment records of the release, and the fix of the Codex review of the release PR (#199) to the pre-flight checker. The final Windows assets were built from `d41ecd2`, which has the same solver, driver, OpenFAST-module and Python-package sources (the later commit changes only `integration/openfast/cabledyn_preflight.py` and its test); the PyPI distributions from `e807c2b`. The gates below ran on this tree or on the version commit `a0d93fd`, which has the same sources but for those two files and the records. This record is added afterwards |
| OpenFAST base | `2895884d2be01862173c88d70f86b358d2f1a50a`; the 23 patches of [`integration/openfast/patches`](../integration/openfast/patches) applied to a clean checkout by `prepare_openfast_source.ps1` |
| OpenFAST r-test | `dd5feaaaa500ba7283140107806300d551cff0a7` |
| Reference LAPACK/BLAS | 3.12.1, release-tag archive with SHA-256 `2ca6407a001a474d4d4d35f3a61550156050c48016d949f0da0529c0aa052422`, built with IFX for x86-64-v3 (`/fp:precise /arch:CORE-AVX2`) |

## Toolchains

| Item | Version |
| --- | --- |
| GNU Fortran (test builds) | conda-forge GCC 16.2.0, with OpenBLAS 0.3.33 and LAPACK from the conda environment |
| Intel Fortran (Windows release) | IFX 2025.3.2, `/fp:precise /arch:CORE-AVX2 /Qfma-` (value-safe floating point, x86-64-v3, no contraction into fused multiply-adds), `/Qauto` (thread-safe local storage) |
| Microsoft C/C++ | Visual Studio 2022 (release workflow) |
| Python wheels | scikit-build-core; cibuildwheel (Linux `manylinux_2_28`, macOS arm64); IFX static build on Windows (`release/build_windows_wheel.ps1`) |
| Python and packaging | Python 3.13 (release workflow and the clean environments of the checks below) |

## Test results

| Gate | Result |
| --- | --- |
| GNU Release CTest, including the slow tier (Windows, local, fresh build directory, OpenBLAS Prescott kernel) | 438 of 439 before the experiment rerun. The one failure is `validation_records`, which needs provenance records that name the release; it passes on the release tree. 0 compiler warnings |
| GNU Debug CTest (`-fcheck=all`), including the slow tier (Windows, local, fresh build directory) | 438 of 439, with the same `validation_records` row; 0 compiler warnings |
| Fortran fast tier on two OpenBLAS kernels (Prescott, Haswell), on the merged changes of this release | 350 of 350 on each (the branches of #197 and #198) |
| CI matrix of the release tree (#199 at `e807c2b`) | Linux and Windows, Release and Debug (the pull-request Debug tier); the Prescott round-off job with the example fallback scan; Python 3.10 and 3.13 on three platforms with coverage and strict type checks; the wheel builds; Sphinx; all passed. Codex review of the release tree: one finding (the pre-flight checker stopped on a coarse grid axis when no line end was in the water, where CableDyn runs), fixed in `e807c2b` with a test; the re-review found no issues and no thread is open |
| Release metadata | `check_release_metadata.py` passed (CableDyn v0.5.0, 2026-12-04) |
| Release-tree audit, pre-commit | passed |
| Experimental comparisons ([`experiments`](experiments/README.md)) | Holcombe (12 cases) and Bergdahl (30 primary and 8 refinement cases) rerun with a GNU Release build of the release sources (`cabledyn.exe` SHA-256 `4047ffad2ac64901052ebe2ba16a253ea15395193fe37c8e8bae92ae79388098`). Both reproduce their summaries, metrics, refinement figures and the hashed Holcombe static profiles byte for byte. The Bergdahl waveform comparison was not rerun (its measured series was not available); its files and metrics are those of v0.3.0, as `provenance.json` states |
| Bodies suite (102 metrics) | 102 of 102 pass with the same GNU Release build |
| OpenFAST build gate (`integration/openfast/openfast_build_gate.ps1`, a GNU double-precision OpenFAST of the release sources; the IEA-15 MW mixed `CompMooring = 5` case in a JONSWAP sea) | passed: the module compiles, names itself `OpenFAST-v5.0.0-CableDyn-0.5.0` and runs with finite output |
| OpenFAST linearisation (`validation/scripts/openfast_lin_ab.py`, IEA-15 MW UMaine twin decks with the r-test `MD_Shared` turbine-1 inputs prepared as `examples/openfast/README.md` describes, and the mixed cable deck) | passed with the release `openfast.exe` (single precision). The CableDyn mooring block is symmetric to 7.2e-6. Surge stiffness is 7.721e4 N/m. The dominant fairlead-block entries agree with MoorDyn-F to 1.1e-3, and every entry above 1 % of its block to 2.9e-3. The platform 6×6 stiffness agrees to 1.03e-3 with MoorDyn-F's quasi-static reduction, and the mixed cable deck's point stiffness to its static solves to 1.05e-4. It also passed with the GNU double-precision build (symmetry 7.2e-6, 6×6 to 1.04e-3, cable deck to 1.04e-4); its `.lin` files are those of the build before #198, bit for bit, but for their time stamps |
| Shipped examples, v0.4.3 against the release sources (GNU Release builds, OpenBLAS Haswell kernel, every output file compared) | all 66 decks run with both, with no fallback note. 129 of 131 output files are byte-identical. The two Syrope composite examples (`composite_chain_syrope_chain.dat`, `composite_ve_syrope_jonswap.dat`) change by at most 1.4e-4 of a column's largest value, the anchor and fairlead tensions of the Syrope line, as the CHANGELOG states for the exact OWC recovery (#191) |
| Coupled run time (#198) | on an operating IEA-15 MW deck with three chains and a 237-element lazy-wave cable with the nodal twist (DT = 0.0125 s, 400 s, one thread, GNU builds) the simulation CPU time falls from 10.83 to 8.84 min against the build before #198, the outputs unchanged bit for bit; the steps are in the CHANGELOG |
| L5 wall-clock records ([`performance`](performance/README.md)) | not re-measured. The records of `VALIDATION.md` and `validation/performance` are those of the v0.4.2 drivers |

## Windows executable gates

Every gate of `build_static_windows.ps1` passed in the release workflow (`release-windows-static.yml`,
run 47225769640, on `d41ecd2`; the preflight run 47211453797 on `a0d93fd` passed the same gates). The
smoke runs used a system-only `PATH`.

| Gate | Result |
| --- | --- |
| Compiler | IFX 2025.3.2 (minimum 2025.3) |
| OpenFAST solution build | one pass: 34 projects succeeded, 0 failed |
| `CableDyn_driver.exe` imports | `KERNEL32.dll`, `SHELL32.dll` and `imagehlp.dll` only; stack reserve 268,435,456 bytes; `--version` reports `Build x86-64-v3 (AVX2)` |
| `openfast.exe` imports | `KERNEL32.dll` and `imagehlp.dll` only; `-v` reports `OpenFAST-v5.0.0-CableDyn-0.5.0` |
| Processor check | both executables stop at start with exit 3 and the message on a simulated missing x86-64-v3 feature, on the preflight and on the final assets |
| Standalone smoke | the shallow-chain static deck (`chain_catenary_shallow_30m.dat`) converges |
| Memory growth over a 10x longer run | 2.7 -> 2.7 MiB (`dynamic_chain_current.dat`), 21.5 -> 21.8 MiB (`lozon_gomex80_power_cable.dat`); limit +16 MiB |
| Exit contract | a run states the exit contract after the banner; a refused input ends stderr with the closing line |
| `CompMooring = 5` smoke | CableDyn banner, `dtM` 0.025 s (one glue step), t = 0 fairlead tensions 2.436 / 2.436 / 2.436 MN, the wave-grid guard's findings for the r-test grid, normal termination |

## Clean-machine test

A self-contained check ran the release assets from a folder whose path holds spaces, an
accented letter and Hangul, with a system-only `PATH`. It checks:

- the checksums of the four files and the manifest;
- that both executables start and name 0.5.0, and that both stop at start on a simulated missing
  processor feature;
- every shipped example deck (66, including the `moordynC_*` folders, each run from its own
  folder) with the release `CableDyn_driver.exe`, with no fallback note;
- four `CompMooring = 5` runs;
- the Python wheel in a new conda environment, where it imports as 0.5.0 and runs the release
  driver.

The four runs are:

- a 70 s JONSWAP sea with mixed chains and a cable;
- a 400 s line failure (line 1 breaks at 100 s; the platform drifts 142 m);
- a checkpoint at 30 s with a restart whose last 10 s of output (400 rows) must be
  bit-identical;
- a checkpoint between two mooring steps (`dtM` = 2 `DT`, at 30.025 s) whose restart must
  match the rest of the run (198 rows) bit for bit.

The model inputs were rebuilt from the r-test revision above. All checks passed on the
preflight assets and on the final assets. The Windows wheel of the PyPI preflight, installed into
a new conda environment, passed `release/smoke_test_wheel.py` (library, driver, build x86-64-v3).

## Python distribution

The PyPI distribution is built by `.github/workflows/wheels.yml`; each wheel is installed into a
clean environment and smoke-tested on its own platform (the library and the driver it carries
load and run a deck, and the driver reports the expected build). The preflight run (47227353390,
on `e807c2b`) built the files below for the TestPyPI upload; the release run rebuilds them from
the tag before the upload.

| File | SHA-256 (preflight) |
| --- | --- |
| `cabledyn-0.5.0.tar.gz` | `2dbf3d79c0cea2a3c614ac5ba757a27a04ef6a0281ce1c3e3b11907de68636ee` |
| `cabledyn-0.5.0-py3-none-win_amd64.whl` | `155d76bbe168c2d43b9dcc3e4f79d9e67c16685e92b9e51100e2394e0ee149d9` |
| `cabledyn-0.5.0-py3-none-macosx_15_0_arm64.whl` | `764854f0bc0b759b98efe1f988d1db95426154eb8180d527584f1630d949af57` |
| `cabledyn-0.5.0-py3-none-manylinux_2_27_x86_64.manylinux_2_28_x86_64.whl` | `6188f9853fcc2785ed0da5c7fa1d9b168438430e728687b96f62bcf711f8dead` |

## Assets

| File | SHA-256 |
| --- | --- |
| `CableDyn_driver.exe` | `4dfb4f963807d4f99cfddd404d0de28d587b58d77932a271aa74a3ee56fefa07` |
| `openfast.exe` | `2032cf7927d8d3c66d04f262be909f7feb542e2b1321c97adefb6aab1f10e876` |
| `cabledyn-0.5.0-py3-none-any.whl` | `24fa4e652846bafe763dba0a9920c557791d55b246369baf94bd53aa0c395f52` |
| `cabledyn-0.5.0.tar.gz` | `f34825dce6314ba65f6981a979b862cdad238f81e0d3a3f7d6cec63e4b6fc1cf` |
