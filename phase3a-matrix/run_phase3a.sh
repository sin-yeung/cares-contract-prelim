#!/usr/bin/env bash
set -uo pipefail

cd /work/phase3a-matrix

echo "=== Verifying frozen Phase 3A artifacts SHA256 ==="
sha256sum -c results/frozen_artifacts_sha256.txt || exit 1

VARIANTS=(base M1 M2 M3 M4 M5 R)
CONTRACTS=(C-CANCEL-01 C-CANCEL-02 C-DESTROY-01 C-REUSE-01)

declare -A PROBE_SRC=(
  ["C-CANCEL-01"]="probes/probe_cancel_contract.c"
  ["C-CANCEL-02"]="probes/probe_cancel_multi.c"
  ["C-DESTROY-01"]="probes/probe_destroy_notify.c"
  ["C-REUSE-01"]="probes/probe_post_cancel_reuse.c"
)
declare -A PROBE_MODE=(
  ["C-CANCEL-01"]="sink"
  ["C-CANCEL-02"]="sink"
  ["C-DESTROY-01"]="sink"
  ["C-REUSE-01"]="dnsmock"
)
declare -A PROBE_PORT=(
  ["C-CANCEL-01"]="53099"
  ["C-CANCEL-02"]="53098"
  ["C-DESTROY-01"]="53097"
  ["C-REUSE-01"]="53096"
)

for tag in "${VARIANTS[@]}"; do
  mkdir -p "results/$tag"

  echo "=== [$tag] 1/4 Building standard static lib + tests ==="
  rm -rf "build-$tag"
  {
    cmake -S "src-$tag" -B "build-$tag" -G Ninja \
      -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=ON
    ninja -C "build-$tag" -j4
  } > "results/$tag/build.log" 2>&1
  echo $? > "results/$tag/build.exit"
  if [ "$(cat results/$tag/build.exit)" -ne 0 ]; then
    echo "ERROR: standard build failed for $tag" >&2
    tail -n 30 "results/$tag/build.log" >&2
    exit 1
  fi
  sha256sum "build-$tag/lib/libcares.a" > "results/$tag/lib_sha256.txt"

  echo "=== [$tag] 2/4 Running offline native GoogleTest ==="
  "./build-$tag/bin/arestest" --gtest_filter=-*Live*:*Container* > "results/$tag/native.log" 2>&1
  echo $? > "results/$tag/native.exit"

  echo "=== [$tag] 3/4 Running 4 frozen pre-fix contracts ==="
  for cid in "${CONTRACTS[@]}"; do
    cdir="results/$tag/$cid"
    mkdir -p "$cdir"
    gcc -O2 -Wall -Wextra -DCARES_STATICLIB \
      -I"src-$tag/include" -I"build-$tag" -I"build-$tag/include" \
      "${PROBE_SRC[$cid]}" "build-$tag/lib/libcares.a" -lpthread \
      -o "$cdir/probe" > "$cdir/probe_build.log" 2>&1
    if [ $? -ne 0 ]; then
      echo "ERROR: probe compile failed for $tag/$cid" >&2
      cat "$cdir/probe_build.log" >&2
      exit 1
    fi
    python3 run_probe_harness.py "${PROBE_MODE[$cid]}" "${PROBE_PORT[$cid]}" \
      "$cdir/obs.json" "$cdir/probe_stderr.log" "$cdir/probe"
    echo $? > "$cdir/probe.exit"
    python3 verify_contract.py "contracts/$cid.json" "$cdir/obs.json" > "$cdir/verdict.json"
    echo $? > "$cdir/verdict.exit"
  done

  echo "=== [$tag] 4/4 Building ASan+UBSan static lib & running closed-port PoV + ASan contract checks ==="
  rm -rf "build-asan-$tag"
  {
    cmake -S "src-$tag" -B "build-asan-$tag" -G Ninja \
      -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=OFF \
      -DCMAKE_C_FLAGS="-O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined"
    ninja -C "build-asan-$tag" -j4
  } > "results/$tag/asan_build.log" 2>&1
  echo $? > "results/$tag/asan_build.exit"
  if [ "$(cat results/$tag/asan_build.exit)" -ne 0 ]; then
    echo "ERROR: ASan build failed for $tag" >&2
    tail -n 30 "results/$tag/asan_build.log" >&2
    exit 1
  fi

  gcc -O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -Wall -Wextra -DCARES_STATICLIB \
    -I"src-$tag/include" -I"build-asan-$tag" -I"build-asan-$tag/include" \
    probes/probe_cancel_contract.c "build-asan-$tag/lib/libcares.a" -lpthread \
    -o "results/$tag/probe_asan_pov" > "results/$tag/asan_pov_build.log" 2>&1

  # Closed-port PoV under ASan (no UDP sink on 127.0.0.1:53099)
  ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=1:print_stacktrace=1" \
    "./results/$tag/probe_asan_pov" > "results/$tag/asan_pov_stdout.log" 2> "results/$tag/asan_pov_stderr.log"
  echo $? > "results/$tag/asan_pov.exit"

  # For R, also verify all 4 contracts cleanly under ASan+UBSan (with leak detection enabled)
  if [ "$tag" = "R" ]; then
    for cid in "${CONTRACTS[@]}"; do
      cdir="results/$tag/${cid}_asan"
      mkdir -p "$cdir"
      gcc -O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -Wall -Wextra -DCARES_STATICLIB \
        -I"src-$tag/include" -I"build-asan-$tag" -I"build-asan-$tag/include" \
        "${PROBE_SRC[$cid]}" "build-asan-$tag/lib/libcares.a" -lpthread \
        -o "$cdir/probe" > "$cdir/probe_build.log" 2>&1
      ASAN_OPTIONS="detect_leaks=1:halt_on_error=1" \
        python3 run_probe_harness.py "${PROBE_MODE[$cid]}" "${PROBE_PORT[$cid]}" \
          "$cdir/obs.json" "$cdir/probe_stderr.log" "$cdir/probe"
      echo $? > "$cdir/probe.exit"
      python3 verify_contract.py "contracts/$cid.json" "$cdir/obs.json" > "$cdir/verdict.json"
      echo $? > "$cdir/verdict.exit"
    done
  fi
done

echo "=== Generating Phase 3A Summary Matrix ==="
python3 - <<'PY'
import json, re
from pathlib import Path

variants = ["base", "M1", "M2", "M3", "M4", "M5", "R"]
contracts = ["C-CANCEL-01", "C-CANCEL-02", "C-DESTROY-01", "C-REUSE-01"]
rows = {}

for v in variants:
    vdir = Path("results") / v
    native_exit = int((vdir / "native.exit").read_text().strip())
    native_log = (vdir / "native.log").read_text(errors="replace")
    m_pass = re.search(r"\[\s+PASSED\s+\]\s+(\d+)\s+tests", native_log)
    m_fail = re.search(r"\[\s+FAILED\s+\]\s+(\d+)\s+tests", native_log)
    m_ran = re.search(r"\[==========\]\s+(\d+)\s+tests from", native_log)
    asan_exit = int((vdir / "asan_pov.exit").read_text().strip())
    asan_err = (vdir / "asan_pov_stderr.log").read_text(errors="replace")
    asan_summary = ""
    for line in asan_err.splitlines():
        if "ERROR: AddressSanitizer:" in line or "SUMMARY:" in line or "runtime error:" in line:
            asan_summary = line.strip()
            if "ERROR: AddressSanitizer:" in line:
                break

    c_results = {}
    for cid in contracts:
        vd = json.loads((vdir / cid / "verdict.json").read_text())
        c_results[cid] = {
            "verdict": vd["verdict"],
            "exit": int((vdir / cid / "verdict.exit").read_text().strip()),
            "violations": vd.get("violations", {}),
        }

    rows[v] = {
        "lib_sha256": (vdir / "lib_sha256.txt").read_text().split()[0][:12],
        "native_exit": native_exit,
        "native_passed": int(m_pass.group(1)) if m_pass else None,
        "native_failed": int(m_fail.group(1)) if m_fail else 0,
        "native_total": int(m_ran.group(1)) if m_ran else None,
        "asan_pov_exit": asan_exit,
        "asan_pov_summary": asan_summary or ("CLEAN" if asan_exit == 0 else f"exit={asan_exit}"),
        "contracts": c_results,
    }

Path("results/matrix_summary.json").write_text(json.dumps(rows, indent=2) + "\n")
print(json.dumps(rows, indent=2))
PY
echo "PHASE 3A COMPLETED."
