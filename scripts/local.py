"""本地开发拓扑。通过 make dev、make smoke 或 make token 运行。"""
import argparse
import base64
import hashlib
import hmac
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/native"
RPC = {"account": 18100, "interaction": 18103, "verification": 18106}
RPC_GROUPS = {
    "account": ("account", "profile", "discovery"),
    "interaction": ("interaction", "inbox", "game"),
    "verification": ("verification", "moderation"),
}
DOMAIN_PORT = {domain: RPC[group] for group, domains in RPC_GROUPS.items() for domain in domains}
HTTP = {"app-api": 18080, "admin-api": 18081, "ws-gateway": 18082}
WORKERS = {"outbox-relay": "outbox", "notification-worker": "notification",
           "index-worker": "index", "analytics-worker": "analytics", "chat-projector": "chat-projector"}
NAMES = [group + "-rpc" for group in RPC] + list(HTTP) + list(WORKERS)
CLIENT_NAMES = ["account-rpc", "interaction-rpc", "app-api", "ws-gateway"]
# 在 RPC 拓扑变化时保持原生探测地址不变。
READY = {group + "-rpc": port + 100 for group, port in RPC.items()}
READY.update({name: 18208 + i for i, name in enumerate([*HTTP, *WORKERS])})
METRICS = {name: port + 100 for name, port in READY.items()}
HOST = "127.0.0.1"


def binary_for(name):
    if name in HTTP:
        module = "gateway"
    elif name in WORKERS:
        module = "workers"
    else:
        module = name.removesuffix("-rpc")
    return ROOT / "bin" / ("dating-" + module)


def environment():
    WORK.mkdir(parents=True, exist_ok=True)
    path = WORK / "credentials.json"
    if not path.exists():
        values = {k: secrets.token_hex(32) for k in ("RPC_SHARED_SECRET", "APP_JWT_SECRET", "ADMIN_JWT_SECRET")}
        tmp = WORK / ("credentials." + secrets.token_hex(8))
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
            json.dump(values, out)
        try:
            os.link(tmp, path)
        except FileExistsError:
            pass
        finally:
            tmp.unlink()
    return dict(os.environ, **json.loads(path.read_text()))


def database_environments(require_wechat):
    # 读取 Compose 解析后的值（包括 .env 引号和 shell 覆盖）。
    # DSN 和密钥只传给使用它们的进程。
    result = subprocess.run(
        ["docker", "compose", "--env-file", "deploy/.env", "-f", "deploy/compose.yaml",
         "--profile", "apps", "--profile", "infra", "config", "--format", "json", "mysql", "account-rpc"],
        cwd=ROOT, capture_output=True, text=True,
    )
    if result.returncode != 0:
        raise RuntimeError("Could not read the local Compose configuration; run make account-db first")
    services = json.loads(result.stdout)["services"]
    account = services["account-rpc"]["environment"]
    mysql = services["mysql"]["environment"]
    if require_wechat and not (account.get("WECHAT_APP_ID") and account.get("WECHAT_APP_SECRET")):
        raise RuntimeError("Set WECHAT_APP_ID and WECHAT_APP_SECRET in deploy/.env or your shell")
    dsn = f"{mysql['MYSQL_USER']}:{mysql['MYSQL_PASSWORD']}@tcp({HOST}:13306)/"
    return {
        "account-rpc": {
            "WECHAT_APP_ID": account.get("WECHAT_APP_ID", ""),
            "WECHAT_APP_SECRET": account.get("WECHAT_APP_SECRET", ""),
            "MYSQL_DSN": dsn + "dating_core?parseTime=true",
        },
        "interaction-rpc": {"MYSQL_DSN": dsn + "dating_interaction?parseTime=true&charset=utf8mb4"},
    }


def config_for(name, mysql=False):
    c = {"Name": name, "Mode": "dev", "Log": {"Mode": "console", "Level": "info"},
         "Management": {"Host": HOST, "Port": READY[name]},
         "Prometheus": {"Host": HOST, "Port": METRICS[name], "Path": "/metrics"}}
    if name in HTTP:
        c["Role"] = {"app-api": "api", "admin-api": "admin", "ws-gateway": "websocket"}[name]
        c["HTTP"] = {"Host": HOST, "Port": HTTP[name]}
        domains = DOMAIN_PORT
        if name == "admin-api":
            c["Auth"] = {"Audience": "dating-admin", "SecretEnv": "ADMIN_JWT_SECRET"}
            domains = ["moderation"]
        elif name == "ws-gateway":
            domains = ["interaction", "inbox", "game"]
        c["Backends"] = {d: {"Endpoints": [f"{HOST}:{DOMAIN_PORT[d]}"]} for d in domains}
        if name == "app-api":
            c["HTTP"]["TimeoutMS"] = 9000
            c["Backends"]["account"]["Timeout"] = 8000
    elif name in WORKERS:
        c.update(Role="worker", Worker={"Kind": WORKERS[name], "Enabled": False})
    else:
        domain = name[:-4]
        c.update(Role="rpc", Domain=domain, RPC={"ListenOn": f"{HOST}:{RPC[domain]}"})
    if name == "account-rpc":
        c["RPC"]["MethodTimeouts"] = [{"FullMethod": "/dating.account.v1.AccountService/Login", "Timeout": "7s"}]
    if mysql and name in ("account-rpc", "interaction-rpc"):
        c["Dependencies"] = {"MySQL": {"Enabled": True, "DSNEnv": "MYSQL_DSN"}}
    return c


def token(env, admin=False):
    def encode(value):
        return base64.urlsafe_b64encode(value).decode().rstrip("=")
    audience, role, key = ("dating-admin", "admin", "ADMIN_JWT_SECRET") if admin else ("dating-app", "user", "APP_JWT_SECRET")
    header = encode(b'{"alg":"HS256","typ":"JWT"}')
    claims = {"sub": "local-demo", "iss": "99xiangqin", "aud": audience, "role": role, "exp": int(time.time()) + 900}
    body = header + "." + encode(json.dumps(claims).encode())
    return body + "." + encode(hmac.new(env[key].encode(), body.encode(), hashlib.sha256).digest())


def request(port, path, data=None, headers=None, timeout=3):
    req = urllib.request.Request(f"http://{HOST}:{port}{path}", data=data, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as res:
            return res.status, res.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def mysql_enabled(name):
    path = WORK / (name + ".json")
    if not path.exists():
        return False
    config = json.loads(path.read_text())
    return config.get("Dependencies", {}).get("MySQL", {}).get("Enabled", False)


def expected_smoke_response(route, account_mysql, interaction_mysql):
    path, domain = route["path"], route["domain"]
    if domain == "account" or path in ("/v1/profile/update", "/v1/interaction/like"):
        return 400, "INVALID_REQUEST"
    if domain in ("profile", "discovery"):
        if not account_mysql:
            return 503, "UNAVAILABLE"
        return (404, "NOT_FOUND") if domain == "profile" else (200, None)
    if domain in ("interaction", "inbox"):
        if not interaction_mysql:
            return 503, "UNAVAILABLE"
        if path in ("/v1/interaction/likes", "/v1/interaction/matches", "/v1/inbox/conversations"):
            return 200, None
        return 400, "INVALID_REQUEST"
    return 501, "NOT_IMPLEMENTED"


def smoke(env, names=NAMES):
    for name in names:
        status, body = request(READY[name], "/readyz")
        if status != 200 or json.loads(body).get("service") != name:
            raise RuntimeError(f"{name} readiness: {status}")
    routes = json.loads((ROOT.parent / "dating-shared/api/routes.json").read_text())
    if names != NAMES:
        domains = {domain for group, domains in RPC_GROUPS.items()
                   if group + "-rpc" in names for domain in domains}
        routes = [r for r in routes if r["domain"] in domains and not r.get("admin")]
    account_mysql = mysql_enabled("account-rpc")
    interaction_mysql = mysql_enabled("interaction-rpc")
    for route in routes:
        admin = route.get("admin", False)
        port = HTTP["admin-api" if admin else "app-api"]
        headers = {"Content-Type": "application/json", "Idempotency-Key": "smoke-" + secrets.token_hex(6)}
        data = b'{"direction":"incoming"}' if route["path"] == "/v1/interaction/likes" else b"{}"
        if not route.get("public", False):
            status, _ = request(port, route["path"], data, headers)
            if status != 401:
                raise RuntimeError(f"{route['path']} unauthenticated: {status}")
            headers["Authorization"] = "Bearer " + token(env, admin)
        status, body = request(port, route["path"], data, headers)
        expected = expected_smoke_response(route, account_mysql, interaction_mysql)
        actual = status, json.loads(body).get("error", {}).get("code")
        if actual != expected:
            raise RuntimeError(f"{route['path']} expected {expected}, got {actual}")
    status, body = request(METRICS["app-api"], "/metrics")
    if status != 200 or b"go_goroutines" not in body:
        raise RuntimeError("Prometheus endpoint unavailable")
    if shutil.which("node"):
        version = subprocess.check_output(["node", "-p", "typeof WebSocket"], text=True).strip()
        if version == "function":
            socket_env = dict(env, LOCAL_TEST_TOKEN=token(env),
                              LOCAL_EXPECT_CHAT_UNAVAILABLE="0" if interaction_mysql else "1")
            subprocess.run(["node", ROOT / "scripts/socket-smoke.mjs"],
                           env=socket_env, check=True, timeout=15)
    print(f"{len(names)} services ready; {len(routes)} RPC-backed routes, JWT checks and metrics passed.", flush=True)


def start(env, verify=False, names=NAMES):
    # 启动任何子进程之前，先检查每个绑定。
    listeners = {**HTTP, **{group + "-rpc": port for group, port in RPC.items()}}
    for name in names:
        ports = [READY[name], METRICS[name]]
        if name in listeners:
            ports.append(listeners[name])
        for port in ports:
            with socket.socket() as probe:
                probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                try:
                    probe.bind((HOST, port))
                except OSError as exc:
                    raise RuntimeError(f"{name}: {HOST}:{port} already in use") from exc
    require_wechat = env.get("DATING_WECHAT_LOGIN") == "1"
    database_env = database_environments(require_wechat) if require_wechat or env.get("DATING_ACCOUNT_MYSQL") == "1" else {}
    common_env = {key: value for key, value in env.items() if key not in ("WECHAT_APP_ID", "WECHAT_APP_SECRET")}
    processes = {}
    try:
        for name in names:
            path = WORK / (name + ".json")
            path.write_text(json.dumps(config_for(name, mysql=name in database_env), indent=2))
            child_env = dict(common_env, **database_env.get(name, {}))
            with (WORK / (name + ".log")).open("wb") as log:
                processes[name] = subprocess.Popen([binary_for(name), "-f", path], cwd=ROOT, env=child_env,
                                                    stdout=log, stderr=log, start_new_session=True)
        pending = set(names)
        deadline = time.monotonic() + 60
        while pending:
            for name in list(pending):
                if processes[name].poll() is not None:
                    raise RuntimeError(f"{name} exited; see {WORK}/{name}.log")
                try:
                    code, body = request(READY[name], "/readyz", timeout=0.5)
                    if code == 200 and json.loads(body)["service"] == name:
                        pending.remove(name)
                except OSError:
                    pass
            if pending and time.monotonic() > deadline:
                raise RuntimeError("readiness timeout: " + ", ".join(sorted(pending)))
            time.sleep(0.15)
        print("Ready: " + ", ".join(names) + "\n"
              f"App http://{HOST}:{HTTP['app-api']}   WebSocket ws://{HOST}:{HTTP['ws-gateway']}/v1/ws"
              + (f"   Admin http://{HOST}:{HTTP['admin-api']}" if "admin-api" in names else "")
              + "   (Ctrl+C stops all)", flush=True)
        if verify:
            smoke(env, names)
            return
        while True:
            for name, process in processes.items():
                if process.poll() is not None:
                    raise RuntimeError(f"{name} exited; see {WORK}/{name}.log")
            time.sleep(0.5)
    finally:
        for process in processes.values():
            if process.poll() is None:
                process.terminate()
        deadline = time.monotonic() + 9
        for process in processes.values():
            try:
                process.wait(timeout=max(0.05, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("dev", "smoke", "verify", "token", "admin-token"))
    parser.add_argument("--client", action="store_true", help="use only account, interaction, app API and WebSocket")
    args = parser.parse_args()
    names = CLIENT_NAMES if args.client else NAMES
    mode = args.mode
    env = environment()
    try:
        if mode in ("dev", "verify"):
            def stop(_sig, _frame):
                raise KeyboardInterrupt()
            signal.signal(signal.SIGTERM, stop)
            start(env, verify=mode == "verify", names=names)
        elif mode == "smoke":
            smoke(env, names)
        else:
            print(token(env, admin=mode == "admin-token"))
    except KeyboardInterrupt:
        pass
    except (RuntimeError, OSError) as exc:
        sys.exit(str(exc))
