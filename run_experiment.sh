#!/usr/bin/env bash
set -uo pipefail

REUSE_BUILDS=0
if [ "${1:-}" = "--reuse-builds" ]; then
  REUSE_BUILDS=1
fi

echo "=== Verifying frozen artifacts SHA256 ==="
sha256sum -c results/frozen_artifacts_sha256.txt || exit 1

if ! grep -q "Container Toolchain (cares-prelim-builder:u22)" results/env_info.txt 2>/dev/null; then
  {
    echo ""
    echo "=== Container Toolchain (cares-prelim-builder:u22) ==="
    gcc --version | head -n 1
    g++ --version | head -n 1
    cmake --version | head -n 1
    ninja --version
    python3 --version
  } >> results/env_info.txt
fi

for tag in base M R; do
  mkdir -p "results/$tag"

  if [ "$REUSE_BUILDS" -eq 0 ] || [ ! -f "build-$tag/lib/libcares.a" ]; then
    echo "=== [$tag] Building static library & tests ==="
    rm -rf "build-$tag"
    {
      cmake -S "src-$tag" -B "build-$tag" -G Ninja \
        -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=ON
      ninja -C "build-$tag" -j4
    } > "results/$tag/build.log" 2>&1
    build_rc=$?
    echo "$build_rc" > "results/$tag/build.exit"
    if [ "$build_rc" -ne 0 ]; then
      echo "ERROR: build failed for $tag (rc=$build_rc)" >&2
      exit 1
    fi
    sha256sum "build-$tag/lib/libcares.a" > "results/$tag/lib_sha256.txt"
  else
    echo "=== [$tag] Reusing verified build-$tag/lib/libcares.a ==="
    sha256sum -c "results/$tag/lib_sha256.txt" || exit 1
  fi

  echo "=== [$tag] Running stock offline GoogleTest suite (with /etc/services) ==="
  "./build-$tag/bin/arestest" --gtest_filter=-*Live*:*Container* > "results/$tag/native.log" 2>&1
  echo $? > "results/$tag/native.exit"

  if [ "$tag" = "M" ] || [ "$tag" = "R" ]; then
    echo "=== [$tag] Running repeat offline GoogleTest suite (run 2) ==="
    "./build-$tag/bin/arestest" --gtest_filter=-*Live*:*Container* > "results/$tag/native_run2.log" 2>&1
    echo $? > "results/$tag/native_run2.exit"
  fi

  echo "=== [$tag] Compiling frozen contract probe ==="
  gcc -O2 -Wall -Wextra -DCARES_STATICLIB \
    -I"src-$tag/include" -I"build-$tag" -I"build-$tag/include" \
    probes/probe_cancel_contract.c "build-$tag/lib/libcares.a" -lpthread \
    -o "results/$tag/probe" > "results/$tag/probe_build.log" 2>&1
  probe_build_rc=$?
  if [ "$probe_build_rc" -ne 0 ]; then
    echo "ERROR: probe build failed for $tag (rc=$probe_build_rc)" >&2
    cat "results/$tag/probe_build.log" >&2
    exit 1
  fi

  echo "=== [$tag] Running frozen probe (primary: quiet loopback UDP sink on 127.0.0.1:53099) ==="
  python3 -c '
import socket, subprocess, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 53099))
p = subprocess.run([sys.argv[1]], stdout=open(sys.argv[2], "wb"), stderr=open(sys.argv[3], "wb"))
s.close()
sys.exit(p.returncode)
' "./results/$tag/probe" "results/$tag/obs.json" "results/$tag/probe_stderr.log"
  echo $? > "results/$tag/probe.exit"

  python3 verify_contract.py contracts/C-CANCEL-01.json "results/$tag/obs.json" > "results/$tag/verdict.json"
  echo $? > "results/$tag/verdict.exit"

  echo "=== [$tag] Running frozen probe (secondary: closed loopback port 127.0.0.1:53099, no UDP sink) ==="
  "./results/$tag/probe" > "results/$tag/probe_closed_port_obs.json" 2> "results/$tag/probe_closed_port_stderr.log"
  echo $? > "results/$tag/probe_closed_port.exit"
  python3 verify_contract.py contracts/C-CANCEL-01.json "results/$tag/probe_closed_port_obs.json" > "results/$tag/probe_closed_port_verdict.json"
  echo $? > "results/$tag/probe_closed_port_verdict.exit"

  echo "=== [$tag] Summary ==="
  echo "  lib_sha256:        $(cat results/$tag/lib_sha256.txt)"
  echo "  native.exit:       $(cat results/$tag/native.exit)"
  echo "  probe.exit (sink): $(cat results/$tag/probe.exit)"
  echo "  verdict.exit:      $(cat results/$tag/verdict.exit)"
  echo "  probe_closed.exit: $(cat results/$tag/probe_closed_port.exit)"
done

echo "ALL RUNS COMPLETED."
