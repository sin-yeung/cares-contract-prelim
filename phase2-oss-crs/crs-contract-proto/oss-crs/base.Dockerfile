# Minimal compiler-free base image for the patcher module.
# Intentionally excludes gcc, g++, clang, cmake, make, and ninja to prove
# that contract verification is fully offloaded to builder-sidecar.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      bash \
      ca-certificates \
      python3 && \
    rm -rf /var/lib/apt/lists/*
