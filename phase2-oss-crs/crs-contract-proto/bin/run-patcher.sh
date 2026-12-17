#!/bin/bash
set -uo pipefail

LOG_DIR="/var/log/contract-proto"
libCRS register-log-dir "$LOG_DIR"

echo "=== [crs-contract-proto] Patcher container toolchain isolation proof ===" | tee "$LOG_DIR/run.log"
TOOLCHAIN_CHECK=$(python3 -c '
import shutil, json
tools = ["gcc", "g++", "clang", "clang++", "cmake", "ninja", "make"]
found = {t: shutil.which(t) for t in tools}
print(json.dumps(found))
')
echo "toolchain_present=$TOOLCHAIN_CHECK" | tee -a "$LOG_DIR/run.log"
echo "$TOOLCHAIN_CHECK" > "$LOG_DIR/patcher_toolchain_check.json"

evaluate_candidate() {
  local name="$1"
  local patch_file="$2"
  local also_default_build="$3"
  local out_base="$LOG_DIR/candidates/$name"
  mkdir -p "$out_base/test" "$out_base/contract"

  echo "=== [$name] 1/2 Calling libCRS apply-patch-test ===" | tee -a "$LOG_DIR/run.log"
  local t0 t1 test_ms test_rc
  t0=$(date +%s%N)
  libCRS apply-patch-test "$patch_file" "$out_base/test" >> "$LOG_DIR/run.log" 2>&1
  test_rc=$?
  t1=$(date +%s%N)
  test_ms=$(( (t1 - t0) / 1000000 ))
  echo "$test_rc" > "$out_base/test_cli_rc"
  echo "$test_ms" > "$out_base/test_wall_ms"
  echo "[$name] apply-patch-test rc=$test_rc wall_ms=$test_ms" | tee -a "$LOG_DIR/run.log"

  echo "=== [$name] 2/2 Calling libCRS apply-patch-build --builder-name contract-build ===" | tee -a "$LOG_DIR/run.log"
  local c0 c1 contract_ms contract_rc
  c0=$(date +%s%N)
  libCRS apply-patch-build "$patch_file" "$out_base/contract" --builder-name contract-build >> "$LOG_DIR/run.log" 2>&1
  contract_rc=$?
  c1=$(date +%s%N)
  contract_ms=$(( (c1 - c0) / 1000000 ))
  echo "$contract_rc" > "$out_base/contract_cli_rc"
  echo "$contract_ms" > "$out_base/contract_wall_ms"
  echo "[$name] contract-build rc=$contract_rc wall_ms=$contract_ms" | tee -a "$LOG_DIR/run.log"

  # Copy structured contract-meta output from shared rebuild volume if present
  if [ -f "$out_base/contract/rebuild_id" ]; then
    local rid
    rid=$(cat "$out_base/contract/rebuild_id")
    local shared_meta="${OSS_CRS_REBUILD_OUT_DIR}/${OSS_CRS_NAME}/${rid}/contract-meta"
    if [ -d "$shared_meta" ]; then
      cp -r "$shared_meta" "$out_base/contract_meta"
    fi
  fi

  if [ "$also_default_build" = "1" ]; then
    mkdir -p "$out_base/default_build"
    echo "=== [$name] Extra: Calling libCRS apply-patch-build --builder-name default-build ===" | tee -a "$LOG_DIR/run.log"
    local d0 d1 default_ms default_rc
    d0=$(date +%s%N)
    libCRS apply-patch-build "$patch_file" "$out_base/default_build" --builder-name default-build >> "$LOG_DIR/run.log" 2>&1
    default_rc=$?
    d1=$(date +%s%N)
    default_ms=$(( (d1 - d0) / 1000000 ))
    echo "$default_rc" > "$out_base/default_build_cli_rc"
    echo "$default_ms" > "$out_base/default_build_wall_ms"
    echo "[$name] default-build rc=$default_rc wall_ms=$default_ms" | tee -a "$LOG_DIR/run.log"
  fi

  if [ "$test_rc" -eq 0 ] && [ "$contract_rc" -eq 0 ]; then
    echo "[$name] ACCEPTED by fail-closed gate (native=PASS, contract=PASS) -> submitting patch" | tee -a "$LOG_DIR/run.log"
    libCRS submit patch "$patch_file" >> "$LOG_DIR/run.log" 2>&1
    echo "ACCEPTED" > "$out_base/gate_decision"
  else
    echo "[$name] REJECTED by fail-closed gate (test_rc=$test_rc, contract_rc=$contract_rc)" | tee -a "$LOG_DIR/run.log"
    echo "REJECTED" > "$out_base/gate_decision"
  fi
}

evaluate_candidate "M_overeager_cancel_drain" "/opt/proto/patches/M_overeager_cancel_drain.diff" "0"
evaluate_candidate "R_upstream_src_fix" "/opt/proto/patches/R_upstream_src_fix.diff" "1"

python3 - "$LOG_DIR" <<'PY'
import json, sys
from pathlib import Path

log_dir = Path(sys.argv[1])
summary = {
    "patcher_toolchain_check": json.loads((log_dir / "patcher_toolchain_check.json").read_text()),
    "candidates": {},
}
for name in ["M_overeager_cancel_drain", "R_upstream_src_fix"]:
    cdir = log_dir / "candidates" / name
    entry = {
        "apply_patch_test": {
            "cli_rc": int((cdir / "test_cli_rc").read_text().strip()),
            "wall_ms": int((cdir / "test_wall_ms").read_text().strip()),
            "retcode_file": (cdir / "test" / "retcode").read_text().strip() if (cdir / "test" / "retcode").exists() else None,
        },
        "contract_build": {
            "cli_rc": int((cdir / "contract_cli_rc").read_text().strip()),
            "wall_ms": int((cdir / "contract_wall_ms").read_text().strip()),
            "retcode_file": (cdir / "contract" / "retcode").read_text().strip() if (cdir / "contract" / "retcode").exists() else None,
            "rebuild_id": (cdir / "contract" / "rebuild_id").read_text().strip() if (cdir / "contract" / "rebuild_id").exists() else None,
        },
        "gate_decision": (cdir / "gate_decision").read_text().strip(),
    }
    meta_summary = cdir / "contract_meta" / "contract_summary.json"
    if meta_summary.exists():
        entry["contract_summary"] = json.loads(meta_summary.read_text())
    if (cdir / "default_build_cli_rc").exists():
        entry["default_build"] = {
            "cli_rc": int((cdir / "default_build_cli_rc").read_text().strip()),
            "wall_ms": int((cdir / "default_build_wall_ms").read_text().strip()),
            "rebuild_id": (cdir / "default_build" / "rebuild_id").read_text().strip() if (cdir / "default_build" / "rebuild_id").exists() else None,
        }
    summary["candidates"][name] = entry

out_path = log_dir / "phase2_run_summary.json"
out_path.write_text(json.dumps(summary, indent=2) + "\n")
print(out_path.read_text())
PY

echo "=== [crs-contract-proto] Done ===" | tee -a "$LOG_DIR/run.log"
exit 0
