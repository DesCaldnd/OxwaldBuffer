# Buffer — top-level tasks.
#   make proto        regenerate Go + Dart code from proto/ (protoc, reproducible)
#   make vectors      regenerate testvectors/*.json from server/cmd/gen-testvectors
#   make test         test-server + test-client
#   make lint         go vet + dart analyze + flutter analyze
#   make it           Go e2e integration tests (Stage 3)
#   make it-dart      Dart ⇄ Go interop (buffer_core vs real server + Go device)
#   make it-app       Flutter integration_test on macOS (real server, real clipboard)
#   make bench        file transfer throughput, Go vs Dart client, via an RTT-injecting proxy
#                     (BENCH_ARGS="--mb 128 --rtt 0,20,60 --rate 0")

SHELL := /bin/bash
export PATH := $(HOME)/go/bin:$(HOME)/.pub-cache/bin:$(PATH)

PROTOC         ?= protoc
# Directory with google/protobuf/*.proto shipped with protoc (Homebrew / release zip layout).
PROTOC_INCLUDE ?= $(shell d=$$(dirname $$(dirname $$(realpath $$(command -v $(PROTOC))))); echo $$d/include)

PROTO_DIR   := proto
PROTO_FILES := $(sort $(wildcard $(PROTO_DIR)/buffer/v1/*.proto))
GO_OUT      := server/gen
DART_OUT    := client/packages/buffer_core/lib/src/gen
# Well-known types (google.protobuf.Timestamp) are NOT generated: protoc_plugin >= 22 imports
# them from package:protobuf/well_known_types, Go uses google.golang.org/protobuf/types.

.PHONY: bench all proto proto-go proto-dart vectors test test-server test-client lint it it-dart it-app it-docker clean-gen

all: proto test

proto: proto-go proto-dart

proto-go:
	rm -rf $(GO_OUT)/buffer
	mkdir -p $(GO_OUT)
	$(PROTOC) -I $(PROTO_DIR) -I $(PROTOC_INCLUDE) \
	  --go_out=$(GO_OUT) --go_opt=paths=source_relative \
	  --go-grpc_out=$(GO_OUT) --go-grpc_opt=paths=source_relative \
	  $(patsubst $(PROTO_DIR)/%,%,$(PROTO_FILES))

proto-dart:
	rm -rf $(DART_OUT)
	mkdir -p $(DART_OUT)
	$(PROTOC) -I $(PROTO_DIR) -I $(PROTOC_INCLUDE) \
	  --dart_out=grpc:$(DART_OUT) \
	  $(patsubst $(PROTO_DIR)/%,%,$(PROTO_FILES))
	cd client/packages/buffer_core && dart format lib/src/gen >/dev/null

vectors:
	cd server && go run ./cmd/gen-testvectors -out ../testvectors

test: test-server test-client

test-server:
	cd server && go vet ./... && go test -race ./...

test-client:
	cd client/packages/buffer_core && dart analyze && dart test
	cd client/app && flutter test

lint:
	cd server && go vet ./...
	@command -v golangci-lint >/dev/null && (cd server && golangci-lint run ./...) || echo "golangci-lint not installed, skipped"
	@command -v buf >/dev/null && buf lint || echo "buf not installed, skipped"
	cd client/packages/buffer_core && dart analyze
	cd client/app && flutter analyze

# Go e2e against the real buffer-server binary (+ 200-subscriber load smoke;
# `make it IT_FLAGS=-short` skips it). Docker smoke: `make it-docker` (Linux CI).
IT_FLAGS ?=
it:
	cd integration/go && go vet ./... && go test -race -count=1 -timeout 600s $(IT_FLAGS) ./...

# README §10.3 item 2: builds buffer-server + integration/go/cmd/goclient itself.
it-dart:
	cd client/packages/buffer_core && dart pub get && dart test --run-skipped -t integration

# README §10.3 item 3 (macOS GUI session required): IT_DEVICE=linux|windows for other desktops.
IT_DEVICE ?= macos
it-app:
	cd client/app && flutter pub get && tool/run_integration.sh -d $(IT_DEVICE)

it-docker:
	integration/docker/smoke.sh

clean-gen:
	rm -rf $(GO_OUT)/buffer $(DART_OUT)

bench:
	cd client/packages/buffer_core && dart run tool/bench/transfer_bench.dart $(BENCH_ARGS)
