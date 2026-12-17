# c-ares Pre-Fix Lifecycle Contract Verification and `oss-crs` Builder Prototype

Preliminary study and prototype code for contract-guided patch verification on stateful C libraries in OpenSSF `oss-crs`.

> **Scope:** All experiments in this repository were run locally with controlled, SHA256-frozen candidate diffs (no LLM repair agent was invoked). Build digests, exit codes, GoogleTest counts, ASan traces, `builder-sidecar` metrics, and contract verdicts come from actual container runs and `oss-crs` (`39592dcb`).

## Summary

- **Temporal audit (`a2c6fbde -> 7f408deb`):** Upstream commit `7f408deb` (*"ares_cancel/ares_destroy: detach queries before running user callbacks"*) added `+1,068` lines to `test/ares-test-mock.cc` (32 new offline GoogleTest cases) and `+86/-1` lines across 5 manpages. Neither `CancelCallbackQuery` nor `CancelReentrant` existed in `a2c6fbde`.
- **Pre-fix contract matrix (`phase3a-matrix/`):** Using 4 contracts grounded strictly in `a2c6fbde` manpages (`docs/ares_cancel.3`, `docs/ares_destroy.3`), we evaluated 5 controlled shallow patches (`M1`-`M5_v2`), `base`, and upstream fix `R` (`7f408deb`) under offline GoogleTest and ASan/UBSan. Patch `M2_v2` (an `in_cancel` rejection guard in `ares_send_nolock`) eliminated the closed-port ASan `double-free` (`exit 0`) and passed all `1,093/1,093` pre-fix offline tests (`exit 0`), but was rejected by `C-CANCEL-01` (`q2_submit_status=24` vs. expected `0`). Upstream `R` passed `1,125/1,125` offline tests, the ASan PoV, and all 4 contracts under ASan+UBSan+LSan (`detect_leaks=1`).
- **`oss-crs` multi-builder prototype (`phase2-oss-crs/`):** A prototype CRS (`crs-contract-proto`) with two builders (`default-build`, `contract-build`) and a compiler-free `patcher` container (345 MB) was run end-to-end under unmodified `oss-crs` (`39592dcb`). With `--incremental-build`, `contract-build` took `1.38s` (`M`, rejected) and `2.22s` (`R`, accepted and submitted as `Patches: 1`), compared to `93.1s`-`98.5s` for `apply-patch-test`.

---

## 1. Temporal Audit and Single-Contract Baseline (`a2c6fbde` -> `7f408deb`)

### Target Commits (`c-ares/c-ares`)
- **Pre-fix parent (`base`):** `a2c6fbdecc35489c97217eb20cc0780277fef68f` (`a2c6fbde`)
- **Upstream reference fix (`R`):** `7f408deb128fbdcce78122322734ffaa01cad9ae` (`7f408deb`)

### Temporal Diff Audit ([`results/temporal_diff_audit.txt`](results/temporal_diff_audit.txt))
| Metric | Observation |
| :--- | :--- |
| Overall diff (`a2c6fbde..7f408deb`) | `15 files changed, 1959 insertions(+), 64 deletions(-)` |
| `test/ares-test-mock.cc` diff | `+1,068` / `-0` lines |
| `TEST_P(` / `TEST_F(` in `test/ares-test-mock.cc` | `a2c6fbde`: `86` `TEST_P`, `0` `TEST_F` -> `7f408deb`: `97` `TEST_P`, `10` `TEST_F` |
| `docs/*.3` diff | `+86` / `-1` lines across 5 manpages (`ares_cancel.3` +17, `ares_destroy.3` +7, `ares_init_options.3` +15, `ares_set_server_state_callback.3` +30/-1, `ares_set_servers_csv.3` +17) |
| `CancelCallbackQuery` / `CancelReentrant` in `a2c6fbde:test/ares-test-mock.cc` | `0` / `0` occurrences |

### Baseline Comparison (`cares-prelim-builder:u22`, [`results/frozen_artifacts_sha256.txt`](results/frozen_artifacts_sha256.txt))
Contract `C-CANCEL-01` is taken from `a2c6fbde:docs/ares_cancel.3` lines 15-25 (*"If such a callback invocation adds a new request to the channel, that request will not be cancelled by the current invocation of ares_cancel(3)"*). Patch `M` changes `if` to `while` in `src/lib/ares_cancel.c:42`.

| Variant | Commit / Patch | `libcares.a` SHA256 (prefix) | Offline GTest (`arestest`) | `C-CANCEL-01` Verdict (`exit`) | Closed-Port Probe (`127.0.0.1:53099` unbound) |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `base` | `a2c6fbde` (unmodified) | `081786e4cc50` | 1,093 / 1,093 (`0`) | `PASS` (`0`) | `134` (`SIGABRT`, `double free detected in tcache 2`) |
| `M` | `a2c6fbde` + 1-line `if -> while` | `657d8ebeb8ea` | 1,093 / 1,093 (`0`, 2 runs) | `FAIL` (`1`) | `134` (`SIGABRT`, `double free detected in tcache 2`) |
| `R` | `7f408deb` (upstream fix) | `fa2db9db3662` | 1,125 / 1,125 (`0`, 2 runs) | `PASS` (`0`) | `0` (`q2_submit_status=11` `ARES_ECONNREFUSED`) |

---

## 2. `oss-crs` Integration and Custom Contract Builder Prototype (`phase2-oss-crs/`)

Details and raw logs: [`phase2-oss-crs/PHASE2_SUMMARY.md`](phase2-oss-crs/PHASE2_SUMMARY.md), [`phase2-oss-crs/crs-contract-proto/oss-crs/crs.yaml`](phase2-oss-crs/crs-contract-proto/oss-crs/crs.yaml), and [`phase2-oss-crs/results/incr/LOG_DIR/ares_parse_reply_fuzzer/libcrs-sidecar-metrics.jsonl`](phase2-oss-crs/results/incr/LOG_DIR/ares_parse_reply_fuzzer/libcrs-sidecar-metrics.jsonl).

### Setup
- **Pinned target (`phase2-oss-crs/target-cares-a2c6fbde/`):** OSS-Fuzz-compatible `ubuntu-24-04` target pinned to `a2c6fbde`, building both `a2c6fbde` harnesses (`ares_parse_reply_fuzzer`, `ares_create_query_fuzzer`).
- **Prototype CRS (`phase2-oss-crs/crs-contract-proto/`):**
  - `default-build`: Standard OSS-Fuzz ASan + libFuzzer build.
  - `contract-build`: Custom builder invoked via `libCRS apply-patch-build --builder-name contract-build` (`BASE_IMAGE_CONTRACT_BUILD` in `builder-sidecar/server.py`). Rebuilds `libcares.a` incrementally, compiles and runs the frozen probe, evaluates `verify_contract.py`, saves `contract_summary.json`/`verdict.json`, and exits with the verifier status (`0` pass, `1` fail, `2` inconclusive).
  - `patcher` (345 MB, `ubuntu:24.04` + `python3` + offline `oss-crs-deps` `libCRS`): Contains no C/C++ build tools (`gcc`, `g++`, `clang`, `clang++`, `cmake`, `ninja`, `make` all verified absent at runtime).

### Results (`oss-crs run --incremental-build`, `build-id: cares-phase2-86af8c`, `run-id: phase2-incr-5cd653`)
| Candidate Patch | `apply-patch-test` (exit / sidecar ms / wall ms) | Native GTest | `contract-build` (exit / sidecar ms / wall ms / in-container ms) | Closed-Port Exit | `default-build` (sidecar ms) | Gate Decision |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `M_overeager_cancel_drain` | `0` / `93,081` / `94,513` | 1,093 / 1,093 | `1` (`FAIL`) / `1,384` / `2,417` / `339` | `134` | N/A | `REJECTED` |
| `R_upstream_src_fix` (`src/` + `include/` only) | `0` / `98,535` / `99,276` | 1,093 / 1,093 | `0` (`PASS`) / `2,218` / `3,417` / `1,411` | `0` | `4,443` (`rc=0`) | `ACCEPTED` (`Patches: 1`) |

- Cold `contract-build` during `build-target` took `11,441 ms` in-container (`cmake_ninja_build=11,218 ms`, `probe_compile=68 ms`, `probe_and_verify=127 ms`). With `--incremental-build`, single-file patch `M` dropped to `339 ms` in-container (33.7x faster) and multi-file fix `R` dropped to `1,411 ms` (8.1x faster).
- Sidecar latency for `contract-build` (`1.38s`-`2.22s`) was 44x-67x lower than `apply-patch-test` (`93.1s`-`98.5s`), adding 1.5%-2.3% verification overhead per candidate.

### Operational Notes on `oss-crs` (`39592dcb`) and `oss-fuzz/projects/c-ares`
1. **Incremental vs. cold `build_id` behavior:** Running `build-target --incremental-build` commits `oss-crs-snapshot:build-*` and removes the un-snapshotted `oss-crs-builder:*` tag. Running `oss-crs run` without `--incremental-build` against that `build_id` (`run-id: phase2-cold-36a58d`) passes pre-flight build-output checks but fails in `builder-sidecar` with `404 No such image: oss-crs-builder:...`.
2. **`run_tests.sh` in `oss-fuzz/projects/c-ares`:** The upstream script runs `cd $SRC/c-ares/test && make test`, which assumes a pre-configured autotools build tree and includes `*Live*`/`*Container*` tests that fail in offline containers. The isolated target's `run_tests.sh` handles fresh/incremental builds with `--gtest_filter=-*Live*:*Container*`.

---

## 3. Pre-Fix Contract Matrix and ASan Evaluation (`phase3a-matrix/`)

Details: [`phase3a-matrix/PHASE3A_SUMMARY.md`](phase3a-matrix/PHASE3A_SUMMARY.md), [`phase3a-matrix/results/matrix_summary.json`](phase3a-matrix/results/matrix_summary.json), [`phase3a-matrix/results/frozen_artifacts_sha256.txt`](phase3a-matrix/results/frozen_artifacts_sha256.txt), and [`phase3a-matrix/results/frozen_artifacts_v2_sha256.txt`](phase3a-matrix/results/frozen_artifacts_v2_sha256.txt).

### Pre-Fix Contracts (`a2c6fbde`)
- `C-CANCEL-01` (`a2c6fbde:docs/ares_cancel.3:15-25`): A query enqueued from an `ARES_ECANCELLED` callback succeeds and is not cancelled by the current `ares_cancel()` call.
- `C-CANCEL-02` (`a2c6fbde:docs/ares_cancel.3:15-21`): `ares_cancel()` invokes every pending query (`N=3`) callback once with `ARES_ECANCELLED` and drains active queries to `0`.
- `C-DESTROY-01` (`a2c6fbde:docs/ares_destroy.3:19-22`): `ares_destroy()` invokes every pending query (`N=2`) callback once with `ARES_EDESTRUCTION`.
- `C-REUSE-01` (`a2c6fbde:docs/ares_cancel.3:15-23`): After `ares_cancel()`, the same channel remains usable: a subsequent query resolves (`1.2.3.4`) against a loopback UDP DNS mock and `ares_reinit()` returns `ARES_SUCCESS`.

### Evaluation Matrix (`cares-prelim-builder:u22`, Standard + `-fsanitize=address,undefined`)
| Variant | Description | Offline Native GTest | ASan+UBSan Closed-Port PoV | `C-CANCEL-01` | `C-CANCEL-02` | `C-DESTROY-01` | `C-REUSE-01` |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `base` | Unmodified `a2c6fbde` | 1,093 / 1,093 (`0`) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `PASS` | `PASS` |
| `M1` | Over-eager `if -> while` drain (`ares_cancel.c:42`) | 1,093 / 1,093 (`0`) | CRASH (`double-free`, `1`) | `FAIL` | `PASS` | `PASS` | `PASS` |
| `M2_v2` | `in_cancel` rejection guard in `ares_send_nolock` | 1,093 / 1,093 (`0`) | CLEAN (`0`) | `FAIL` | `PASS` | `PASS` | `PASS` |
| `M3` | Suppress `ARES_ECANCELLED` callbacks in `ares_cancel` | 1,021 / 1,093 (`1`, 72 fail) | CLEAN (`0`) | `FAIL` | `FAIL` | `PASS` | `FAIL` |
| `M4` | Suppress `ARES_EDESTRUCTION` callbacks in `ares_destroy` | 1,069 / 1,093 (`1`, 24 fail) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `FAIL` | `PASS` |
| `M5_v2` | Set `channel->sys_up = FALSE` after `ares_cancel` | 1,081 / 1,093 (`1`, 12 fail) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `PASS` | `FAIL` |
| `R` | Upstream reference fix `7f408deb` | 1,125 / 1,125 (`0`) | CLEAN (`0`) | `PASS` (ASan `0`) | `PASS` (ASan `0`) | `PASS` (ASan `0`) | `PASS` (ASan `0`) |

### Key Observations
1. **PoV + native-test bypass (`M2_v2`):** Blocking query submission with `in_cancel` inside `ares_send_nolock()` eliminates the ASan `double-free` crash (`exit 0`) and passes all `1,093/1,093` pre-fix offline GTests (`exit 0`), so a PoV + native-test gate accepts it. `C-CANCEL-01` rejects it (`q2_submit_status=24` [`ARES_ECANCELLED`] vs. expected `0`).
2. **ASan double-free trace on `base`:** First free occurs via `ares_cancel` (`ares_cancel.c:71`) -> `ares_query_dnsrec_cb` -> `q1_cb` -> reentrant `ares_query_dnsrec` -> `handle_conn_error` -> `ares_close_connection` -> `end_query` -> `ares_query_dnsrec_cb` (`ares_query.c:58`); the second free occurs at `ares_query.c:58` upon unwinding back to `ares_cancel`.
3. **Reference fix (`R`):** Passes `1,125/1,125` offline GTests, the closed-port ASan PoV (`exit 0`), and all 4 contracts both normally and under `ASan+UBSan` with `detect_leaks=1` (zero false rejects, zero leaks).
4. **Comparison with native tests:** Native tests already catch coarse regressions (`M3`: 72 fail, `M4`: 24 fail, `M5_v2`: 12 fail), whereas the contract checks additionally catch `M1` and `M2_v2` (both `1,093/1,093` native pass) and provide direct field-level failure diagnostics.

---

## 4. Repository Layout

- Baseline (`a2c6fbde` vs. `M` vs. `R`): `contracts/`, `probes/`, `patches/`, `verify_contract.py`, `Dockerfile`, `run_experiment.sh`, `results/`
- `oss-crs` prototype: `phase2-oss-crs/target-cares-a2c6fbde/`, `phase2-oss-crs/crs-contract-proto/`, `phase2-oss-crs/compose.yaml`, `phase2-oss-crs/results/`, `phase2-oss-crs/PHASE2_SUMMARY.md`
- Matrix & ASan study: `phase3a-matrix/contracts/`, `phase3a-matrix/probes/`, `phase3a-matrix/patches/`, `phase3a-matrix/run_probe_harness.py`, `phase3a-matrix/run_phase3a.sh`, `phase3a-matrix/run_phase3a_v2.sh`, `phase3a-matrix/results/`, `phase3a-matrix/PHASE3A_SUMMARY.md`

---

## 5. Next Steps

1. Evaluate LLM-generated patch candidates (`crs-claude-code` baselines vs. contract-guided repair under matched LLM/time budgets) in `oss-crs`.
2. Extend the contract adapter to additional stateful C client libraries (e.g., `libcurl`, `libssh2`).
