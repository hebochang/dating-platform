#!/usr/bin/env bash
set -euo pipefail

deployment_dir="$(cd "$(dirname "$0")" && pwd)"
helm_binary="${HELM_BIN:-helm}"
if ! command -v "$helm_binary" >/dev/null 2>&1; then
  helm_binary="$deployment_dir/.tools/darwin-arm64/helm"
fi

APP_JWT_SECRET=configuration-validation-key-at-least-32 \
ADMIN_JWT_SECRET=configuration-validation-admin-at-least-32 \
RPC_SHARED_SECRET=configuration-validation-rpc-at-least-32 \
docker compose -f "$deployment_dir/compose.yaml" \
  --profile apps --profile workers --profile infra --profile edge \
  --profile observability --profile data config --quiet

"$helm_binary" lint "$deployment_dir/charts/dating-platform"
mkdir -p "$deployment_dir/rendered"
"$helm_binary" template dating "$deployment_dir/charts/dating-platform" --namespace dating \
  > "$deployment_dir/rendered/default.yaml"
"$helm_binary" template dating "$deployment_dir/charts/dating-platform" --namespace dating \
  --set rollouts.enabled=true --set keda.enabled=true \
  --set tls.createCertificates=true --set serviceMonitor.enabled=true \
  > "$deployment_dir/rendered/optional.yaml"

if command -v kubeconform >/dev/null 2>&1; then
  kubeconform -strict -ignore-missing-schemas -summary "$deployment_dir/rendered/default.yaml"
fi
printf 'Compose syntax and both Helm configurations validated.\n'
