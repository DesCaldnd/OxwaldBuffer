# syntax=docker/dockerfile:1
# Multi-stage build: static Go binary on distroless (README §6.1).
# Build context: ./server (see docker-compose.yml).

FROM golang:1.26-alpine AS build
WORKDIR /src
ENV CGO_ENABLED=0 GOFLAGS=-trimpath
COPY go.mod go.sum ./
RUN go mod download
COPY . .
# Version from server/VERSION (kept equal to the app version, checked in CI);
# `--build-arg VERSION=…` overrides it.
ARG VERSION=
ARG REVISION=
RUN v="${VERSION:-$(cat VERSION)}" && \
    go build -ldflags="-s -w -X main.version=${v} -X main.revision=${REVISION}" -o /out/buffer-server ./cmd/buffer-server
# /data must exist in the image so the named volume is initialised from it.
RUN mkdir -p /out/data && chmod 0700 /out/data

FROM gcr.io/distroless/static-debian12
# Runs as root inside the container on purpose: it must be able to rewrite a
# bind-mounted config.json owned by the host user while preserving owner and
# mode (cap_add CHOWN/DAC_OVERRIDE/FOWNER in docker-compose.yml, everything else
# dropped, read-only rootfs, no-new-privileges).
COPY --from=build /out/buffer-server /buffer-server
COPY --from=build /out/data /data
VOLUME ["/data"]
EXPOSE 7443
ENTRYPOINT ["/buffer-server"]
CMD ["serve", "--config", "/config/config.json", "--data-dir", "/data"]
