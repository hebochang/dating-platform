"""Check the complete local Compose stack. All probes are read-only or call scaffold methods."""
import base64
import datetime
import hashlib
import hmac
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.error
import urllib.request
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import local

COMPOSE = ["docker", "compose", "--env-file", str(ROOT / "deploy/.env"),
           "-f", str(ROOT / "deploy/compose.yaml"), "--profile", "*"]
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def run(args, **kwargs):
    return subprocess.check_output(args, text=True, timeout=kwargs.pop("timeout", 25),
                                   stderr=subprocess.PIPE, **kwargs)


def fetch(port, path, data=None, headers=None):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", data=data, headers=headers or {})
    try:
        with OPENER.open(req, timeout=5) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def require(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def check_containers(config):
    ids = run(COMPOSE + ["ps", "--all", "--quiet"]).split()
    require(bool(ids), "No project containers running")
    # Limit inspect output to status fields, never emit container environment variables.
    fmt = '{{index .Config.Labels "com.docker.compose.service"}}|{{.State.Status}}|{{.State.ExitCode}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}'
    states = {name: (state, code, health) for name, state, code, health in
              (line.split("|") for line in run(["docker", "inspect", "-f", fmt] + ids).splitlines())}
    for name in config:
        state, code, health = states.get(name, ("missing", "", ""))
        if name == "kafka-init":
            require(state == "exited" and code == "0", f"{name}: {state} ({code})")
        else:
            require(state == "running" and health in ("", "healthy"), f"{name}: {state} {health}")


def check_readiness():
    probe = 'for name do wget -qO- -T 3 "http://$name:9091/readyz" || { echo "unready $name"; exit 1; }; done'
    result = subprocess.run(COMPOSE + ["exec", "-T", "redis", "sh", "-ec", probe, "sh"] + local.NAMES,
                            capture_output=True, text=True, timeout=50)
    if result.returncode:
        lines = result.stdout.strip().splitlines()
        raise RuntimeError(lines[-1] if lines and lines[-1].startswith("unready ") else "Application readiness probe failed")
    require({json.loads(line)["service"] for line in result.stdout.splitlines()} == set(local.NAMES),
            "Missing application readiness responses")


def check_objectstore(config):
    # SeaweedFS accepts AWS SigV4. ListBuckets checks both reachability and credentials.
    now = datetime.datetime.now(datetime.timezone.utc)
    stamp, day = now.strftime("%Y%m%dT%H%M%SZ"), now.strftime("%Y%m%d")
    host = "127.0.0.1:19000"
    digest = hashlib.sha256(b"").hexdigest()
    headers = {"host": host, "x-amz-content-sha256": digest, "x-amz-date": stamp}
    signed = ";".join(sorted(headers))
    canonical = "".join(f"{k}:{headers[k]}\n" for k in sorted(headers))
    request = "\n".join(["GET", "/", "", canonical, signed, digest])
    scope = day + "/us-east-1/s3/aws4_request"
    data = "\n".join(["AWS4-HMAC-SHA256", stamp, scope, hashlib.sha256(request.encode()).hexdigest()])
    key = ("AWS4" + config["objectstore"]["environment"]["S3_SECRET_KEY"]).encode()
    for part in (day, "us-east-1", "s3", "aws4_request"):
        key = hmac.new(key, part.encode(), hashlib.sha256).digest()
    signature = hmac.new(key, data.encode(), hashlib.sha256).hexdigest()
    headers["Authorization"] = f"AWS4-HMAC-SHA256 Credential=localadmin/{scope}, SignedHeaders={signed}, Signature={signature}"
    code, body = fetch(19000, "/", headers=headers)
    require(code == 200 and ElementTree.fromstring(body).tag.endswith("ListAllMyBucketsResult"), "S3 ListBuckets failed")


def check_endpoints(config):
    app_port = next(p["published"] for p in config["app-api"]["ports"] if p["target"] == 8080)
    bearer = local.token(config["app-api"]["environment"])
    headers = {"Content-Type": "application/json", "Authorization": "Bearer " + bearer}
    for port in (app_port, 9080):
        status, body = fetch(port, "/v1/discovery/candidates", b"{}", headers)
        require(status == 501 and json.loads(body)["error"]["code"] == "NOT_IMPLEMENTED",
                f"Discovery RPC via {port}: HTTP {status}")
    status, body = fetch(13000, "/api/health")
    require(status == 200 and json.loads(body).get("database") == "ok", "Grafana readiness")
    status, body = fetch(19090, "/api/v1/targets")
    require(status == 200, f"Prometheus HTTP {status}")
    targets = json.loads(body)["data"]["activeTargets"]
    applications = [t for t in targets if t["labels"].get("job") == "dating-services"]
    expected = {name + ":9393" for name in local.NAMES}
    configured = {t["labels"]["instance"] for t in applications}
    require(configured == expected, "Prometheus application targets differ: " + ", ".join(sorted(configured ^ expected)))
    up = {t["labels"]["instance"] for t in applications if t["health"] == "up"}
    require(not expected - up, "Prometheus pending: " + ", ".join(sorted(expected - up)))
    status, body = fetch(19200, "/_cluster/health")
    require(status == 200 and json.loads(body)["status"] in ("green", "yellow"), "Elasticsearch readiness")
    probe = 'for url do wget -qO /dev/null -T 5 "$url" || { echo "$url"; exit 1; }; done'
    internal_urls = ["http://otel-collector:13133/", "http://loki:3100/ready", "http://tempo:3200/ready"]
    result = subprocess.run(COMPOSE + ["exec", "-T", "redis", "sh", "-ec", probe, "sh"] + internal_urls,
                            capture_output=True, text=True, timeout=22)
    require(result.returncode == 0, "Observability readiness: " + result.stdout.strip())
    ch = config["clickhouse"]["environment"]
    key = base64.b64encode((ch["CLICKHOUSE_USER"] + ":" + ch["CLICKHOUSE_PASSWORD"]).encode()).decode()
    status, body = fetch(18123, "/", b"SELECT 1", {"Authorization": "Basic " + key})
    require(status == 200 and body.strip() == b"1", "ClickHouse query failed")
    status, body = fetch(18088, "/taskmanagers")
    require(status == 200 and json.loads(body)["taskmanagers"], "Flink TaskManager registration")
    check_objectstore(config)
    return bearer


def main():
    config = json.loads(run(COMPOSE + ["config", "--format", "json"]))["services"]
    if sys.argv[1:] == ["--token"]:
        print(local.token(config["app-api"]["environment"]))
        return
    require(run(["node", "-p", "typeof WebSocket"]).strip() == "function",
            "Full WebSocket check requires Node 22+")
    deadline = time.monotonic() + int(os.environ.get("LOCAL_START_TIMEOUT", "1800"))
    previous_error = ""
    while True:
        try:
            check_containers(config)
            check_readiness()
            token = check_endpoints(config)
            result = subprocess.run(["node", str(ROOT / "scripts/socket-smoke.mjs")],
                                    env=dict(os.environ, LOCAL_WS_URL="ws://127.0.0.1:9080/v1/ws", LOCAL_TEST_TOKEN=token),
                                    timeout=15, capture_output=True, text=True)
            require(result.returncode == 0, "APISIX WebSocket -> interaction RPC")
            print(f"Ready: {len(config)-1} running services, Kafka initialization complete, "
                  f"{len(local.NAMES)} application probes, HTTP and WebSocket through APISIX.")
            return
        except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as err:
            if time.monotonic() >= deadline:
                raise SystemExit(f"Local stack check timed out: {err}")
            reason = str(err)
            if isinstance(err, subprocess.TimeoutExpired):
                reason = f"{Path(err.cmd[0]).name} took longer than {err.timeout}s"
            if reason != previous_error:
                print(f"Waiting: {reason}", flush=True)
                previous_error = reason
            time.sleep(8)


if __name__ == "__main__":
    main()
