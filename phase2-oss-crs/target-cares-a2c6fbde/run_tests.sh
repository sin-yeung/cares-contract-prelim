#!/bin/bash -eu
# Offline native regression test runner invoked by builder-sidecar /test (libCRS apply-patch-test).
# Uses system gcc/g++ and CMake+Ninja so arestest links cleanly against Ubuntu libgtest/libgmock
# and works both in fresh containers and incremental snapshots.
BUILD_DIR="/work/build-cares-test"
cd /src/c-ares

if [ ! -f "$BUILD_DIR/build.ninja" ]; then
  env -u CFLAGS -u CXXFLAGS -u LDFLAGS CC=gcc CXX=g++ \
    cmake -S /src/c-ares -B "$BUILD_DIR" -G Ninja \
      -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=ON
fi

ninja -C "$BUILD_DIR" -j"$(nproc)" arestest
exec "$BUILD_DIR/bin/arestest" --gtest_filter=-*Live*:*Container*
