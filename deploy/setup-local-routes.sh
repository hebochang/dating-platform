#!/usr/bin/env bash
set -euo pipefail

deployment_dir="$(cd "$(dirname "$0")" && pwd)"
admin_url="${APISIX_ADMIN_URL:-http://127.0.0.1:9180}"
admin_key="${APISIX_ADMIN_KEY:-local-apisix-admin-not-for-production}"
curl --fail --silent --show-error --retry 8 --retry-delay 2 --retry-connrefused --retry-all-errors --connect-timeout 3 --max-time 8 --request PUT \
  "$admin_url/apisix/admin/routes/dating-api" \
  --header "X-API-KEY: $admin_key" \
  --header 'Content-Type: application/json' \
  --data-binary "@$deployment_dir/local/apisix/routes.json" > /dev/null
curl --fail --silent --show-error --retry 8 --retry-delay 2 --retry-connrefused --retry-all-errors --connect-timeout 3 --max-time 8 --request PUT \
  "$admin_url/apisix/admin/routes/dating-websocket" \
  --header "X-API-KEY: $admin_key" \
  --header 'Content-Type: application/json' \
  --data-binary "@$deployment_dir/local/apisix/ws-route.json" > /dev/null
printf 'Configured /v1/* and /v1/ws on local APISIX.\n'
