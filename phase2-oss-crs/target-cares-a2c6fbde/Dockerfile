# Pinned OSS-Fuzz-compatible target for c-ares pre-fix commit a2c6fbde
# Derived from oss-fuzz/projects/c-ares (df9c4a73) without modifying lfx-oss-crs.
FROM gcr.io/oss-fuzz-base/base-builder:ubuntu-24-04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential \
      cmake \
      ninja-build \
      libgtest-dev \
      libgmock-dev \
      netbase \
      python3 && \
    rm -rf /var/lib/apt/lists/*

# Ensure GTest/GMock static libraries exist for system g++
RUN if [ ! -f /usr/lib/x86_64-linux-gnu/libgmock.a ] && [ ! -f /usr/local/lib/libgmock.a ]; then \
      CC=gcc CXX=g++ cmake -S /usr/src/googletest -B /tmp/gtest-build -G Ninja && \
      ninja -C /tmp/gtest-build && \
      ninja -C /tmp/gtest-build install && \
      rm -rf /tmp/gtest-build; \
    fi

# Clone pinned pre-fix commit a2c6fbde from local deterministic bundle
COPY cares.bundle /tmp/cares.bundle
RUN git clone /tmp/cares.bundle /src/c-ares && \
    git -C /src/c-ares checkout --detach a2c6fbdecc35489c97217eb20cc0780277fef68f && \
    rm -f /tmp/cares.bundle

WORKDIR /src/c-ares
COPY build.sh run_tests.sh /src/
RUN chmod +x /src/build.sh /src/run_tests.sh
