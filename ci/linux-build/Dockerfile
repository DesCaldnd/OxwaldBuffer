# Linux desktop release build environment: Ubuntu 22.04 (glibc 2.35 baseline,
# same as the 1.5.0 builds) + Flutter. Used by release.yml (job "linux") via
# `docker build` / `docker run` on the self-hosted runner's dind.
FROM ubuntu:22.04
ARG FLUTTER_VERSION=3.41.4
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git unzip xz-utils zip file \
      clang lld llvm cmake ninja-build pkg-config liblzma-dev libstdc++-12-dev \
      libgtk-3-dev libsecret-1-dev libjsoncpp-dev libkeybinder-3.0-dev \
      libayatana-appindicator3-dev \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter \
    && /opt/flutter/bin/flutter config --no-analytics --enable-linux-desktop \
    && /opt/flutter/bin/flutter precache --linux \
    && git config --system --add safe.directory '*'
ENV PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:$PATH
