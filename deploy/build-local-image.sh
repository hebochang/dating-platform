#!/usr/bin/env bash
# Cross-compile each service module with the host Go cache, then package its Linux binary.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
case "$(docker info --format '{{.Architecture}}')" in
  arm64|aarch64) arch=arm64 ;;
  amd64|x86_64) arch=amd64 ;;
  *) echo 'Unsupported Docker CPU architecture' >&2; exit 1 ;;
esac
ca_bundle=''
for ca in /etc/ssl/certs/ca-certificates.crt /etc/ssl/cert.pem /etc/pki/tls/certs/ca-bundle.crt; do
  if [[ -s "$ca" ]]; then ca_bundle="$ca"; break; fi
done
[[ -n "$ca_bundle" ]] || { echo 'System CA bundle missing' >&2; exit 1; }
export CGO_ENABLED=0 GOOS=linux GOARCH="$arch" GOMAXPROCS=2
for module in dating-account dating-interaction dating-verification dating-gateway dating-workers; do
  context="$root/work/docker/$module"
  mkdir -p "$context"
  cp "$ca_bundle" "$context/ca-certificates.crt"
  ./scripts/go -C "../$module" build -p=2 -trimpath -ldflags='-s -w' -o "$context/server" ./cmd/server
  docker build --provenance=false --platform "linux/$arch" -t "$module:local" -f deploy/local/Dockerfile.runtime "$context"
done
mkdir -p work/kafka-init
./scripts/go build -p=2 -trimpath -ldflags='-s -w' -o work/kafka-init/kafka-init ./cmd/kafka-init
docker build --provenance=false --platform "linux/$arch" -t dating-kafka-init:local -f deploy/local/kafka/Dockerfile.runtime work/kafka-init
