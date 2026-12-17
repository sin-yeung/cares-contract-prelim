#!/bin/bash -eu
# Build c-ares static library (with OSS-Fuzz sanitizer/fuzzer flags) and a2c6fbde harnesses
BUILD_DIR="$WORK/build-cares-fuzz"
cd "$SRC/c-ares"

if [ ! -f "$BUILD_DIR/build.ninja" ]; then
  cmake -S "$SRC/c-ares" -B "$BUILD_DIR" -G Ninja \
    -DCARES_STATIC=ON \
    -DCARES_SHARED=OFF \
    -DCARES_BUILD_TESTS=OFF \
    -DCMAKE_C_COMPILER="$CC" \
    -DCMAKE_C_FLAGS="$CFLAGS"
fi

ninja -C "$BUILD_DIR" -j"$(nproc)"

# Build the two fuzzers present at commit a2c6fbde
$CC $CFLAGS -DCARES_STATICLIB -I"$SRC/c-ares/include" -I"$SRC/c-ares/src/lib" -I"$BUILD_DIR" \
  -c "$SRC/c-ares/test/ares-test-fuzz.c" -o "$WORK/ares-test-fuzz.o"
$CXX $CXXFLAGS -std=c++11 "$WORK/ares-test-fuzz.o" \
  -o "$OUT/ares_parse_reply_fuzzer" \
  $LIB_FUZZING_ENGINE "$BUILD_DIR/lib/libcares.a"

$CC $CFLAGS -DCARES_STATICLIB -I"$SRC/c-ares/include" -I"$SRC/c-ares/src/lib" -I"$BUILD_DIR" \
  -c "$SRC/c-ares/test/ares-test-fuzz-name.c" -o "$WORK/ares-test-fuzz-name.o"
$CXX $CXXFLAGS -std=c++11 "$WORK/ares-test-fuzz-name.o" \
  -o "$OUT/ares_create_query_fuzzer" \
  $LIB_FUZZING_ENGINE "$BUILD_DIR/lib/libcares.a"
