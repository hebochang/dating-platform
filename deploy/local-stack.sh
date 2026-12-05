#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
export DATING_APP_PORT="${DATING_APP_PORT:-18084}"
export LOCAL_MYSQL_ENABLED=true LOCAL_REDIS_ENABLED=true LOCAL_OUTBOX_ENABLED=true
export LOCAL_CHAT_ENABLED=true CHAT_KAFKA_BROKERS=kafka:9092
export LOCAL_OTLP_ENDPOINT=otel-collector:4317
export COMPOSE_PARALLEL_LIMIT="${COMPOSE_PARALLEL_LIMIT:-2}"
compose=(docker compose --env-file deploy/.env -f deploy/compose.yaml --profile '*')
# 逐个启动耗时的首次数据库迁移和 JVM。
wait_http() {
  local name="$1" url="$2" deadline=$((SECONDS + ${LOCAL_START_TIMEOUT:-1800}))
  echo "Waiting for $name"
  until curl --noproxy '*' -fs -o /dev/null --max-time 8 "$url"; do
    if (( SECONDS >= deadline )); then echo "$name readiness timed out ($url)" >&2; return 1; fi
    sleep 4
  done
}
case "${1:-up}" in
  up)
    bash deploy/setup-local-env.sh
    docker info >/dev/null
    bash deploy/build-local-image.sh
    "${compose[@]}" up -d --no-build --remove-orphans --wait --wait-timeout 300 mysql redis kafka cassandra
    "${compose[@]}" exec -T cassandra cqlsh -f /schema/local-keyspace.cql
    "${compose[@]}" exec -T cassandra cqlsh -k dating_chat -f /schema/accept.cql
    "${compose[@]}" exec -T cassandra cqlsh -k dating_chat -f /schema/schema.cql
    bash deploy/local/mysql/apply-migrations.sh
    "${compose[@]}" up --no-deps --no-build --exit-code-from kafka-init kafka-init
    docker compose --env-file deploy/.env -f deploy/compose.yaml --profile apps --profile workers up -d --no-build
    "${compose[@]}" up -d --no-build objectstore apisix
    bash deploy/setup-local-routes.sh
    "${compose[@]}" up -d --no-build prometheus loki tempo otel-collector grafana
    wait_http Grafana http://127.0.0.1:13000/api/health
    "${compose[@]}" up -d --no-build clickhouse
    wait_http ClickHouse http://127.0.0.1:18123/ping
    "${compose[@]}" up -d --no-build elasticsearch
    wait_http Elasticsearch http://127.0.0.1:19200/_cluster/health
    "${compose[@]}" up -d --no-build flink-jobmanager
    wait_http Flink http://127.0.0.1:18088/overview
    "${compose[@]}" up -d --no-build flink-taskmanager
    python3 deploy/check-local-stack.py
    ;;
  check) python3 deploy/check-local-stack.py ;;
  status) "${compose[@]}" ps --all ;;
  logs) shift; "${compose[@]}" logs --follow --tail=60 "$@" ;;
  stop) "${compose[@]}" stop ;;
  token) python3 deploy/check-local-stack.py --token ;;
  *) echo 'Usage: bash deploy/local-stack.sh {up|status|check|logs [service]|stop|token}' >&2; exit 2 ;;
esac
