#!/usr/bin/env bash
# 在各自所属数据库中应用可重复执行的基础迁移和账号表结构。
set -euo pipefail
cd "$(dirname "$0")/../.."
apply_sql() {
  docker compose --env-file .env -f compose.yaml --profile infra exec -T mysql sh -ec \
    'MYSQL_PWD="$MYSQL_PASSWORD" exec mysql --protocol=tcp -h127.0.0.1 -u "$MYSQL_USER" "$1"' sh "$1" < "$2"
}
if [[ "${1:-all}" == all ]]; then
  for database in dating_core dating_interaction dating_game; do
    apply_sql "$database" ../migrations/000001_event_infrastructure.up.sql
  done
fi
apply_sql dating_core ../migrations/000002_wechat_account.up.sql
apply_sql dating_core ../migrations/000003_password_account.up.sql
apply_sql dating_core ../migrations/000004_live_profiles.up.sql
apply_sql dating_interaction ../migrations/000005_live_interaction.up.sql
apply_sql dating_core ../migrations/000006_account_gender.up.sql
