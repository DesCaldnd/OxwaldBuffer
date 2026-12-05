FROM ghcr.io/actions/actions-runner@sha256:6d0b2d80d80f143f77dcb676e50920100bbb547e39e883454d57f45ab8c31300

USER root
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl file fonts-dejavu-core git jq libfontconfig1 \
      libglu1-mesa libssl-dev python3 unzip xz-utils zip \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /opt/hostedtoolcache /opt/android-sdk \
    && chown -R 1001:1001 /opt/hostedtoolcache /opt/android-sdk
ENV RUNNER_TOOL_CACHE=/opt/hostedtoolcache \
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache \
    ANDROID_HOME=/opt/android-sdk \
    ANDROID_SDK_ROOT=/opt/android-sdk
USER 1001:1001
