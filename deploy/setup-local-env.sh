#!/usr/bin/env bash
set -euo pipefail

deployment_dir="$(cd "$(dirname "$0")" && pwd)"
env_file="$deployment_dir/.env"
if [[ -e "$env_file" ]]; then
  printf 'Using existing %s\n' "$env_file"
  exit 0
fi

umask 077
{
  printf 'APP_JWT_SECRET=%s\n' "$(openssl rand -hex 32)"
  printf 'ADMIN_JWT_SECRET=%s\n' "$(openssl rand -hex 32)"
  printf 'RPC_SHARED_SECRET=%s\n' "$(openssl rand -hex 32)"
  printf 'MYSQL_PASSWORD=%s\n' "$(openssl rand -hex 20)"
  printf 'MYSQL_ROOT_PASSWORD=%s\n' "$(openssl rand -hex 20)"
  printf 'REDIS_PASSWORD=%s\n' "$(openssl rand -hex 20)"
  printf 'OBJECT_STORAGE_PASSWORD=%s\n' "$(openssl rand -hex 20)"
  printf 'GRAFANA_PASSWORD=%s\n' "$(openssl rand -hex 20)"
  printf 'CLICKHOUSE_PASSWORD=%s\n' "$(openssl rand -hex 20)"
} > "$env_file"
printf 'Created %s with local-only credentials.\n' "$env_file"
