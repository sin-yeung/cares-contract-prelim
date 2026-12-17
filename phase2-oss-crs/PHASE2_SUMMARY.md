# Phase 2 Summary: `oss-crs` Integration and Custom Contract Builder Prototype

Executed against unmodified `oss-crs` (`39592dcb`) using a pinned `a2c6fbde` OSS-Fuzz-compatible target (`phase2-oss-crs/target-cares-a2c6fbde`) and a two-builder prototype CRS (`phase2-oss-crs/crs-contract-proto`).

## 1. Setup Validation

- **Compiler-free patcher container:** `oss-crs-runner:crs-contract-proto-patcher-c6b31976b36f` (345 MB) was checked at startup via `shutil.which`; `gcc`, `g++`, `clang`, `clang++`, `cmake`, `ninja`, and `make` were all absent (`null`).
- **Multi-builder routing via `builder-sidecar`:** `crs.yaml` declares both `default-build` and `contract-build` under `target_build_phase`. During `oss-crs run`, the patcher invoked `libCRS apply-patch-test`, `libCRS apply-patch-build --builder-name contract-build`, and `libCRS apply-patch-build --builder-name default-build` in the same run.

## 2. End-to-End Results (`oss-crs run --incremental-build`, `run-id: phase2-incr-5cd653`)

| Candidate Patch | `apply-patch-test` (`retcode` / sidecar ms / wall ms) | Native GTest | `contract-build` (`retcode` / sidecar ms / wall ms / in-container ms) | Closed-Port Exit | `default-build` (sidecar ms / wall ms) | Gate Decision | Submitted (`libCRS submit patch`) |
| :--- | :---: | :--- | :---: | :---: | :---: | :---: | :---: |
| `M_overeager_cancel_drain` (1-line `if -> while`) | `0` / `93,081` / `94,513` | 1,093 / 1,093 PASS | `1` (`FAIL`) / `1,384` / `2,417` / `339` | `134` (`SIGABRT`) | N/A | `REJECTED` | No |
| `R_upstream_src_fix` (`a2c6fbde..7f408deb` `src/`+`include/` only) | `0` / `98,535` / `99,276` | 1,093 / 1,093 PASS | `0` (`PASS`) / `2,218` / `3,417` / `1,411` | `0` (clean) | `4,443` / `5,460` (`rc=0`) | `ACCEPTED` | Yes (`Patches: 1`) |

### Latency Breakdown
- **Contract builder cold vs. incremental:**
  - Cold in-container (`build-target`): `11,441 ms` (`cmake_ninja_build=11,218 ms`, `probe_compile=68 ms`, `probe_and_verify=127 ms`)
  - Incremental single-file patch `M`: `339 ms` in-container (`cmake_ninja_build=181 ms`, `probe_compile=66 ms`, `probe_and_verify=70 ms`; 33.7x speedup), `1,384 ms` sidecar total.
  - Incremental multi-file fix `R`: `1,411 ms` in-container (`cmake_ninja_build=1,276 ms`, `probe_compile=64 ms`, `probe_and_verify=57 ms`; 8.1x speedup), `2,218 ms` sidecar total.
- **Overhead vs. native tests:** `contract-build` took `1.38s`-`2.22s` sidecar time vs. `93.1s`-`98.5s` for `apply-patch-test` (44x-67x faster; 1.5%-2.3% overhead).
- **`apply-patch-test` cold vs. incremental (`phase2-cold-36a58d` vs. `phase2-incr-5cd653`):** Cold `130.8s` (`M`) / `122.3s` (`R`) vs. incremental `93.1s` (`M`) / `98.5s` (`R`).

## 3. Upstream `oss-crs` / `oss-fuzz` Notes
1. **Incremental/cold `build_id` mismatch (`39592dcb`):** When `build-target` runs with `--incremental-build`, `oss-crs` commits `oss-crs-snapshot:build-*` and deletes the un-snapshotted `oss-crs-builder:*` tag. Running `oss-crs run` without `--incremental-build` against that `build_id` passes pre-flight build-output checks (`OK Check build outputs`) but fails inside `builder-sidecar` with Docker `404 No such image: oss-crs-builder:...`.
2. **`oss-fuzz/projects/c-ares/run_tests.sh`:** The upstream script assumes a pre-configured autotools build tree (`cd $SRC/c-ares/test && make test`) and runs unfiltered tests including `*Live*`/`*Container*`. The isolated target handles fresh/incremental builds with `--gtest_filter=-*Live*:*Container*`.
