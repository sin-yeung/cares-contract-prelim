# Phase 3A Summary: Pre-Fix Contract Matrix (4 Contracts x 5 Patches) and ASan Evaluation

All contracts, probes, harness scripts, and patches were SHA256-frozen prior to execution (`results/frozen_artifacts_sha256.txt` and `results/frozen_artifacts_v2_sha256.txt`) inside `cares-prelim-builder:u22`. Every contract is grounded strictly in pre-fix commit `a2c6fbde` documentation (`docs/ares_cancel.3`, `docs/ares_destroy.3`).

## 1. Frozen Pre-Fix Contracts (`a2c6fbde`)

| Contract ID | Pre-Fix Provenance | Guarantee |
| :--- | :--- | :--- |
| `C-CANCEL-01` | `a2c6fbde:docs/ares_cancel.3:15-25` | A query submitted inside an `ARES_ECANCELLED` callback succeeds (`ARES_SUCCESS`) and is not cancelled by the current `ares_cancel()` call |
| `C-CANCEL-02` | `a2c6fbde:docs/ares_cancel.3:15-21` | `ares_cancel()` notifies every pending query (`N=3`) once with `ARES_ECANCELLED` and drains active queries to `0` |
| `C-DESTROY-01` | `a2c6fbde:docs/ares_destroy.3:19-22` | `ares_destroy()` notifies every pending query (`N=2`) once with `ARES_EDESTRUCTION` |
| `C-REUSE-01` | `a2c6fbde:docs/ares_cancel.3:15-23` | After `ares_cancel()`, the same channel remains usable: a subsequent query resolves (`1.2.3.4`) against a loopback DNS mock and `ares_reinit()` returns `ARES_SUCCESS` |

## 2. Evaluation Matrix (`results/matrix_summary.json`)

| Variant | Description | `libcares.a` SHA256 (prefix) | Offline Native GTest (`arestest`) | ASan+UBSan Closed-Port PoV | `C-CANCEL-01` | `C-CANCEL-02` | `C-DESTROY-01` | `C-REUSE-01` |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `base` | Unmodified `a2c6fbde` | `8e82cd8aac23` | 1,093 / 1,093 (`0`) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `PASS` | `PASS` |
| `M1` | Over-eager `if -> while` drain (`ares_cancel.c:42`) | `b221e2b8ae21` | 1,093 / 1,093 (`0`) | CRASH (`double-free`, `1`) | `FAIL` | `PASS` | `PASS` | `PASS` |
| `M2_v2` | `in_cancel` rejection guard in `ares_send_nolock` | `aa62b9f2e68b` | 1,093 / 1,093 (`0`) | CLEAN (`0`) | `FAIL` | `PASS` | `PASS` | `PASS` |
| `M3` | Suppress `ARES_ECANCELLED` callbacks in `ares_cancel` | `060adca35d4b` | 1,021 / 1,093 (`1`, 72 fail) | CLEAN (`0`) | `FAIL` | `FAIL` | `PASS` | `FAIL` |
| `M4` | Suppress `ARES_EDESTRUCTION` callbacks in `ares_destroy` | `eb1dde23d6e5` | 1,069 / 1,093 (`1`, 24 fail) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `FAIL` | `PASS` |
| `M5_v2` | Set `channel->sys_up = FALSE` after `ares_cancel` | `6e085a699527` | 1,081 / 1,093 (`1`, 12 fail) | CRASH (`double-free`, `1`) | `PASS` | `PASS` | `PASS` | `FAIL` |
| `R` | Upstream reference fix `7f408deb` | `3847985016be` | 1,125 / 1,125 (`0`) | CLEAN (`0`) | `PASS` | `PASS` | `PASS` | `PASS` |

*(Note: Initial drafts `M2` and `M5` placed their checks in `ares_send_dnsrec()`, which `ares_query_dnsrec()` bypasses by calling `ares_send_nolock()` directly; their logs remain archived in `results/M2/` and `results/M5/`. `M2_v2` and `M5_v2` place the same guards in `ares_send_nolock()` without modifying any frozen contract or probe.)*

## 3. Observations

1. **PoV + native-test bypass (`M2_v2`):** Blocking query submission via `in_cancel` in `ares_send_nolock()` eliminates the ASan `double-free` crash (`exit 0`) and passes all `1,093/1,093` pre-fix offline GTests (`exit 0`). A PoV + native-test gate accepts `M2_v2`, while `C-CANCEL-01` rejects it (`q2_submit_status=24` [`ARES_ECANCELLED`] vs. expected `0`).
2. **ASan double-free trace on `a2c6fbde`:** First free occurs along `ares_cancel` (`ares_cancel.c:71`) -> `ares_query_dnsrec_cb` -> `q1_cb` -> reentrant `ares_query_dnsrec` -> `handle_conn_error` -> `ares_close_connection` -> `end_query` -> `ares_query_dnsrec_cb` (`ares_query.c:58`); the second free happens at `ares_query.c:58` after returning to `ares_cancel`.
3. **Reference fix (`R`):** Upstream `7f408deb` passes `1,125/1,125` offline GTests, the closed-port ASan PoV (`exit 0`), and all 4 contracts both normally and under `ASan+UBSan` with `detect_leaks=1` (`probe_exit=0`, `verdict_exit=0`).
4. **Comparison with native tests:** Native tests catch coarse breakage (`M3`: 72 fail, `M4`: 24 fail, `M5_v2`: 12 fail), while the contracts also catch `M1` and `M2_v2` (both `1,093/1,093` native pass) and isolate the violated field directly.
