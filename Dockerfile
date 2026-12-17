FROM ubuntu:22.04

ARG UBUNTU_MIRROR=http://archive.ubuntu.com/ubuntu
ENV DEBIAN_FRONTEND=noninteractive

RUN if [ "${UBUNTU_MIRROR}" != "http://archive.ubuntu.com/ubuntu" ]; then \
      sed -i "s|http://archive.ubuntu.com/ubuntu|${UBUNTU_MIRROR}|g; s|http://security.ubuntu.com/ubuntu|${UBUNTU_MIRROR}|g" /etc/apt/sources.list; \
    fi && \
    apt-get -o Acquire::Retries=5 update && \
    for i in 1 2 3; do \
      apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
        build-essential \
        cmake \
        ninja-build \
        libgtest-dev \
        libgmock-dev \
        python3 && break || sleep 3; \
    done && \
    rm -rf /var/lib/apt/lists/*

# Ensure GTest/GMock static libraries & CMake config are available
RUN if [ ! -f /usr/lib/x86_64-linux-gnu/libgmock.a ] && [ ! -f /usr/local/lib/libgmock.a ]; then \
      cmake -S /usr/src/googletest -B /tmp/gtest-build -G Ninja && \
      ninja -C /tmp/gtest-build && \
      ninja -C /tmp/gtest-build install && \
      rm -rf /tmp/gtest-build; \
    fi

# Provide /etc/services for stock c-ares service-name unit tests (e.g., FamilyV4ServiceName)
RUN apt-get -o Acquire::Retries=5 update && \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends netbase && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /work
