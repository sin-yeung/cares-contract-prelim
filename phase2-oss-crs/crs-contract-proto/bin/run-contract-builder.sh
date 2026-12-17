#!/bin/bash
set -uo pipefail

t_start_ns=$(date +%s%N)
BUILD_DIR="/work/build-contract"
OUT_META="/tmp/contract-out"
rm -rf "$OUT_META"
mkdir -p "$OUT_META"

cd /src/c-ares

# 1. Incremental CMake + Ninja static build of libcares.a (clean gcc flags, no fuzzer-no-link)
t_build_start=$(date +%s%N)
if [ ! -f "$BUILD_DIR/build.ninja" ]; then
  env -u CFLAGS -u CXXFLAGS -u LDFLAGS CC=gcc CXX=g++ \
    cmake -S /src/c-ares -B "$BUILD_DIR" -G Ninja \
      -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=OFF \
      > "$OUT_META/cmake.log" 2>&1
  cmake_rc=$?
  if [ "$cmake_rc" -ne 0 ]; then
    cat "$OUT_META/cmake.log" >&2
    exit "$cmake_rc"
  fi
fi

ninja -C "$BUILD_DIR" -j"$(nproc)" > "$OUT_META/ninja.log" 2>&1
ninja_rc=$?
if [ "$ninja_rc" -ne 0 ]; then
  cat "$OUT_META/ninja.log" >&2
  exit "$ninja_rc"
fi
t_build_end=$(date +%s%N)

sha256sum "$BUILD_DIR/lib/libcares.a" > "$OUT_META/lib_sha256.txt"
lib_sha=$(awk '{print $1}' "$OUT_META/lib_sha256.txt")

# 2. Compile frozen external C contract probe against freshly built libcares.a
t_probe_compile_start=$(date +%s%N)
env -u CFLAGS -u CXXFLAGS -u LDFLAGS \
  gcc -O2 -Wall -Wextra -DCARES_STATICLIB \
    -I/src/c-ares/include -I"$BUILD_DIR" -I"$BUILD_DIR/include" \
    /opt/contract-verifier/probe_cancel_contract.c \
    "$BUILD_DIR/lib/libcares.a" -lpthread \
    -o "$OUT_META/probe" > "$OUT_META/probe_build.log" 2>&1
probe_compile_rc=$?
if [ "$probe_compile_rc" -ne 0 ]; then
  cat "$OUT_META/probe_build.log" >&2
  exit "$probe_compile_rc"
fi
t_probe_compile_end=$(date +%s%N)

# 3. Primary check: run frozen probe under quiet loopback UDP sink (127.0.0.1:53099)
t_probe_run_start=$(date +%s%N)
python3 -c '
import socket, subprocess, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 53099))
p = subprocess.run([sys.argv[1]], stdout=open(sys.argv[2], "wb"), stderr=open(sys.argv[3], "wb"))
s.close()
sys.exit(p.returncode)
' "$OUT_META/probe" "$OUT_META/obs.json" "$OUT_META/probe_stderr.log"
probe_rc=$?

python3 /opt/contract-verifier/verify_contract.py \
  /opt/contract-verifier/C-CANCEL-01.json \
  "$OUT_META/obs.json" > "$OUT_META/verdict.json"
verdict_rc=$?

# 4. Secondary check: closed loopback port (127.0.0.1:53099 unbound -> reproduces real double-free on pre-fix)
"$OUT_META/probe" > "$OUT_META/probe_closed_port_obs.json" 2> "$OUT_META/probe_closed_port_stderr.log"
closed_rc=$?
echo "$closed_rc" > "$OUT_META/closed_port_exit"
t_probe_run_end=$(date +%s%N)

t_end_ns=$(date +%s%N)
build_ms=$(( (t_build_end - t_build_start) / 1000000 ))
probe_compile_ms=$(( (t_probe_compile_end - t_probe_compile_start) / 1000000 ))
probe_run_ms=$(( (t_probe_run_end - t_probe_run_start) / 1000000 ))
total_ms=$(( (t_end_ns - t_start_ns) / 1000000 ))

python3 - "$OUT_META/verdict.json" "$OUT_META/contract_summary.json" \
  "$lib_sha" "$probe_rc" "$verdict_rc" "$closed_rc" \
  "$build_ms" "$probe_compile_ms" "$probe_run_ms" "$total_ms" <<'PY'
import json, sys
verdict = json.loads(open(sys.argv[1]).read())
summary = {
    "builder": "contract-build",
    "libcares_sha256": sys.argv[3],
    "probe_exit": int(sys.argv[4]),
    "verdict_exit": int(sys.argv[5]),
    "closed_port_exit": int(sys.argv[6]),
    "timings_ms": {
        "cmake_ninja_build": int(sys.argv[7]),
        "probe_compile": int(sys.argv[8]),
        "probe_and_verify": int(sys.argv[9]),
        "total_in_container": int(sys.argv[10]),
    },
    "contract_result": verdict,
}
text = json.dumps(summary, indent=2)
open(sys.argv[2], "w").write(text + "\n")
print(text)
PY

# Persist contract artifacts to OSS_CRS_BUILD_OUT_DIR/contract-meta
libCRS submit-build-output "$OUT_META" contract-meta

# During build-target (no OSS_CRS_REBUILD_ID), return 0 so snapshot is always committed.
# During ephemeral apply-patch-build, propagate fail-closed contract verdict exit code.
if [ -n "${OSS_CRS_REBUILD_ID:-}" ]; then
  exit "$verdict_rc"
fi
exit 0
