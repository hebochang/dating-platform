GO := $(CURDIR)/scripts/go
GOFLAGS ?= -p=2 -trimpath
CGO_ENABLED ?= 0
export GOFLAGS CGO_ENABLED
PROTOC ?= $(if $(wildcard $(CURDIR)/.tools/protoc/bin/protoc),$(CURDIR)/.tools/protoc/bin/protoc,protoc)
SERVICES := account interaction verification gateway workers
MODULES := $(SERVICES) shared platform
BUILD_SERVICES := $(SERVICES)

.PHONY: account-db dev-account dev-wechat workspace build build-client dev dev-client smoke smoke-client verify verify-tls token test check generate
workspace:
	@for module in $(MODULES); do test -f "../dating-$$module/go.mod" || { echo "Missing ../dating-$$module/go.mod"; exit 1; }; done
	@test -f ../go.work || cp go.work.example ../go.work

build-client: BUILD_SERVICES := account interaction gateway
build build-client: workspace
	@mkdir -p bin
	@set -e; for module in $(BUILD_SERVICES); do \
		echo "Building dating-$$module"; \
		"$(GO)" -C "../dating-$$module" build -o "$(CURDIR)/bin/dating-$$module" ./cmd/server; \
	done

dev: build
	python3 scripts/local.py dev

dev-client: build-client
	python3 scripts/local.py dev --client

account-db:
	bash deploy/setup-local-env.sh
	docker compose --env-file deploy/.env -f deploy/compose.yaml --profile infra up -d --wait mysql
	bash deploy/local/mysql/apply-migrations.sh account

dev-account: account-db build-client
	DATING_ACCOUNT_MYSQL=1 python3 scripts/local.py dev --client

dev-wechat: account-db build-client
	DATING_WECHAT_LOGIN=1 python3 scripts/local.py dev --client

smoke:
	python3 scripts/local.py smoke

smoke-client:
	python3 scripts/local.py smoke --client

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
