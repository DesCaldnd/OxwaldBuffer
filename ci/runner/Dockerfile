# Self-hosted GitHub Actions runner for this repo (ci/README.md): the official
# runner image plus what the Linux jobs need (Flutter Linux desktop toolchain,
# make/python/jq, Docker CLI + compose for docker-smoke against the dind sidecar).
FROM docker:29.9.0-cli AS dockercli

FROM ghcr.io/actions/actions-runner:2.338.0
USER root
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl git jq make python3 unzip zip xz-utils file \
      build-essential clang lld llvm cmake ninja-build pkg-config \
      libgtk-3-dev liblzma-dev libstdc++-12-dev libssl-dev libsecret-1-dev \
      libjsoncpp-dev libkeybinder-3.0-dev libayatana-appindicator3-dev \
    && rm -rf /var/lib/apt/lists/*
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=dockercli /usr/local/libexec/docker/cli-plugins /usr/local/libexec/docker/cli-plugins
COPY entrypoint.sh /entrypoint.sh
COPY job-completed.sh /job-completed.sh
# Mount points owned by the runner user, so fresh named volumes inherit it.
RUN chmod 0755 /entrypoint.sh /job-completed.sh \
    && mkdir -p /runner-state /opt/hostedtoolcache /opt/android-sdk /runner/_work \
       /home/runner/.pub-cache /home/runner/.gradle /home/runner/.cache \
    && chown runner /runner-state /opt/hostedtoolcache /opt/android-sdk /runner/_work \
       /home/runner/.pub-cache /home/runner/.gradle /home/runner/.cache
USER runner
ENTRYPOINT ["/entrypoint.sh"]
