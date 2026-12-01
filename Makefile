GO := $(CURDIR)/scripts/go
GOFLAGS ?= -p=2 -trimpath
CGO_ENABLED ?= 0
export GOFLAGS CGO_ENABLED
PROTOC ?= $(if $(wildcard $(CURDIR)/.tools/protoc/bin/protoc),$(CURDIR)/.tools/protoc/bin/protoc,protoc)
SERVICES := account interaction verification gateway workers
MODULES := $(SERVICES) shared platform

.PHONY: workspace build dev smoke verify verify-tls token test check generate
workspace:
	@for module in $(MODULES); do test -f "../dating-$$module/go.mod" || { echo "Missing ../dating-$$module/go.mod"; exit 1; }; done
	@test -f ../go.work || cp go.work.example ../go.work

build: workspace
	@mkdir -p bin
	@set -e; for module in $(SERVICES); do \
		echo "Building dating-$$module"; \
		"$(GO)" -C "../dating-$$module" build -o "$(CURDIR)/bin/dating-$$module" ./cmd/server; \
	done

dev: build
	python3 scripts/local.py dev

smoke:
	python3 scripts/local.py smoke

verify: build
	python3 scripts/local.py verify

verify-tls: build
	python3 scripts/verify-tls.py

token:
	@python3 scripts/local.py token

test check: workspace
	@set -e; for module in $(MODULES); do \
		case "$@" in test) cmd=test;; check) cmd=vet;; esac; \
		"$(GO)" -C "../dating-$$module" $$cmd ./...; \
	done

generate: workspace
	@cd ../dating-shared && PROTOC="$(PROTOC)" GO_BIN="$(GO)" ./proto/generate.sh
