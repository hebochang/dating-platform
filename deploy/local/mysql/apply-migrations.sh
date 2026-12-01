#!/usr/bin/env bash
# Apply the idempotent platform schema to each local write database.
set -euo pipefail
cd "$(dirname "$0")/../.."
for database in dating_core dating_interaction dating_game; do
  docker compose exec -T mysql sh -ec 'MYSQL_PWD="$MYSQL_PASSWORD" exec mysql --protocol=tcp -h127.0.0.1 -u "$MYSQL_USER" "$1"' sh "$database" \
    < ../migrations/000001_event_infrastructure.up.sql
done
